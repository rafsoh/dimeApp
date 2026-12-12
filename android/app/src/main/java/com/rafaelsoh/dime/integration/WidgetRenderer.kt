package com.rafaelsoh.dime.integration

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import com.rafaelsoh.dime.DimeApplication
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.QuickAdd
import com.rafaelsoh.dime.data.db.Snapshot
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingValues
import com.rafaelsoh.dime.domain.Insights
import com.rafaelsoh.dime.domain.InsightsTimeFrame
import com.rafaelsoh.dime.domain.LogTimeFrame
import com.rafaelsoh.dime.domain.Money
import com.rafaelsoh.dime.domain.PeriodSettings
import com.rafaelsoh.dime.domain.Periods
import com.rafaelsoh.dime.domain.amountText
import com.rafaelsoh.dime.domain.budgetFigures
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.displayTitle
import com.rafaelsoh.dime.domain.isTransfer
import com.rafaelsoh.dime.domain.logSummary
import com.rafaelsoh.dime.domain.marking
import com.rafaelsoh.dime.domain.oneLegPerTransfer
import com.rafaelsoh.dime.domain.savingsProgress
import com.rafaelsoh.dime.domain.span
import com.rafaelsoh.dime.domain.text
import com.rafaelsoh.dime.domain.title
import com.rafaelsoh.dime.domain.transferRoutes
import com.rafaelsoh.dime.domain.withoutGoalSpending
import com.rafaelsoh.dime.t
import java.math.BigDecimal
import java.math.MathContext
import java.time.Instant
import java.time.ZoneId
import kotlin.math.roundToInt

internal class WidgetRenderer(
    private val context: Context,
    private val rows: Snapshot,
    private val settings: SettingValues,
    private val converter: CurrencyConverter,
    private val now: Instant = Instant.now(),
    private val zone: ZoneId = ZoneId.systemDefault(),
) {
    constructor(app: DimeApplication, rows: Snapshot, settings: SettingValues) :
        this(app, rows, settings, CurrencyConverter(settings[Keys.currency], app.exchangeRates))

    private val dark = when (settings[Keys.colourScheme]) {
        1 -> false
        2 -> true
        else -> context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
    }
    private val primary = if (dark) Color.WHITE else Color.rgb(21, 21, 21)
    private val secondary = if (dark) Color.rgb(176, 176, 180) else Color.rgb(95, 95, 98)
    private val accent = if (dark) Color.rgb(15, 255, 169) else Color.rgb(0, 132, 85)
    private val cents = settings[Keys.showCents]
    private val periods = PeriodSettings(settings[Keys.firstWeekday], settings[Keys.firstDayOfMonth])
    private val categories = rows.categories.associateBy { it.id }
    private val accounted = rows.transactions.withoutGoalSpending(rows.accounts)

    fun render(type: WidgetType, config: WidgetOptions, size: Bundle): RemoteViews {
        val height = size.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 140).takeIf { it > 0 } ?: 140
        return RemoteViews(context.packageName, R.layout.dime_widget).apply {
            setInt(R.id.widget_root, "setBackgroundResource", if (dark) R.drawable.widget_background_dark else R.drawable.widget_background)
            setTextColor(R.id.widget_title, primary)
            setTextColor(R.id.widget_amount, primary)
            setTextColor(R.id.widget_detail, secondary)
            setTextColor(R.id.widget_add, primary)
            setImageViewResource(R.id.widget_icon, type.icon)
            setInt(R.id.widget_icon, "setColorFilter", primary)
            setTextViewText(R.id.widget_title, t(type.title))
            when (type) {
                WidgetType.Expense -> {
                    open("newExpense")
                    if (height >= 90) label(R.id.widget_detail, t("Tap to log an expense."))
                }
                WidgetType.Recent -> recent(config, height)
                WidgetType.Insights -> insights(config, height)
                WidgetType.Budget, WidgetType.LockBudget, WidgetType.Overall -> budget(type, config, height)
                WidgetType.Savings -> savings(config, height)
                WidgetType.QuickAdd -> quickAdds(height)
            }

        }
    }

    private fun RemoteViews.open(route: String, id: String? = null) =
        setOnClickPendingIntent(R.id.widget_root, launchDime(context, route, "id", id))

    private fun RemoteViews.recent(config: WidgetOptions, height: Int) {
        open("log")
        if (height >= 110) addExpense()
        val frame = LogTimeFrame.fromRaw(config.frame)
        val totals = logSummary(rows.transactions, frame, now, zone, periods, converter)
        val total = when (config.total) { 2 -> totals.income; 3 -> totals.spent; else -> totals.net }
        val heading = when (config.total) { 2 -> t("Income"); 3 -> t("Spent"); else -> t("Net") }
        val amount = total.report.marking(money(total.value))
        if (height < 85) setTextViewText(R.id.widget_title, "$heading · $amount")
        else {
            label(R.id.widget_amount, amount)
            label(R.id.widget_detail, "$heading · ${t(frameLabel(frame))}")
        }
        val start = frame.period?.let { Periods.containing(now.atZone(zone).toLocalDate(), it, periods).start.atStartOfDay(zone).toInstant() }
        val maxRows = ((height - 89) / 25).coerceIn(0, 8)
        val routes = transferRoutes(rows.transactions)
        val names = rows.accounts.associate { it.id to it.name }
        rows.transactions.filter { it.date <= now && (start == null || it.date >= start) }.sortedByDescending { it.date }
            .oneLegPerTransfer().take(maxRows).forEach { transaction ->
                val category = categories[transaction.categoryId]
                val route = transaction.transferId?.let { routes[it]?.title(names) }
                addRow(
                    listOfNotNull(category?.emoji?.takeIf(String::isNotEmpty), transaction.displayTitle(route)).joinToString(" "),
                    transaction.amountText(cents, settings[Keys.showExpenseOrIncomeSign], transaction.isTransfer),
                    launchDime(context, "log", "id", transaction.id),
                    if (transaction.income && !transaction.isTransfer) accent else primary,
                )
            }
    }

    private fun RemoteViews.insights(config: WidgetOptions, height: Int) {
        open("insights")
        val direction = config.total == 2
        val timeFrame = when (LogTimeFrame.fromRaw(config.frame)) {
            LogTimeFrame.Month -> InsightsTimeFrame.Month
            LogTimeFrame.Year -> InsightsTimeFrame.Year
            else -> InsightsTimeFrame.Week
        }
        val insights = Insights(rows.transactions, converter, now, zone, periods)
        val period = insights.currentPeriod(timeFrame)
        val transactions = if (direction) insights.income(period.start, period.end) else insights.expenses(period)
        val total = insights.total(transactions)
        setTextViewText(R.id.widget_title, "${t(if (direction) "Income" else "Spent")} · ${t(timeFrame.title)}")
        label(R.id.widget_amount, total.report.marking(money(total.value)))
        if (height >= 115) {
            val values = insights.buckets(period, transactions).map { it.value }
            chart(values, insights.averageSpan(period), if (direction) accent else primary)
        }
        if (height >= 154) {
            insights.categoryTotals(transactions).take(if (height >= 201) 3 else 1).forEach { category ->
                val row = categories[category.slice.categoryId]
                addRow(row?.let { "${it.emoji} ${it.name}" } ?: t("Uncategorised"), money(category.amount))
            }
        }
    }

    private fun RemoteViews.budget(type: WidgetType, config: WidgetOptions, height: Int) {
        val budget = when {
            type == WidgetType.Overall -> rows.budgets.find { it.isOverall }
            config.selected.isNotEmpty() -> rows.budgets.find { it.id == config.selected }
            else -> rows.budgets.firstOrNull { it.isOverall } ?: rows.budgets.firstOrNull()
        }
        open("budget", budget?.id)
        if (budget == null) {
            label(R.id.widget_detail, t("No budgets yet"))
            return
        }
        val category = categories[budget.categoryId]
        val figures = budgetFigures(budget, accounted, budget.span(now, zone), rows.accounts.mapTo(HashSet()) { it.id }, converter)
        val snapshot = figures.snapshot
        val title = category?.let { "${it.emoji} ${it.name}" } ?: t("Overall Budget")
        val amount = figures.spending.report.marking(money(snapshot.difference))
        val status = t(if (snapshot.isOver) "over" else "left")
        if (height < 85) {
            setTextViewText(R.id.widget_title, "$title · $amount $status")
        } else {
            setTextViewText(R.id.widget_title, title)
            label(R.id.widget_amount, amount)
            label(R.id.widget_detail, "$status · ${t("%lld days left", snapshot.span.daysLeft)}")
            addMeter(snapshot.share)
            if (height >= 125 && type != WidgetType.LockBudget) addExpense()
        }
    }

    private fun RemoteViews.savings(config: WidgetOptions, height: Int) {
        val plans = rows.accounts.filter { it.kind != AccountKind.Everyday }
        val account = if (config.selected.isEmpty()) plans.firstOrNull() else plans.find { it.id == config.selected }
        if (account == null) {
            open("goals")
            label(R.id.widget_detail, t("Choose a goal or debt to show."))
            return
        }
        val debt = account.kind == AccountKind.Debt
        open(if (debt) "debts" else "goals", account.id)
        val progress = savingsProgress(account, rows.transactions, converter, now, zone)
        val words = progress.text(converter.mainCurrency, cents, now, zone)
        setImageViewResource(R.id.widget_icon, if (debt) R.drawable.ic_account_creditcard else R.drawable.ic_goal)
        val amount = progress.balance.report.marking(words.amount)
        if (height < 85) setTextViewText(R.id.widget_title, "${account.name} · $amount")
        else {
            setTextViewText(R.id.widget_title, account.name)
            label(R.id.widget_amount, amount)
            label(R.id.widget_detail, words.status)
            addMeter(progress.share.toDouble())
        }
    }

    private fun RemoteViews.quickAdds(height: Int) {
        open("quickAdd")
        val templates = rows.quickAdds.sortedBy { it.sortOrder }.take(QuickAdd.LIMIT)
        if (templates.isEmpty()) {
            label(R.id.widget_detail, t("Add templates in Settings to log them from here."))
            return
        }
        val slots = if (height >= 135) QuickAdd.LIMIT else 2
        repeat(slots / 2) { row ->
            val pair = RemoteViews(context.packageName, R.layout.dime_widget_pair)
            val children = listOf(R.id.widget_first_slot, R.id.widget_second_slot)
            children.forEachIndexed { column, viewId ->
                val template = templates.getOrNull(row * 2 + column)
                val tile = RemoteViews(context.packageName, R.layout.dime_widget_template)
                val category = categories[template?.categoryId]
                val title = template?.let {
                    val name = it.note.ifBlank { category?.name ?: t(if (it.income) "Income" else "Expense") }
                    listOfNotNull(category?.emoji?.takeIf(String::isNotEmpty), name).joinToString(" ")
                } ?: "+  ${t("Add a template")}"
                tile.setTextViewText(R.id.widget_row_label, title)
                tile.setTextColor(R.id.widget_row_label, primary)
                if (template != null) {
                    tile.setTextViewText(R.id.widget_row_amount, Money.format(template.amount, template.currency, cents))
                    tile.setTextColor(R.id.widget_row_amount, if (template.income) accent else secondary)
                    tile.setOnClickPendingIntent(R.id.widget_row, quickAddAction(context, template.id))
                } else {
                    tile.setViewVisibility(R.id.widget_row_amount, View.GONE)
                    tile.setOnClickPendingIntent(R.id.widget_row, launchDime(context, "quickAdd"))
                }
                pair.addView(viewId, tile)
            }
            addView(R.id.widget_rows, pair)
        }
    }

    private fun RemoteViews.addExpense() {
        setViewVisibility(R.id.widget_add, View.VISIBLE)
        setOnClickPendingIntent(R.id.widget_add, launchDime(context, "newExpense"))
    }

    private fun RemoteViews.label(id: Int, text: String) {
        setTextViewText(id, text)
        setViewVisibility(id, View.VISIBLE)
    }

    private fun RemoteViews.addMeter(share: Double) {
        val meter = RemoteViews(context.packageName, R.layout.dime_widget_meter)
        meter.setProgressBar(R.id.widget_meter, 100, (share.coerceIn(0.0, 1.0) * 100).roundToInt(), false)
        meter.setContentDescription(R.id.widget_meter, "${(share * 100).roundToInt()}%")
        addView(R.id.widget_rows, meter)
    }

    private fun RemoteViews.addRow(name: String, amount: String, action: PendingIntent? = null, tint: Int = primary) {
        val row = RemoteViews(context.packageName, R.layout.dime_widget_row)
        row.setTextViewText(R.id.widget_row_label, name)
        row.setTextViewText(R.id.widget_row_amount, amount)
        row.setTextColor(R.id.widget_row_label, primary)
        row.setTextColor(R.id.widget_row_amount, tint)
        if (action != null) row.setOnClickPendingIntent(R.id.widget_row, action)
        addView(R.id.widget_rows, row)
    }

    private fun RemoteViews.chart(values: List<BigDecimal>, elapsed: Int, color: Int) {
        val maximum = values.maxOrNull()?.takeIf { it.signum() > 0 } ?: return
        val bitmap = Bitmap.createBitmap(384, 80, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color }
        val step = bitmap.width.toFloat() / values.size
        values.forEachIndexed { index, amount ->
            val height = (amount.divide(maximum, MathContext.DECIMAL64).toFloat() * 66).coerceAtLeast(2f)
            paint.alpha = if (amount.signum() > 0) 200 else 65
            canvas.drawRoundRect(index * step + 2, 80 - height, (index + 1) * step - 2, 80f, 3f, 3f, paint)
        }
        val average = values.fold(BigDecimal.ZERO, BigDecimal::add).divide(BigDecimal(elapsed.coerceAtLeast(1)), MathContext.DECIMAL64)
        val y = 80 - average.divide(maximum, MathContext.DECIMAL64).toFloat().coerceIn(0f, 1f) * 66
        paint.alpha = 130
        paint.pathEffect = android.graphics.DashPathEffect(floatArrayOf(8f, 6f), 0f)
        canvas.drawLine(0f, y, bitmap.width.toFloat(), y, paint)
        setImageViewBitmap(R.id.widget_chart, bitmap)
        setContentDescription(R.id.widget_chart, t("Average: %@", money(average)))
        setViewVisibility(R.id.widget_chart, View.VISIBLE)
    }

    private fun money(value: BigDecimal) = Money.format(value, converter.mainCurrency, cents)
}

internal fun frameLabel(frame: LogTimeFrame): String = when (frame) {
    LogTimeFrame.Today -> "Today"
    LogTimeFrame.Week -> "This Week"
    LogTimeFrame.Month -> "This Month"
    LogTimeFrame.Year -> "This Year"
    LogTimeFrame.AllTime -> "All Time"
}
