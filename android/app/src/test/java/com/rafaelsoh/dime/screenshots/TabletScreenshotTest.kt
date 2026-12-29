package com.rafaelsoh.dime.screenshots

import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Budget
import com.rafaelsoh.dime.data.db.BudgetPeriod
import com.rafaelsoh.dime.domain.BudgetDraft
import com.rafaelsoh.dime.domain.PeriodSettings
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.savingsProgress
import com.rafaelsoh.dime.ui.budget.BudgetActions
import com.rafaelsoh.dime.ui.budget.BudgetContent
import com.rafaelsoh.dime.ui.budget.BudgetOptions
import com.rafaelsoh.dime.ui.budget.Editing
import com.rafaelsoh.dime.ui.budget.budgetState
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.home.CustomTabBar
import com.rafaelsoh.dime.ui.home.Tab
import com.rafaelsoh.dime.ui.log.LogContent
import com.rafaelsoh.dime.ui.log.LogOptions
import com.rafaelsoh.dime.ui.log.LogTotal
import com.rafaelsoh.dime.ui.log.logState
import com.rafaelsoh.dime.ui.plan.PlanSection
import com.rafaelsoh.dime.ui.plan.SavingsContent
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.DimeTheme
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.math.BigDecimal

/** The tablet on its side, and upright. */
private const val WIDE = "w1280dp-h800dp-land-xhdpi"
private const val UPRIGHT = "w800dp-h1280dp-port-xhdpi"

/** Log, Budgets and Goals on a 10-inch tablet, and on the smallest phones and with large text. */
@OptIn(ExperimentalRoborazziApi::class)
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], qualifiers = WIDE)
class TabletScreenshotTest {
    @get:Rule val compose = createComposeRule()

    @Composable
    private fun Page(tab: Tab, content: @Composable () -> Unit) = Box {
        content()
        CustomTabBar(tab, onSelect = {}, onAdd = {}, modifier = Modifier.align(Alignment.BottomCenter))
    }

    @Composable
    private fun Log(options: LogOptions = LogOptions()) = Page(Tab.Log) {
        LogContent(
            logState(Samples.transactions + Samples.transfer, Samples.categories, Samples.accounts, options, null, Samples.NOW, Samples.ZONE),
            onEdit = {}, onDelete = {}, onStopRepeating = {}, onTimeFrame = {}, onTotal = {},
        )
    }

    @Composable
    private fun Budgets(editing: Editing? = null) = Page(Tab.Budget) {
        val more = listOf(Samples.rent, Samples.family, Samples.subscriptions).map {
            Budget(id = "B-${it.id}", categoryId = it.id, amount = BigDecimal(50), period = BudgetPeriod.Week, start = Samples.budgets[0].start)
        }
        BudgetContent(
            budgetState(Samples.budgets + more, Samples.transactions, Samples.categories, Samples.accounts, BudgetOptions(), null, Samples.NOW, Samples.ZONE, null, editing),
            object : BudgetActions {},
        )
    }

    @Composable
    private fun Goals() = Page(Tab.Budget) {
        val goals = listOf("Summer Trip" to 620, "A new laptop for work and study" to 90, "Bike" to 300, "Emergency Fund" to 1000).map { (name, saved) ->
            Account(name = name, kind = AccountKind.Goal, startingBalance = BigDecimal(saved), targetAmount = BigDecimal(1000), currencyCode = "EUR".takeIf { name == "Bike" })
        }
        val progress = goals.map { savingsProgress(it, emptyList(), CurrencyConverter("USD", null), Samples.NOW, Samples.ZONE) }
        SavingsContent(PlanSection.Goals, {}, progress, true, false, true, Samples.NOW, Samples.ZONE, {}) { GlassIconButton(R.drawable.ic_sf_plus, "New", {}) }
    }

    @Test fun log() = screenshot("tablet-log") { Log() }
    @Test fun balances() = screenshot("tablet-log-balances") { Log(LogOptions(total = LogTotal.Balances)) }
    @Test fun budgets() = screenshot("tablet-budgets") { Budgets() }
    @Test fun goals() = screenshot("tablet-goals") { Goals() }

    @Test @Config(qualifiers = UPRIGHT) fun logUpright() = screenshot("tablet-upright-log") { Log() }
    @Test @Config(qualifiers = UPRIGHT) fun budgetsUpright() = screenshot("tablet-upright-budgets") { Budgets() }

    /** A tap shows the transaction beside the log instead of opening it. */
    @Test fun picksATransaction() {
        compose.setContent { DimeTheme(ColourScheme.Light) { Log() } }
        compose.onAllNodesWithText("McDonald's").onFirst().performClick()
        compose.waitForIdle()
        check(compose.onAllNodesWithText("McDonald's").fetchSemanticsNodes().size >= 2)
        captureScreenRoboImage("build/screenshots/tablet-log-detail-light.png")
    }

    @Test fun newBudget() {
        compose.setContent { DimeTheme(ColourScheme.Light) { Budgets(Editing(BudgetDraft.new("USD", decimalPoint = true, Samples.TODAY, PeriodSettings()))) } }
        compose.waitForIdle()
        captureScreenRoboImage("build/screenshots/tablet-budget-new-light.png")
    }

    @Composable
    private fun TightBudgets() = Page(Tab.Budget) {
        val budgets = Samples.budgets.map { if (it.id == "B-TRANSPORT") it.copy(amount = BigDecimal(4), rolloverEnabled = true) else it.copy(amount = BigDecimal(40)) }
        BudgetContent(
            budgetState(budgets, Samples.transactions, Samples.categories, Samples.accounts, BudgetOptions(), null, Samples.NOW, Samples.ZONE, null, null),
            object : BudgetActions {},
        )
    }

    @Test @Config(qualifiers = "w320dp-h568dp-xhdpi") fun budgetsOnASmallPhone() = screenshot("small-budgets") { TightBudgets() }
    @Test @Config(qualifiers = PHONE, fontScale = 1.6f) fun budgetsWithLargeText() = screenshot("large-text-budgets") { TightBudgets() }
    @Test @Config(qualifiers = PHONE, fontScale = 1.6f) fun balancesWithLargeText() = screenshot("large-text-log-balances") { Log(LogOptions(total = LogTotal.Balances)) }
    @Test @Config(qualifiers = "w320dp-h568dp-xhdpi") fun largeAmountsOnASmallPhone() = screenshot("small-log") {
        LogContent(
            logState(Samples.transactions.map { if (it.id == "T1") it.copy(amount = BigDecimal("1234567890.12")) else it }, Samples.categories, Samples.accounts, LogOptions(), null, Samples.NOW, Samples.ZONE),
            onEdit = {}, onDelete = {}, onStopRepeating = {}, onTimeFrame = {}, onTotal = {},
        )
    }
}
