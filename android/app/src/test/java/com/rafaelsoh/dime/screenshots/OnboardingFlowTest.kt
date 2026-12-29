package com.rafaelsoh.dime.screenshots

import android.app.Application
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createEmptyComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.rafaelsoh.dime.DimeApplication
import com.rafaelsoh.dime.MainActivity
import com.rafaelsoh.dime.data.prefs.Keys
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/** The first launch in the real app, from the welcome page to the home screen. */
@OptIn(ExperimentalRoborazziApi::class, ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], qualifiers = PHONE)
class OnboardingFlowTest {
    @get:Rule val compose = createEmptyComposeRule()

    @Test
    fun endsOnTheHomeScreenWithNothingOpen() {
        // Settings outlive a test, so this may not look like a first launch.
        val app = ApplicationProvider.getApplicationContext<Application>() as DimeApplication
        runBlocking {
            app.settings.set(Keys.firstLaunch, true)
            app.settings.set(Keys.appLockEnabled, false)
        }
        ActivityScenario.launch(MainActivity::class.java)
        compose.waitUntilAtLeastOneExists(hasText("Get Started"), 10_000)
        compose.onNodeWithText("Get Started").performClick()
        compose.waitUntilAtLeastOneExists(hasText("Primary Currency"), 10_000)
        compose.waitForIdle()
        compose.onNodeWithText("Continue").performClick()
        compose.waitUntilAtLeastOneExists(hasText("Groceries"), 10_000)
        compose.waitForIdle()
        captureScreenRoboImage("build/screenshots/onboarding-flow-categories.png")
        compose.onNodeWithText("Continue").performClick()
        compose.waitUntilAtLeastOneExists(hasText("Not Now"), 10_000)
        compose.waitForIdle()
        compose.onNodeWithText("Not Now").performClick()
        compose.waitUntilDoesNotExist(hasText("Not Now"), 10_000)
        compose.waitForIdle()
        captureScreenRoboImage("build/screenshots/onboarding-flow-home.png")
        // The entry sheet's kind picker and its number pad.
        assertEquals(0, compose.onAllNodesWithText("Expense").fetchSemanticsNodes().size)
        assertEquals(0, compose.onAllNodesWithText("7").fetchSemanticsNodes().size)
    }
}
