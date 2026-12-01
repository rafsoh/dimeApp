package com.rafaelsoh.dime.screenshots

import androidx.compose.foundation.layout.Box
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.rafaelsoh.dime.Strings
import com.rafaelsoh.dime.ui.budget.BudgetActions
import com.rafaelsoh.dime.ui.budget.BudgetContent
import com.rafaelsoh.dime.ui.budget.BudgetOptions
import com.rafaelsoh.dime.ui.budget.budgetState
import com.rafaelsoh.dime.ui.home.CustomTabBar
import com.rafaelsoh.dime.ui.home.Tab
import com.rafaelsoh.dime.ui.log.LogContent
import com.rafaelsoh.dime.ui.log.LogOptions
import com.rafaelsoh.dime.ui.log.logState
import org.junit.After
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.util.Locale

/** Log and Budget in German, whose longer words show where text doesn't fit. */
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], qualifiers = "de-$PHONE")
class GermanScreenshotTest {
    private val assets get() = ApplicationProvider.getApplicationContext<android.content.Context>().assets

    @Before fun german() = Strings.load(assets, Locale.GERMAN)

    @After fun english() = Strings.load(assets, Locale.ENGLISH)

    @Test
    fun log() = screenshot("log-de") {
        Box {
            LogContent(
                state = logState(
                    Samples.transactions + Samples.transfer + Samples.repeating, Samples.categories, Samples.accounts, LogOptions(),
                    rates = null, now = Samples.NOW, zone = Samples.ZONE,
                ),
                onEdit = {},
                onDelete = {},
                onStopRepeating = {},
                onTimeFrame = {},
                onTotal = {},
            )
            CustomTabBar(Tab.Log, onSelect = {}, onAdd = {}, modifier = Modifier.align(Alignment.BottomCenter))
        }
    }

    @Test
    fun budget() = screenshot("budget-de") {
        Box {
            val state = budgetState(
                Samples.budgets, Samples.transactions + Samples.transfer, Samples.categories, Samples.accounts, BudgetOptions(),
                rates = null, Samples.NOW, Samples.ZONE,
            )
            BudgetContent(state, object : BudgetActions {})
            CustomTabBar(Tab.Budget, onSelect = {}, onAdd = {}, modifier = Modifier.align(Alignment.BottomCenter))
        }
    }
}
