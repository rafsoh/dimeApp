package com.rafaelsoh.dime.screenshots

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.Density
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.ui.insights.InsightsRoute
import com.rafaelsoh.dime.domain.InsightsSide
import com.rafaelsoh.dime.domain.InsightsTimeFrame
import com.rafaelsoh.dime.ui.insights.CustomRange
import com.rafaelsoh.dime.ui.home.CustomTabBar
import com.rafaelsoh.dime.ui.home.Tab
import com.rafaelsoh.dime.ui.insights.InsightsContent
import com.rafaelsoh.dime.ui.insights.InsightsOptions
import com.rafaelsoh.dime.ui.insights.insightsState
import com.rafaelsoh.dime.ui.components.LocalGlassBlurEnabled
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.DimeTheme
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.math.BigDecimal

/** Insights under the tab bar, as on the home screen, with the sheets it opens (windows of their own). */
@OptIn(ExperimentalRoborazziApi::class)
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], qualifiers = PHONE)
class InsightsScreenshotTest {
    @get:Rule val compose = createComposeRule()

    private fun screenshot(
        name: String,
        transactions: List<Transaction> = Samples.history + Samples.repeating,
        timeFrame: InsightsTimeFrame = InsightsTimeFrame.Week,
        blurEnabled: Boolean = true,
        route: InsightsRoute? = null,
        accounts: List<Account> = emptyList(),
        account: Account? = null,
        side: InsightsSide = InsightsSide.Spent,
        incomeTracking: Boolean = true,
        offset: Int = 0,
        custom: CustomRange? = null,
        tabBar: Boolean = true,
        fontScale: Float = 1f,
        action: () -> Unit = {},
    ) {
        val options = InsightsOptions(timeFrame = timeFrame, incomeTracking = incomeTracking)
        val state = insightsState(
            transactions, Samples.categories, options, offset, rates = null, now = Samples.NOW, zone = Samples.ZONE,
            accounts = accounts, account = account?.id.orEmpty(), side = side, custom = custom,
        )
        val scheme = mutableStateOf(ColourScheme.Light)
        compose.setContent {
            val density = LocalDensity.current
            CompositionLocalProvider(LocalGlassBlurEnabled provides blurEnabled, LocalDensity provides Density(density.density, fontScale)) {
                DimeTheme(scheme.value) {
                    Box(Modifier.fillMaxSize()) {
                        InsightsContent(state, onStep = {}, onTimeFrame = {}, onEdit = {}, route = route)
                        if (tabBar) CustomTabBar(Tab.Insights, onSelect = {}, onAdd = {}, modifier = Modifier.align(Alignment.BottomCenter))
                    }
                }
            }
        }
        action()
        for (colourScheme in listOf(ColourScheme.Light, ColourScheme.Dark)) {
            scheme.value = colourScheme
            compose.waitForIdle()
            captureScreenRoboImage("build/screenshots/$name-${colourScheme.name.lowercase()}.png")
        }
    }

    @Test
    fun week() = screenshot("insights-week")

    @Test
    fun month() = screenshot("insights-month", timeFrame = InsightsTimeFrame.Month)

    @Test
    fun year() = screenshot("insights-year", timeFrame = InsightsTimeFrame.Year)

    /** Today's bar, tapped: its transactions in a sheet. */
    @Test
    fun selectedBar() = screenshot("insights-bar") {
        compose.onNodeWithContentDescription("Tuesday 11 February", substring = true).performClick()
    }

    @Test
    fun category() = screenshot("insights-category") { compose.onNodeWithContentDescription("Rent, ", substring = true).performClick() }

    @Test
    fun timeFrameMenu() = screenshot("insights-time-frame", blurEnabled = false) { compose.onNodeWithContentDescription("Time frame").performClick() }

    @Test
    fun empty() = screenshot("insights-empty", transactions = emptyList())

    /** Every third expense in Savings, so spending spreads over two accounts. */
    private val split = Samples.history.mapIndexed { index, it -> if (index % 3 == 0 && !it.income) it.copy(accountId = Samples.savings.id) else it } + Samples.repeating

    @Test
    fun allCategories() = screenshot("insights-all-categories", route = InsightsRoute.AllCategories())

    @Test
    fun recurring() = screenshot("insights-recurring", route = InsightsRoute.Recurring)

    @Test
    fun largest() = screenshot("insights-largest", route = InsightsRoute.Largest())

    @Test
    fun allAccounts() = screenshot("insights-all-accounts", split, accounts = Samples.accounts, route = InsightsRoute.AllAccounts)

    @Test
    fun account() = screenshot("insights-account", split, accounts = Samples.accounts, route = InsightsRoute.Account(Samples.savings.id))

    @Test
    fun accountMenu() = screenshot("insights-account-menu", split, accounts = Samples.accounts, blurEnabled = false) {
        compose.onNodeWithContentDescription("Account, All Accounts").performClick()
    }

    @Test
    fun allIncome() = screenshot("insights-all-income", timeFrame = InsightsTimeFrame.Month, side = InsightsSide.Income, route = InsightsRoute.AllCategories(income = true))

    @Test
    fun weekBar() = screenshot("insights-month-bar", timeFrame = InsightsTimeFrame.Month) {
        compose.onNodeWithContentDescription("8 February – 14 February", substring = true).performClick()
    }

    @Test
    fun customMenu() = screenshot("insights-custom-picker", blurEnabled = false, custom = CustomRange()) {
        compose.onNodeWithText("29 Jan – 11 Feb 2025").performClick()
    }

    // Whole pages

    private val everything = split + Samples.setAside

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun pageMonth() = screenshot("insights-page-month", everything, InsightsTimeFrame.Month, accounts = Samples.savingsAccounts)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun pageIncome() = screenshot("insights-page-income", everything, InsightsTimeFrame.Month, accounts = Samples.savingsAccounts, side = InsightsSide.Income)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun pageLastMonth() = screenshot("insights-page-last-month", everything, InsightsTimeFrame.Month, accounts = Samples.savingsAccounts, offset = -1)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun pageQuarter() = screenshot("insights-page-quarter", everything, InsightsTimeFrame.Quarter, accounts = Samples.savingsAccounts)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun pageCustom() = screenshot("insights-page-custom", everything, accounts = Samples.savingsAccounts, custom = CustomRange())

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun pageWithoutIncome() = screenshot("insights-page-no-income", everything, accounts = Samples.savingsAccounts, incomeTracking = false)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun pageMain() = screenshot("insights-page-main", everything, InsightsTimeFrame.Month, accounts = Samples.savingsAccounts, account = Samples.main)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun pageTransfers() = screenshot("insights-page-transfers", everything, InsightsTimeFrame.Month, accounts = Samples.savingsAccounts, account = Samples.main, side = InsightsSide.Transfers)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun pageGoal() = screenshot("insights-page-goal", everything, InsightsTimeFrame.Month, accounts = Samples.savingsAccounts, account = Samples.trip)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun pageMonthlyGoal() = screenshot("insights-page-monthly-goal", everything, InsightsTimeFrame.Month, accounts = Samples.savingsAccounts, account = Samples.rainyDay)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun pageDebt() = screenshot("insights-page-debt", everything, InsightsTimeFrame.Month, accounts = Samples.savingsAccounts, account = Samples.carLoan)

    /** Large text and six-figure amounts on a small phone. */
    @Test
    @Config(qualifiers = SMALL_PHONE)
    fun pageLarge() = screenshot(
        "insights-page-large", everything.map { it.copy(amount = it.amount * BigDecimal(100)) }, InsightsTimeFrame.Month,
        accounts = Samples.savingsAccounts, account = Samples.main, fontScale = 1.3f,
    )

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun tablet() = screenshot("insights-tablet", everything, InsightsTimeFrame.Month, accounts = Samples.savingsAccounts, tabBar = false)

    @Test
    @Config(qualifiers = TALL_TABLET)
    fun tabletTransfers() = screenshot("insights-tablet-transfers", everything, InsightsTimeFrame.Year, accounts = Samples.savingsAccounts, account = Samples.main, side = InsightsSide.Transfers, tabBar = false)

    @Test
    @Config(qualifiers = SMALL_TABLET)
    fun smallTablet() = screenshot("insights-small-tablet", everything, accounts = Samples.savingsAccounts, tabBar = false)

    /** The largest text most people set, with a month of five weeks. */
    @Test
    @Config(qualifiers = TALL_PHONE)
    fun pageHuge() = screenshot("insights-page-huge", everything, InsightsTimeFrame.Month, accounts = Samples.savingsAccounts, account = Samples.main, offset = -1, fontScale = 1.6f)

    @Test
    @Config(qualifiers = TALL_PHONE)
    fun pageHugeGoal() = screenshot("insights-page-huge-goal", everything, InsightsTimeFrame.Month, accounts = Samples.savingsAccounts, account = Samples.trip, fontScale = 1.6f)

    @Test
    @Config(qualifiers = "w852dp-h393dp-land-xhdpi")
    fun sideways() = screenshot("insights-sideways", everything, accounts = Samples.savingsAccounts)
}
