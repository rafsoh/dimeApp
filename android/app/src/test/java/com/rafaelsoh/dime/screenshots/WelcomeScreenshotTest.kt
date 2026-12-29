package com.rafaelsoh.dime.screenshots

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.junit4.v2.createComposeRule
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
