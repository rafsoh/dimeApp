package com.rafaelsoh.dime.screenshots

import java.math.BigDecimal
import com.rafaelsoh.dime.ui.log.LogTotal
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Account
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import androidx.compose.ui.geometry.Offset
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.TimeFrame
import com.rafaelsoh.dime.ui.home.CustomTabBar
import com.rafaelsoh.dime.ui.home.Tab
import com.rafaelsoh.dime.ui.log.LogContent
import com.rafaelsoh.dime.ui.log.LogFilter
import com.rafaelsoh.dime.ui.log.LogFilterType
import com.rafaelsoh.dime.ui.log.LogOptions
import com.rafaelsoh.dime.ui.log.logState
import org.junit.Rule
import org.junit.Test
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.rafaelsoh.dime.ui.components.LocalGlassBlurEnabled
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.DimeTheme
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], qualifiers = PHONE)
class LogScreenshotTest {
    @get:Rule val compose = createComposeRule()

    /** iOS's filter menu, a popover from the filter button (a window of its own, so the screen is captured). */
    @OptIn(ExperimentalRoborazziApi::class)
    @Test
    fun filterMenu() {
        val scheme = mutableStateOf(ColourScheme.Light)
        compose.setContent {
            CompositionLocalProvider(LocalGlassBlurEnabled provides false) {
                DimeTheme(scheme.value) { Log(Samples.transactions + Samples.transfer, filter = LogFilter(LogFilterType.Date, dateFrame = TimeFrame.Week)) }
            }
        }
        compose.onNodeWithContentDescription("Filter").performClick()
        for (colourScheme in listOf(ColourScheme.Light, ColourScheme.Dark)) {
            scheme.value = colourScheme
            compose.waitForIdle()
            captureScreenRoboImage("build/screenshots/log-filter-menu-${colourScheme.name.lowercase()}.png")
        }
    }

    @OptIn(ExperimentalRoborazziApi::class)
    @Test
    fun customRangePicker() {
        val filter = mutableStateOf(LogFilter(LogFilterType.Date))
        compose.setContent {
            CompositionLocalProvider(LocalGlassBlurEnabled provides false) {
                DimeTheme(ColourScheme.Light) {
                    Log(Samples.transactions, filter = filter.value, onFilter = { filter.value = it(filter.value) })
                }
            }
        }
        compose.onNodeWithContentDescription("Time frame").performClick()
        compose.onNodeWithText("custom").performClick()
        compose.onNodeWithText("29 Jan – 11 Feb 2025").performClick()
        compose.onNodeWithText("From").assertDoesNotExist()
        compose.onNodeWithText("To").assertDoesNotExist()
        captureScreenRoboImage("build/screenshots/log-custom-range-picker-light.png")

        val dateLabel = DateTimeFormatter.ofLocalizedDate(FormatStyle.FULL)
        val later = Samples.TODAY.minusDays(1)
        val earlier = Samples.TODAY.minusDays(4)
        val laterCell = compose.onNodeWithContentDescription(later.format(dateLabel))
        val earlierCell = compose.onNodeWithContentDescription(earlier.format(dateLabel))

        laterCell.performClick()
        earlierCell.performClick()
        check(filter.value.customDates == earlier..later)
        laterCell.assertDoesNotExist()

        compose.onNodeWithText("7 Feb – 10 Feb 2025").performClick()
        earlierCell.performClick()
        earlierCell.performClick()
        check(filter.value.customDates == earlier..earlier)
        compose.onNodeWithText("7 Feb 2025").assertExists()
    }

    /** The log under the tab bar, as on the home screen. */
    @Composable
    private fun Log(
        transactions: List<Transaction>,
        options: LogOptions = LogOptions(),
        filter: LogFilter = LogFilter(),
        query: String = "",
        searching: Boolean = false,
        onFilter: ((LogFilter) -> LogFilter) -> Unit = {},
    ) = Box {
        LogContent(
            state = logState(transactions, Samples.categories, Samples.accounts, options, rates = null, now = Samples.NOW, zone = Samples.ZONE, query = query, filter = filter),
            startsSearching = searching,
            onEdit = {},
            onDelete = {},
            onStopRepeating = {},
            onTimeFrame = {},
            onTotal = {},
            onFilter = onFilter,
        )
        CustomTabBar(Tab.Log, onSelect = {}, onAdd = {}, modifier = Modifier.align(Alignment.BottomCenter))
    }

    @Test
    fun log() = screenshot("log") { Log(Samples.transactions + Samples.transfer) }

    @Test
    fun upcoming() = screenshot("log-upcoming") { Log(Samples.transactions + Samples.transfer + Samples.repeating) }

    @Test
    fun empty() = screenshot("log-empty") { Log(emptyList()) }

    /** Search opens on its prompt, in place of the list and the totals. */
    @Test
    fun searchStart() = screenshot("log-search") { Log(Samples.transactions + Samples.transfer, searching = true) }

    @Test
    fun searchResults() = screenshot("log-search-results") { Log(Samples.transactions + Samples.transfer, query = "a", searching = true) }

    @Test
    fun searchNoResults() = screenshot("log-search-none") { Log(Samples.transactions, query = "zzz", searching = true) }

    @Test
    fun byType() = screenshot("log-filter-type") { Log(Samples.transactions + Samples.transfer, filter = LogFilter(LogFilterType.Type)) }

    @Test
    fun byCategory() = screenshot("log-filter-category") { Log(Samples.transactions + Samples.transfer, filter = LogFilter(LogFilterType.Category)) }

    @Test
    fun byAccount() = screenshot("log-filter-account") { Log(Samples.transactions + Samples.transfer, filter = LogFilter(LogFilterType.Account, accountId = Samples.savings.id)) }

    @Test
    fun byMonth() = screenshot("log-filter-month") { Log(Samples.transactions + Samples.transfer, filter = LogFilter(LogFilterType.Date, dateFrame = TimeFrame.Month)) }

    private val adjustment = Transaction(id = "ADJ", amount = BigDecimal("12.5"), currency = "USD", income = true, date = Samples.NOW.minusSeconds(60), note = "", transferId = "ADJ")

    /** iOS's Balances: a card for each account, and the cash apart from the goal. */
    @Test
    fun balances() = screenshot("log-balances") {
        val goal = Account(id = "GOAL", name = "Summer Trip", kind = AccountKind.Goal, startingBalance = BigDecimal(620), targetAmount = BigDecimal(1000))
        val card = Account(id = "CARD", name = "Credit card", kind = AccountKind.Debt, startingBalance = BigDecimal(-1500), targetAmount = BigDecimal(2000))
        LogContent(
            state = logState(Samples.transactions + Samples.transfer + adjustment, Samples.categories, Samples.accounts + goal + card, LogOptions(total = LogTotal.Balances), rates = null, now = Samples.NOW, zone = Samples.ZONE),
            onEdit = {}, onDelete = {}, onStopRepeating = {}, onTimeFrame = {}, onTotal = {},
        )
    }

    /** Pulling the list down past its top and letting go opens search; a short pull doesn't. */
    @Test
    fun pullingDownOpensSearch() {
        compose.setContent { DimeTheme(ColourScheme.Light) { Log(Samples.transactions) } }
        compose.onNodeWithText("Freelance").performTouchInput { down(center); moveBy(Offset(0f, 60.dp.toPx())); moveBy(Offset(0f, 10.dp.toPx())); up() }
        compose.waitForIdle()
        compose.onNodeWithText("Search by note, category, amount or date").assertDoesNotExist()
        compose.onNodeWithText("Freelance").performTouchInput { down(center); repeat(6) { moveBy(Offset(0f, 40.dp.toPx())) }; up() }
        compose.waitForIdle()
        compose.onNodeWithText("Search by note, category, amount or date").assertExists()
    }
}
