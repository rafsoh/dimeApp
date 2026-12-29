package com.rafaelsoh.dime.screenshots

import androidx.datastore.preferences.core.preferencesOf
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingValues
import com.rafaelsoh.dime.domain.Money
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.plan.SavingsEditorSheet
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.DimeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.math.BigDecimal
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

@OptIn(ExperimentalRoborazziApi::class)
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], qualifiers = PHONE)
class SavingsEditorScreenshotTest {
    @get:Rule val compose = createComposeRule()

    @Test fun createsADatedGoalWithAnIconAndAMonthlyReminder() {
        var saved: Account? = null
        var opening: BigDecimal? = null
        var reminder: Int? = null
        launch(AccountKind.Goal, ColourScheme.Light) { account, amount, day ->
            saved = account
            opening = amount
            reminder = day
        }

        capture("goal-editor-name")
        tap(t("Icon"))
        tap("airplane")
        compose.onNode(hasSetTextAction()).performTextInput("Summer trip")
        tap(t("Next"))
        capture("goal-editor-keypad")
        enterNumber("1200")

        tap("${t("When")}, ${t("with no deadline")}")
        compose.onNodeWithText(t("by a date")).performClick()
        capture("goal-editor-deadline")
        val deadline = Samples.TODAY.plusYears(1)
        tap(deadline.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.FULL)))
        val monthly = Money.format(BigDecimal(100), "USD", showCents = false)
        compose.onNodeWithText(t("≈ %@ a month", monthly)).assertExists()

        tap("${t("Remind me")}, ${t("never")}")
        capture("goal-editor-reminder")
        tap("15th")
        // The picker stays visible briefly to show the selected day before the Add button returns.
        compose.waitUntil(5_000) { compose.onAllNodesWithText(t("Add Goal")).fetchSemanticsNodes().size == 1 }
        compose.onNodeWithText(t("Add Goal")).performClick()
        compose.runOnIdle {
            assertEquals("Summer trip", saved?.name)
            assertEquals("airplane", saved?.symbol)
            assertEquals(BigDecimal(1200), saved?.targetAmount)
            assertEquals(deadline.atStartOfDay(Samples.ZONE).toInstant(), saved?.targetDate)
            assertEquals(BigDecimal.ZERO, opening)
            assertEquals(15, reminder)
        }
    }

    @Test fun createsADebtWithAnInterestRateAndLivePayoffHint() {
        var saved: Account? = null
        var owed: BigDecimal? = null
        launch(AccountKind.Debt, ColourScheme.Dark) { account, amount, _ ->
            saved = account
            owed = amount
        }

        compose.onNode(hasSetTextAction()).performTextInput("Car loan")
        tap(t("Next"))
        enterNumber("1000")
        tap("${t("Interest")}, ${t("no interest")}")
        enterNumber("12")
        tap("${t("Monthly payment")}, ${Money.format(BigDecimal.ZERO, "USD", showCents = false)}")
        enterNumber("100")
        compose.onNodeWithText("Paid off around", substring = true).assertExists()
        capture("debt-editor-payoff")
        compose.onNodeWithText(t("Add Debt")).performClick()

        compose.runOnIdle {
            assertEquals("Car loan", saved?.name)
            assertEquals(BigDecimal(1000), owed)
            assertEquals(BigDecimal(12), saved?.interestRate)
            assertEquals(BigDecimal(100), saved?.paymentAmount)
        }
    }

    private fun launch(kind: AccountKind, scheme: ColourScheme, onSave: (Account, BigDecimal?, Int?) -> Unit) {
        val settings = SettingValues(preferencesOf(Keys.currency.key to "USD", Keys.numberEntryType.key to 2))
        compose.setContent {
            DimeTheme(scheme) {
                SavingsEditorSheet(kind, null, Samples.accounts, settings, null, Samples.TODAY, Samples.ZONE, onDismiss = {}) { edit ->
                    onSave(edit.account, edit.openingOrOwed, edit.reminder)
                    true
                }
            }
        }
    }

    private fun enterNumber(digits: String) {
        digits.forEach { compose.onNodeWithText(it.toString()).performClick() }
        tap(t("Save"))
    }

    private fun capture(name: String) {
        compose.waitForIdle()
        captureScreenRoboImage("build/screenshots/$name.png")
    }

    private fun tap(description: String) = compose.onNodeWithContentDescription(description).performClick()
}
