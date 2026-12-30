package com.rafaelsoh.dime.screenshots

import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.rafaelsoh.dime.data.db.Budget
import com.rafaelsoh.dime.data.db.BudgetPeriod
import com.rafaelsoh.dime.domain.BudgetDraft
import com.rafaelsoh.dime.domain.PeriodSettings
import com.rafaelsoh.dime.ui.budget.BudgetActions
import com.rafaelsoh.dime.ui.budget.BudgetContent
import com.rafaelsoh.dime.ui.budget.BudgetOptions
import com.rafaelsoh.dime.ui.budget.DetailRoute
import com.rafaelsoh.dime.ui.budget.Editing
import com.rafaelsoh.dime.ui.budget.budgetState
import com.rafaelsoh.dime.ui.home.CustomTabBar
import com.rafaelsoh.dime.ui.home.Tab
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.DimeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.math.BigDecimal
import java.time.Duration

/** The Budget tab under the tab bar, and the sheets it opens (windows of their own, so captured whole). */
@OptIn(ExperimentalRoborazziApi::class)
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], qualifiers = PHONE)
class BudgetScreenshotTest {
    @get:Rule val compose = createComposeRule()

    /** The samples, with Food rolling over from the week before and an overspent weekly Rent budget. */
    private val budgets = Samples.budgets.map {
        if (it.id == "B-FOOD") it.copy(rolloverEnabled = true, rolloverAnchor = it.start.minus(Duration.ofDays(7))) else it
    } + Budget(id = "B-RENT", categoryId = Samples.rent.id, amount = BigDecimal("40"), period = BudgetPeriod.Week, start = Samples.budgets[0].start)

    private fun state(budgets: List<Budget> = this.budgets, route: DetailRoute? = null, editing: Editing? = null) =
        budgetState(budgets, Samples.transactions + Samples.transfer, Samples.categories, Samples.accounts, BudgetOptions(), rates = null, Samples.NOW, Samples.ZONE, route, editing)

    @Composable
    private fun Budgets(budgets: List<Budget> = this.budgets, route: DetailRoute? = null, editing: Editing? = null) = Box {
        BudgetContent(state(budgets, route, editing), object : BudgetActions {})
        CustomTabBar(Tab.Budget, onSelect = {}, onAdd = {}, modifier = Modifier.align(Alignment.BottomCenter))
    }

    private fun capture(name: String, content: @Composable () -> Unit) {
        val scheme = mutableStateOf(ColourScheme.Light)
        compose.setContent { DimeTheme(scheme.value) { content() } }
        for (colourScheme in listOf(ColourScheme.Light, ColourScheme.Dark)) {
            scheme.value = colourScheme
            compose.waitForIdle()
            captureScreenRoboImage("build/screenshots/$name-${colourScheme.name.lowercase()}.png")
        }
    }

    @Test
    fun overview() = screenshot("budgets") { Budgets() }

    @Test
    fun empty() = screenshot("budgets-empty") { Budgets(emptyList()) }

    @Test
    fun detail() = capture("budget-detail") { Budgets(route = DetailRoute("B-FOOD")) }

    /** A longer name shows in the header, not just its emoji. */
    @Test @Config(qualifiers = "w360dp-h780dp-xhdpi")
    fun detailWithALongerName() {
        val categories = Samples.categories.map { if (it.id == Samples.food.id) it.copy(name = "Food and drinks out") else it }
        val state = budgetState(budgets, Samples.transactions, categories, Samples.accounts, BudgetOptions(), rates = null, Samples.NOW, Samples.ZONE, DetailRoute("B-FOOD"), null)
        capture("budget-detail-long") { BudgetContent(state, object : BudgetActions {}) }
        val lines = mutableListOf<TextLayoutResult>()
        compose.onNode(hasText("Food and drinks out", substring = true) and SemanticsMatcher.keyIsDefined(SemanticsProperties.Heading))
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(lines) }
        val line = lines.single()
        assertEquals(line.layoutInput.text.length, line.getLineEnd(0))
    }

    @Test
    fun overallDetail() = capture("budget-detail-overall") { Budgets(route = DetailRoute(Budget.OVERALL_ID)) }

    @Test
    fun newBudget() = capture("budget-new") {
        Budgets(editing = Editing(BudgetDraft.new("USD", decimalPoint = true, Samples.TODAY, PeriodSettings())))
    }

    @Test
    fun editBudget() = capture("budget-edit") {
        Budgets(editing = Editing(BudgetDraft.of(budgets[1], "USD", true, Samples.TODAY, Samples.ZONE, PeriodSettings()), "B-FOOD"))
    }

    /** The whole sheet: the ring, the categories, the chart and the days. */
    @Test @Config(qualifiers = "w393dp-h2400dp-xhdpi")
    fun overallDetailInFull() = capture("budget-detail-overall-full") { Budgets(route = DetailRoute(Budget.OVERALL_ID)) }

    @Test @Config(qualifiers = "w800dp-h1280dp-port-xhdpi")
    fun detailOnATablet() = capture("tablet-budget-detail") { Budgets(route = DetailRoute("B-FOOD")) }
}
