package com.rafaelsoh.dime.screenshots

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.rafaelsoh.dime.Strings
import com.rafaelsoh.dime.ui.LockContent
import com.rafaelsoh.dime.ui.account.AccountActions
import com.rafaelsoh.dime.ui.account.AccountBalances
import com.rafaelsoh.dime.ui.account.AccountsContent
import com.rafaelsoh.dime.ui.account.AccountsMode
import com.rafaelsoh.dime.ui.category.CategoriesState
import com.rafaelsoh.dime.ui.category.CategoryActions
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.DimeTheme
import com.rafaelsoh.dime.ui.welcome.OnboardingCategories
import com.rafaelsoh.dime.ui.welcome.OnboardingReminders
import com.rafaelsoh.dime.ui.welcome.WelcomePage
import com.rafaelsoh.dime.ui.welcome.startingCategories
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.util.Locale

/** Onboarding: the welcome page, once its features have slid in, and the categories to start with. */
@OptIn(ExperimentalRoborazziApi::class)
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], qualifiers = PHONE)
class WelcomeScreenshotTest {
    @get:Rule val compose = createComposeRule()

    @Before fun loadEnglish() = Strings.load(ApplicationProvider.getApplicationContext<Context>().assets, Locale.ENGLISH)

    private fun capture(name: String, content: @Composable () -> Unit) {
        val scheme = mutableStateOf(ColourScheme.Light)
        compose.setContent { DimeTheme(scheme.value) { content() } }
        // The features slide in on a timer.
        compose.mainClock.advanceTimeBy(1_000)
        for (colourScheme in listOf(ColourScheme.Light, ColourScheme.Dark)) {
            scheme.value = colourScheme
            compose.waitForIdle()
            captureScreenRoboImage("build/screenshots/$name-${colourScheme.name.lowercase()}.png")
        }
    }

    @Test
    fun welcome() = capture("welcome") { WelcomePage(onStart = {}, onImport = {}) }

    /** The features slide in without moving anything: the name, the line under it and the last line stay put. */
    @Test
    fun welcomeHoldsStill() {
        compose.mainClock.autoAdvance = false
        compose.setContent { DimeTheme(ColourScheme.Light) { WelcomePage(onStart = {}, onImport = {}) } }
        fun places() = listOf("Dime", "The simple, private expense tracker", "Log in seconds", "Plan ahead", "No sign-up, no ads. Your data stays yours.", "Get Started")
            .map { compose.onNodeWithText(it, substring = true).fetchSemanticsNode().let { node -> node.layoutInfo.coordinates.positionInRoot().y to node.size } }
        compose.mainClock.advanceTimeByFrame()
        val first = places()
        repeat(80) { frame ->
            if (frame % 8 == 0) captureScreenRoboImage("build/screenshots/welcome-frame-%02d.png".format(frame))
            compose.mainClock.advanceTimeByFrame()
            assertEquals("frame $frame", first, places())
        }
    }

    @Test
    fun accounts() = capture("welcome-accounts") {
        AccountsContent(Samples.accounts, object : AccountActions {}, AccountsMode.Welcome, balances = AccountBalances("SGD", mapOf("main" to java.math.BigDecimal("1250.5"))))
    }

    @Test
    fun categories() = capture("welcome-categories") {
        OnboardingCategories(CategoriesState(loaded = true, categories = startingCategories()), object : CategoryActions {}, {}, {})
    }

    @Test
    fun reminders() = capture("welcome-reminders") { OnboardingReminders({}, {}, {}) }

    @Test
    fun locked() = capture("locked") { LockContent {} }
}
