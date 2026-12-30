package com.rafaelsoh.dime.data.prefs

import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

@RunWith(AndroidJUnit4::class)
@Config(sdk = [36])
class FirstLaunchTest {
    @Test fun onboardingComesBackUntilItsPastAccounts() = runTest {
        val settings = SettingsStore(ApplicationProvider.getApplicationContext())
        // Settings outlive a test, so this may not look like a first launch.
        settings.set(Keys.firstLaunch, true)
        assertTrue(settings.takeFirstLaunch())
        assertFalse(settings.flow(Keys.firstLaunch).first())
        assertTrue(settings.takeFirstLaunch())
        // As it is for someone who updates from a version without the key, too.
        settings.set(Keys.onboardingPending, false)
        assertFalse(settings.takeFirstLaunch())
    }
}
