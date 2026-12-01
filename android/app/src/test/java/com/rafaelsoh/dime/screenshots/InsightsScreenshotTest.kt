package com.rafaelsoh.dime.screenshots

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.InsightsTimeFrame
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
        action: () -> Unit = {},
    ) {
        val state = insightsState(transactions, Samples.categories, InsightsOptions(timeFrame = timeFrame), 0, rates = null, now = Samples.NOW, zone = Samples.ZONE)
        val scheme = mutableStateOf(ColourScheme.Light)
        compose.setContent {
            CompositionLocalProvider(LocalGlassBlurEnabled provides blurEnabled) {
                DimeTheme(scheme.value) {
                    Box(Modifier.fillMaxSize()) {
                        InsightsContent(state, onStep = {}, onTimeFrame = {}, onEdit = {})
                        CustomTabBar(Tab.Insights, onSelect = {}, onAdd = {}, modifier = Modifier.align(Alignment.BottomCenter))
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
}
