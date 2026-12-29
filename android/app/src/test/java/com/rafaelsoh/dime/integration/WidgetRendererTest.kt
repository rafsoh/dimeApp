package com.rafaelsoh.dime.integration

import android.app.Application
import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.drawable.BitmapDrawable
import android.os.Bundle
import android.util.SizeF
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageView
import androidx.core.view.children
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Budget
import com.rafaelsoh.dime.data.db.BudgetPeriod
import com.rafaelsoh.dime.data.db.QuickAdd
import com.rafaelsoh.dime.data.db.Snapshot
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.prefs.SettingValues
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.math.BigDecimal
import java.time.Instant
import java.time.ZoneOffset

@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], application = Application::class)
class WidgetRendererTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val now = Instant.parse("2026-12-07T18:30:00Z")
    private val goal = Account(name = "Trip", kind = AccountKind.Goal, startingBalance = BigDecimal(50), targetAmount = BigDecimal(100))
    private val snapshot = Snapshot(
        accounts = listOf(Account(id = Account.MAIN_ID, name = "Main"), goal),
        budgets = listOf(Budget(id = Budget.OVERALL_ID, amount = BigDecimal(100), period = BudgetPeriod.Month, start = now.minusSeconds(86400))),
        transactions = List(6) { Transaction(amount = BigDecimal(18), currency = "USD", income = false, date = now.minusSeconds(60L + it), note = "Lunch $it") },
        quickAdds = listOf(QuickAdd(amount = BigDecimal(5), currency = "USD", income = false, note = "Coffee")),
    )

    private fun show(type: WidgetType, options: Bundle, rows: Snapshot = snapshot, config: WidgetOptions = WidgetOptions()) =
        WidgetRenderer(context, rows, SettingValues(), CurrencyConverter("USD", null), now, ZoneOffset.UTC).render(type, config, options).apply(context, FrameLayout(context))

    private fun size(width: Float, height: Float) = Bundle().apply { putParcelableArrayList(AppWidgetManager.OPTION_APPWIDGET_SIZES, arrayListOf(SizeF(width, height))) }

    private val View.words get() = findViewById<View>(R.id.widget_content).contentDescription.toString()
    private val View.targets get() = findViewById<ViewGroup>(R.id.widget_targets).children.map { it.findViewById<View>(R.id.widget_target).contentDescription.toString() }.toList()

    @Test fun everyWidgetDrawsAtEverySize() {
        for (type in WidgetType.entries) for (rows in listOf(snapshot, Snapshot())) for (width in listOf(40f, 57f, 130f, 276f, 700f)) for (height in listOf(40f, 51f, 102f, 220f, 600f)) {
            assertTrue("$type at $width x $height says nothing", show(type, size(width, height), rows).words.isNotEmpty())
        }
    }

    @Test fun showsWhatFits() {
        assertEquals(1, show(WidgetType.Recent, size(203f, 51f)).targets.size)
        assertEquals(listOf("New Expense", "Lunch 0, -$18.00", "Lunch 1, -$18.00", "Lunch 2, -$18.00", "Lunch 3, -$18.00"), show(WidgetType.Recent, size(203f, 220f)).targets)
        assertEquals(listOf("Log Coffee, $5.00", "Add a template", "Add a template", "Add a template"), show(WidgetType.QuickAdd, size(276f, 220f)).targets)
        assertTrue("$10" in show(WidgetType.LockBudget, size(130f, 51f), snapshot.copy(transactions = snapshot.transactions.take(5))).words)
        assertTrue(show(WidgetType.Savings, size(130f, 220f)).words.startsWith("Trip, $50.00, of $100 saved"))
    }

    /** Launchers before Android 12 give one range for both ways up; the widget's height is the most of it upright. */
    @Test @Config(sdk = [30]) fun olderLaunchersGetBothWaysUp() {
        val options = Bundle().apply {
            putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 203)
            putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, 411)
            putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 117)
            putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 220)
        }
        assertEquals(5, show(WidgetType.Recent, options).targets.size)
    }

    @Test fun missingChoicesSaySo() {
        assertTrue("no longer exists" in show(WidgetType.Budget, size(130f, 220f), config = WidgetOptions(selected = "gone")).words)
        assertEquals("No goals or debts", show(WidgetType.Savings, size(130f, 220f), config = WidgetOptions(selected = "gone")).words)
    }

    /** RemoteViews' own limit: one and a half screens of pictures. */
    @Test @Config(sdk = [36], qualifiers = "w411dp-h914dp-notnight-420dpi") fun largeWidgetsStayUnderAndroidsLimit() {
        val sizes = arrayListOf(SizeF(395f, 850f), SizeF(850f, 380f))
        val views = WidgetRenderer(context, snapshot, SettingValues(), CurrencyConverter("USD", null), now, ZoneOffset.UTC)
            .render(WidgetType.Recent, WidgetOptions(), Bundle().apply { putParcelableArrayList(AppWidgetManager.OPTION_APPWIDGET_SIZES, sizes) })
        val drawn = (views.apply(context, FrameLayout(context)).findViewById<ImageView>(R.id.widget_content).drawable as BitmapDrawable).bitmap
        val scale = drawn.width / (if (drawn.width > drawn.height) 850f else 395f)
        val screen = context.resources.displayMetrics.run { widthPixels * heightPixels }
        assertTrue(sizes.sumOf { (it.width * it.height).toDouble() } * scale * scale * 2 <= screen * 1.5)
    }
}
