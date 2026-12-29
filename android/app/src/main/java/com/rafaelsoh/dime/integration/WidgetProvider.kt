package com.rafaelsoh.dime.integration

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.widget.Toast
import com.rafaelsoh.dime.DimeApplication
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.domain.LogTimeFrame
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.t
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.time.LocalDate
import java.time.ZoneId

/** [columns] and [rows] are the home screen cells it starts at, as in its res/xml file. */
enum class WidgetType(val title: String, val columns: Int, val rows: Int, val receiver: Class<out DimeWidgetProvider>) {
    Recent("Recent Transactions", 3, 2, RecentWidget::class.java),
    Insights("Insights", 4, 2, InsightsWidget::class.java),
    Budget("Budget", 2, 2, BudgetWidget::class.java),
    LockBudget("Budget", 2, 1, LockBudgetWidget::class.java),
    Overall("Overall Budget", 2, 2, OverallBudgetWidget::class.java),
    Expense("New Expense", 1, 1, NewExpenseWidget::class.java),
    QuickAdd("Quick Add", 4, 2, QuickAddWidget::class.java),
    Savings("Goal or Debt", 2, 2, SavingsWidget::class.java),
}

abstract class DimeWidgetProvider(private val type: WidgetType) : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) =
        runInBackground(context) { app ->
            val settings = app.settings.all.first()
            val zone = ZoneId.systemDefault()
            app.dao.logDueRepeats(LocalDate.now(zone), zone, CurrencyConverter(settings[Keys.currency], app.exchangeRates), t("Interest"))
            refreshWidgets(app, type, ids)
        }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) =
        runInBackground(context) { refreshWidgets(it, type, intArrayOf(id)) }

    override fun onDeleted(context: Context, ids: IntArray) {
        widgetPreferences(context).edit().apply {
            ids.forEach { remove(it.toString()) }
        }.apply()
    }

    override fun onRestored(context: Context, oldIds: IntArray, newIds: IntArray) {
        val prefs = widgetPreferences(context)
        val old = oldIds.map { prefs.getString(it.toString(), null) }
        prefs.edit().apply {
            oldIds.forEach { remove(it.toString()) }
            newIds.zip(old).forEach { (id, value) -> if (value != null) putString(id.toString(), value) }
        }.apply()
    }
}

class RecentWidget : DimeWidgetProvider(WidgetType.Recent)
class InsightsWidget : DimeWidgetProvider(WidgetType.Insights)
class BudgetWidget : DimeWidgetProvider(WidgetType.Budget)
class LockBudgetWidget : DimeWidgetProvider(WidgetType.LockBudget)
class OverallBudgetWidget : DimeWidgetProvider(WidgetType.Overall)
class NewExpenseWidget : DimeWidgetProvider(WidgetType.Expense)
class QuickAddWidget : DimeWidgetProvider(WidgetType.QuickAdd)
class SavingsWidget : DimeWidgetProvider(WidgetType.Savings)

private val renderLock = Mutex()

internal suspend fun refreshWidgets(app: DimeApplication, type: WidgetType? = null, ids: IntArray? = null) = renderLock.withLock {
    val manager = AppWidgetManager.getInstance(app)
    val installed = (type?.let(::listOf) ?: WidgetType.entries).associateWith { widget ->
        ids ?: manager.getAppWidgetIds(ComponentName(app, widget.receiver))
    }.filterValues { it.isNotEmpty() }
    if (installed.isEmpty()) return@withLock
    val rows = app.dao.snapshot()
    val settings = app.settings.all.first()
    val renderer = WidgetRenderer(app, rows, settings)
    installed.forEach { (widget, instances) ->
        instances.forEach { id ->
            val config = WidgetOptions.read(app, id)
            manager.updateAppWidget(id, renderer.render(widget, config, manager.getAppWidgetOptions(id)))
        }
    }
}

internal fun widgetPreferences(context: Context) = context.getSharedPreferences("widget_options", Context.MODE_PRIVATE)

internal data class WidgetOptions(val selected: String = "", val frame: Int = LogTimeFrame.Week.raw, val total: Int = 1) {
    fun store(context: Context, id: Int) {
        widgetPreferences(context).edit().putString(id.toString(), "$frame|$total|$selected").apply()
    }

    companion object {
        fun read(context: Context, id: Int): WidgetOptions {
            val values = widgetPreferences(context).getString(id.toString(), null)?.split('|', limit = 3)
            return WidgetOptions(
                values?.getOrNull(2).orEmpty(),
                values?.getOrNull(0)?.toIntOrNull() ?: LogTimeFrame.Week.raw,
                values?.getOrNull(1)?.toIntOrNull() ?: 1,
            )
        }
    }
}

internal fun quickAddAction(context: Context, id: String): PendingIntent {
    val intent = Intent(context, QuickAddReceiver::class.java).setAction("com.rafaelsoh.dime.LOG_QUICK_ADD")
        .setData(Uri.Builder().scheme("dime").authority("quickadd").appendPath(id).build())
    return PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_IMMUTABLE)
}

class QuickAddReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = runInBackground(context) { app ->
        if (intent.action != "com.rafaelsoh.dime.LOG_QUICK_ADD") return@runInBackground
        val id = intent.data?.lastPathSegment ?: return@runInBackground
        val logged = app.dao.logQuickAdd(id)
        withContext(Dispatchers.Main) {
            Toast.makeText(app, t(if (logged) "Logged" else "Template unavailable"), Toast.LENGTH_SHORT).show()
        }
        refreshWidgets(app)
    }
}
