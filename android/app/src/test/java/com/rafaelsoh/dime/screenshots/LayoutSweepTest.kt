package com.rafaelsoh.dime.screenshots

import android.content.Context
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.rafaelsoh.dime.DimeApplication
import com.rafaelsoh.dime.Strings
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Budget
import com.rafaelsoh.dime.data.db.BudgetPeriod
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.ui.home.HomeScreen
import com.rafaelsoh.dime.ui.home.Tab
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.DimeTheme
import kotlinx.coroutines.runBlocking
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.math.BigDecimal
import java.time.Duration
import java.time.Instant
import java.util.Locale

/** The whole app over a real database, one tab after another, on the sizes people hold: does everything fit? */
@OptIn(ExperimentalRoborazziApi::class)
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36])
class LayoutSweepTest {
    @get:Rule val compose = createComposeRule()

    private fun seed(app: DimeApplication) = runBlocking {
        val now = Instant.now()
        val dao = app.dao
        app.settings.set(Keys.currency, "SGD")
        val categories = listOf("Food" to "🍔", "Transport" to "🚆", "Rent and utilities for the flat" to "🏠", "Groceries" to "🛒").mapIndexed { index, (name, emoji) ->
            Category(name = name, emoji = emoji, colour = listOf("#EC7A58", "#279AF4", "#C56AF7", "#5FAF9F")[index], income = false, sortOrder = index.toLong())
        }
        val pay = Category(name = "Paycheck", emoji = "💰", colour = "#76FBB0", income = true)
        (categories + pay).forEach { dao.save(it) }
        val card = Account(name = "Everyday credit card", symbol = "creditcard", sortOrder = 1)
        val trip = Account(name = "Japan trip", symbol = "airplane", sortOrder = 2, currencyCode = "JPY")
        val goal = Account(name = "New laptop", symbol = "star", sortOrder = 3, kind = AccountKind.Goal, targetAmount = BigDecimal("3200"))
        val debt = Account(name = "Student loan", symbol = "graduationcap", sortOrder = 4, kind = AccountKind.Debt, startingBalance = BigDecimal("-18500"), targetAmount = BigDecimal("18500"), paymentAmount = BigDecimal("350"))
        listOf(card, trip, goal, debt).forEach { dao.save(it) }
        for (day in 0L..40L) {
            val category = categories[(day % 4).toInt()]
            dao.save(Transaction(
                amount = BigDecimal(if (day % 9 == 0L) "1234567.89" else "${4 + day}.50"), currency = "SGD", income = false, date = now.minus(Duration.ofHours(day * 20 + 1)),
                note = if (day % 5 == 0L) "Dinner with everyone from the old office, then drinks" else category.name, categoryId = category.id,
                accountId = if (day % 3 == 0L) card.id else Account.MAIN_ID, repeat = if (day == 2L) Repeat(RepeatUnit.Month, 1) else null,
            ))
        }
        dao.save(Transaction(amount = BigDecimal("5400"), currency = "SGD", income = true, date = now.minus(Duration.ofDays(3)), note = "Salary", categoryId = pay.id))
        dao.save(Budget(id = Budget.OVERALL_ID, amount = BigDecimal("2400"), period = BudgetPeriod.Month, start = now.minus(Duration.ofDays(10))))
        categories.forEach { dao.save(Budget(categoryId = it.id, amount = BigDecimal("420"), period = BudgetPeriod.Month, start = now.minus(Duration.ofDays(10)))) }
    }

    private fun sweep(name: String, scheme: ColourScheme = ColourScheme.Light) {
        if (System.getProperty("roborazzi.test.record") != "true") return
        val app = ApplicationProvider.getApplicationContext<Context>() as DimeApplication
        Strings.load(app.assets, Locale.ENGLISH)
        seed(app)
        compose.setContent { DimeTheme(scheme) { HomeScreen() } }
        for (tab in Tab.entries) {
            compose.onNodeWithContentDescription("${tab.title} tab").performClick()
            settle()
            captureScreenRoboImage("build/screenshots/sweep-$name-${tab.name.lowercase()}.png")
        }
        compose.onNodeWithContentDescription("Add New Transaction").performClick()
        settle()
        captureScreenRoboImage("build/screenshots/sweep-$name-new.png")
    }

    /** The database answers on its own threads, which the test's clock doesn't wait for. */
    private fun settle() = repeat(8) {
        Thread.sleep(80)
        compose.mainClock.advanceTimeBy(200)
        compose.waitForIdle()
    }

    @Test @Config(qualifiers = "w320dp-h568dp-xhdpi") fun smallPhone() = sweep("small")
    @Test @Config(qualifiers = "w393dp-h852dp-xhdpi", fontScale = 1.6f) fun largeText() = sweep("large-text")
    @Test @Config(qualifiers = "w412dp-h915dp-xhdpi") fun phoneDark() = sweep("phone", ColourScheme.Dark)
    @Test @Config(qualifiers = "w852dp-h393dp-land-xhdpi") fun landscape() = sweep("landscape")
    @Test @Config(qualifiers = "w673dp-h841dp-xhdpi") fun unfolded() = sweep("unfolded", ColourScheme.Dark)
    @Test @Config(qualifiers = "w1280dp-h800dp-land-mdpi") fun tablet() = sweep("tablet")
    @Test @Config(qualifiers = "w800dp-h1280dp-port-mdpi") fun tabletPortrait() = sweep("tablet-portrait")
}
