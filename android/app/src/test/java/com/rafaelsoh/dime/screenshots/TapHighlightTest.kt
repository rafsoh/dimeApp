package com.rafaelsoh.dime.screenshots

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.rafaelsoh.dime.ui.account.AccountToken
import com.rafaelsoh.dime.ui.components.CurrencyPicker
import com.rafaelsoh.dime.ui.components.GlassPopoverMenu
import com.rafaelsoh.dime.ui.components.GlassPopoverRow
import com.rafaelsoh.dime.ui.components.LocalGlassBlurEnabled
import com.rafaelsoh.dime.ui.settings.ButtonRow
import com.rafaelsoh.dime.ui.settings.Section
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.Dime
import com.rafaelsoh.dime.ui.theme.DimeTheme
import com.rafaelsoh.dime.ui.transaction.CategoryToken
import com.rafaelsoh.dime.ui.transaction.DateButton
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/** What a finger held down on a control looks like. */
@OptIn(ExperimentalRoborazziApi::class)
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], qualifiers = PHONE)
class TapHighlightTest {
    @get:Rule val compose = createComposeRule()

    /** A control with no shape of its own gets round corners, and nothing is left once the finger lifts. */
    @Test fun roundsAControlWithoutAShape() {
        compose.setContent {
            DimeTheme(ColourScheme.Light) {
                Box(Modifier.testTag("page").size(120.dp).background(Dime.colors.primaryBackground), contentAlignment = Alignment.Center) {
                    Box(Modifier.testTag("control").size(80.dp, 48.dp).clickable {})
                }
            }
        }
        val control = compose.onNodeWithTag("control")
        fun corner() = control.captureToImage().toPixelMap().let { it[1, 1] }
        fun middle() = control.captureToImage().toPixelMap().let { it[it.width / 2, it.height / 2] }
        val untouched = middle()
        control.performTouchInput { down(center) }
        compose.waitForIdle()
        assertNotEquals("the tap shows", untouched, middle())
        assertEquals("the corner stays clear", untouched, corner())
        control.performTouchInput { up() }
        compose.waitForIdle()
        assertEquals("it fades away", untouched, middle())
    }

    private fun held(name: String, text: String, content: @Composable () -> Unit) {
        compose.setContent {
            CompositionLocalProvider(LocalGlassBlurEnabled provides false) {
                DimeTheme(ColourScheme.Light) { Box(Modifier.fillMaxSize().background(Dime.colors.primaryBackground).padding(24.dp)) { content() } }
            }
        }
        compose.onNodeWithText(text, useUnmergedTree = true).performTouchInput { down(center) }
        // A page that scrolls waits to see whether the finger is scrolling.
        compose.mainClock.advanceTimeBy(500)
        compose.waitForIdle()
        captureScreenRoboImage("build/screenshots/tap-$name.png")
    }

    @Composable private fun Labels() = Column {
        DateButton(Samples.NOW, Samples.NOW.atZone(Samples.ZONE)) {}
        CategoryToken(Samples.food, {})
        AccountToken("Everyday", "creditcard", {})
    }

    @Test fun account() = held("account", "Everyday") { Labels() }

    @Test fun category() = held("category", "${Samples.food.emoji} ${Samples.food.name}") { Labels() }

    @Test fun settingsRow() = held("settings-row", "Back Up Now") { Section { ButtonRow("Back Up Now", {}); ButtonRow("Restore", {}) } }

    @Test fun currency() = held("currency", "AED") { CurrencyPicker("USD", listOf("USD"), {}, {}) }

    @Test fun menuRow() = held("menu-row", "Income") {
        Box { Text("Menu"); GlassPopoverMenu({}) { GlassPopoverRow("Expense", {}, selected = true); GlassPopoverRow("Income", {}) } }
    }
}
