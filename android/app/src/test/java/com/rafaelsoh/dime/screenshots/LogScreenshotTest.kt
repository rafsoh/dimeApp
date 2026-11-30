package com.rafaelsoh.dime.screenshots

import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.ui.home.CustomTabBar
import com.rafaelsoh.dime.ui.home.Tab
import com.rafaelsoh.dime.ui.log.LogContent
import com.rafaelsoh.dime.ui.log.LogOptions
import com.rafaelsoh.dime.ui.log.logState
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], qualifiers = PHONE)
class LogScreenshotTest {
    /** The log under the tab bar, as on the home screen. */
    @Composable
    private fun Log(transactions: List<Transaction>, options: LogOptions = LogOptions()) = Box {
        LogContent(
            state = logState(transactions, Samples.categories, Samples.accounts, options, rates = null, now = Samples.NOW, zone = Samples.ZONE),
            onEdit = {},
            onDelete = {},
            onStopRepeating = {},
            onTimeFrame = {},
            onTotal = {},
        )
        CustomTabBar(Tab.Log, onSelect = {}, onAdd = {}, modifier = Modifier.align(Alignment.BottomCenter))
    }

    @Test
    fun log() = screenshot("log") { Log(Samples.transactions + Samples.transfer) }

    @Test
    fun upcoming() = screenshot("log-upcoming") { Log(Samples.transactions + Samples.transfer + Samples.repeating) }

    @Test
    fun empty() = screenshot("log-empty") { Log(emptyList()) }
}
