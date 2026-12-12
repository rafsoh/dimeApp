package com.rafaelsoh.dime.integration

import android.app.Application
import android.appwidget.AppWidgetManager
import android.content.Context
import android.os.Bundle
import android.widget.FrameLayout
import android.widget.TextView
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
    @Test fun allWidgetLayoutsInflateWithLiveDataAndCompactSizes() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val now = Instant.parse("2026-12-07T18:30:00Z")
        val goal = Account(name = "Trip", kind = AccountKind.Goal, startingBalance = BigDecimal(50), targetAmount = BigDecimal(100))
        val account = Account(id = Account.MAIN_ID, name = "Main")
        val snapshot = Snapshot(
            accounts = listOf(account, goal),
            budgets = listOf(Budget(id = Budget.OVERALL_ID, amount = BigDecimal(100), period = BudgetPeriod.Month, start = now.minusSeconds(86400))),
            transactions = listOf(Transaction(amount = BigDecimal(18), currency = "USD", income = false, date = now.minusSeconds(60), note = "Lunch")),
            quickAdds = listOf(QuickAdd(amount = BigDecimal(5), currency = "USD", income = false, note = "Coffee")),
        )
        val renderer = WidgetRenderer(context, snapshot, SettingValues(), CurrencyConverter("USD", null), now, ZoneOffset.UTC)
        for (height in listOf(62, 240)) {
            val options = Bundle().apply { putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, height) }
            for (type in WidgetType.entries) {
                val view = renderer.render(type, WidgetOptions(), options).apply(context, FrameLayout(context))
                assertTrue(view.findViewById<TextView>(R.id.widget_title).text.isNotEmpty())
                if (height == 240 && type == WidgetType.Savings) {
                    assertEquals("Trip", view.findViewById<TextView>(R.id.widget_title).text.toString())
                }
                if (height == 240 && type == WidgetType.QuickAdd) {
                    assertEquals("Coffee", view.findViewById<TextView>(R.id.widget_row_label).text.toString())
                }
            }
        }
    }
}
