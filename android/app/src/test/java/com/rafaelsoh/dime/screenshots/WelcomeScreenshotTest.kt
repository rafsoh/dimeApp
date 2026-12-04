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
import com.rafaelsoh.dime.ui.category.CategoriesContent
import com.rafaelsoh.dime.ui.category.CategoriesMode
import com.rafaelsoh.dime.ui.category.CategoriesState
import com.rafaelsoh.dime.ui.category.CategoryActions
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.DimeTheme
import com.rafaelsoh.dime.ui.welcome.WelcomePage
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
    fun welcome() = capture("welcome") { WelcomePage("1.0.0", "1", onStart = {}) }

    @Test
    fun suggestions() = capture("welcome-categories") {
        CategoriesContent(CategoriesState(loaded = true), object : CategoryActions {}, CategoriesMode.Welcome)
    }

    @Test
    fun someChosen() = capture("welcome-categories-chosen") {
        CategoriesContent(CategoriesState(loaded = true, categories = Samples.categories.take(2)), object : CategoryActions {}, CategoriesMode.Welcome)
    }
}
