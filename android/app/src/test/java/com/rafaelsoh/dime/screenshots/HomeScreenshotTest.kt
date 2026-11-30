package com.rafaelsoh.dime.screenshots

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.rafaelsoh.dime.ui.home.HomeScreen
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], qualifiers = PHONE)
class HomeScreenshotTest {
    @Test
    fun home() = screenshot("home") { HomeScreen() }
}
