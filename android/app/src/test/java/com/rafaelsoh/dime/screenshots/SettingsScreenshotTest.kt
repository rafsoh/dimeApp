package com.rafaelsoh.dime.screenshots

import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.datastore.preferences.core.preferencesOf
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.rafaelsoh.dime.data.backup.BackupSummary
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.domain.AmountEntry
import com.rafaelsoh.dime.ui.account.AdjustmentState
import com.rafaelsoh.dime.ui.account.BalanceAdjustmentPage
import com.rafaelsoh.dime.ui.components.CurrencyPicker
import java.math.BigDecimal
import com.rafaelsoh.dime.ui.account.AccountActions
import com.rafaelsoh.dime.ui.account.AccountBalances
import com.rafaelsoh.dime.ui.account.AccountEditor
import com.rafaelsoh.dime.ui.theme.Dime
import androidx.compose.foundation.background
import com.rafaelsoh.dime.ui.account.AccountsContent
import com.rafaelsoh.dime.ui.account.AccountsMode
import com.rafaelsoh.dime.data.prefs.SettingValues
import com.rafaelsoh.dime.domain.ExportCatalog
import com.rafaelsoh.dime.domain.currency.RateSource
import com.rafaelsoh.dime.ui.home.CustomTabBar
import com.rafaelsoh.dime.ui.home.Tab
import com.rafaelsoh.dime.ui.settings.ErasePage
import com.rafaelsoh.dime.ui.settings.Prompt
import com.rafaelsoh.dime.ui.settings.RatesInfo
import com.rafaelsoh.dime.ui.settings.SettingsActions
import com.rafaelsoh.dime.ui.settings.SettingsContent
import com.rafaelsoh.dime.ui.settings.SettingsPage
import com.rafaelsoh.dime.ui.settings.SettingsState
import com.rafaelsoh.dime.ui.theme.ColourScheme
import com.rafaelsoh.dime.ui.theme.DimeTheme
import org.junit.Rule
import org.junit.Before
import org.robolectric.Shadows.shadowOf
import androidx.test.core.app.ApplicationProvider
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.io.File
import java.time.Duration
import java.time.YearMonth

/** The Settings tab under the tab bar, some of its pages, and the sheets it opens (windows of their own, so captured whole). */
@OptIn(ExperimentalRoborazziApi::class)
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], qualifiers = PHONE)
class SettingsScreenshotTest {
    @get:Rule val compose = createComposeRule()

    private val state = SettingsState(
        values = SettingValues(preferencesOf(Keys.currency.key to "USD", Keys.colourScheme.key to 1)),
        backups = listOf(0L, 1L, 2L).map { BackupSummary(File("backup-$it"), Samples.NOW.minus(Duration.ofHours(21 * it + 2)), 120 - it.toInt()) },
        rates = RatesInfo(RateSource.CurrencyApi, Samples.NOW, 42),
        zone = Samples.ZONE,
    )

    @Composable
    private fun Settings(page: SettingsPage? = null, state: SettingsState = this.state) = Box {
        SettingsContent(state, page, {}, object : SettingsActions {}, "Version 3.1 (1)")
        CustomTabBar(Tab.Settings, onSelect = {}, onAdd = {}, modifier = Modifier.align(Alignment.BottomCenter))
    }

    private fun capture(name: String, content: @Composable () -> Unit) {
        val scheme = mutableStateOf(ColourScheme.Light)
        compose.setContent { DimeTheme(scheme.value) { content() } }
        for (colourScheme in listOf(ColourScheme.Light, ColourScheme.Dark)) {
            scheme.value = colourScheme
            compose.waitForIdle()
            captureScreenRoboImage("build/screenshots/$name-${colourScheme.name.lowercase()}.png")
        }
    }

    @Test fun list() = screenshot("settings") { Settings() }

    /** Allowed in Android's settings, or the page shows them off. */
    @Before fun allowNotifications() =
        shadowOf(ApplicationProvider.getApplicationContext<android.app.Application>()).grantPermissions(android.Manifest.permission.POST_NOTIFICATIONS)

    @Test fun notifications() = screenshot("settings-notifications") {
        Settings(SettingsPage.Notifications, state.copy(values = SettingValues(preferencesOf(Keys.showNotifications.key to true, Keys.notificationOption.key to 3))))
    }

    @Test fun appLock() = screenshot("settings-app-lock") {
        Settings(SettingsPage.AppLock, state.copy(values = SettingValues(preferencesOf(Keys.appLockEnabled.key to true))))
    }

    private fun adjustment(typed: String?, negative: Boolean = false) = AdjustmentState(
        "Trip to Japan", "SGD", false, if (typed == null) AmountEntry(2, true) else AmountEntry.of(BigDecimal(typed), 2, true), Samples.NOW,
        negative = negative, hasEntry = typed != null, balance = BigDecimal("1204.5"),
    )

    @Composable
    private fun Adjustment(state: AdjustmentState) = BalanceAdjustmentPage(state, {}, {}, {}, {}, Samples.NOW.atZone(Samples.ZONE))

    @Test fun adjustBalance() = screenshot("adjust-balance") { Adjustment(adjustment(null)) }

    @Test fun adjustBalanceTyped() = screenshot("adjust-balance-typed") { Adjustment(adjustment("1350")) }

    @Test fun currencyPicker() = screenshot("currency-picker") { CurrencyPicker("SGD", listOf("SGD", "JPY"), {}, {}) }

    /** Pushed from Settings like Categories, not a sheet. */
    @Test fun accounts() = screenshot("settings-accounts") {
        AccountsContent(Samples.accounts + Account(id = "CARD", name = "Credit Card", sortOrder = 2), object : AccountActions {}, AccountsMode.Settings, balances = AccountBalances("SGD", mapOf("main" to BigDecimal("1250.5"), "CARD" to BigDecimal("-84.2"), Samples.savings.id to BigDecimal("9000"))))
    }

    @Test fun accountEditor() = screenshot("account-editor") {
        Box(Modifier.background(Dime.colors.primaryBackground)) { AccountEditor(null, Samples.accounts, onSave = {}, onClose = {}) }
    }

    @Test fun accountIcons() = screenshot("account-editor-icons") {
        Box(Modifier.background(Dime.colors.primaryBackground)) { AccountEditor(Samples.savings, Samples.accounts, onSave = {}, onClose = {}, startsOnIcons = true) }
    }

    /** The icon takes the name's place, and the name takes it back, as iOS swaps the keyboards. */
    @Test fun iconsAndNameSwap() {
        compose.setContent { DimeTheme(ColourScheme.Light) { AccountEditor(Samples.savings, Samples.accounts, onSave = {}, onClose = {}) } }
        compose.onNodeWithContentDescription("creditcard").assertDoesNotExist()
        compose.onNodeWithContentDescription("Icon").performClick()
        compose.onNodeWithContentDescription("creditcard").assertExists()
        compose.onNodeWithText("Savings").performClick()
        compose.onNodeWithContentDescription("creditcard").assertDoesNotExist()
    }

    @Test fun currency() = screenshot("settings-currency") { Settings(SettingsPage.Currency) }

    @Test fun timeFrames() = screenshot("settings-time-frames") { Settings(SettingsPage.TimeFrames) }

    @Test fun exchangeRates() = screenshot("settings-exchange-rates") { Settings(SettingsPage.ExchangeRates) }

    @Test fun backups() = screenshot("settings-backups") { Settings(SettingsPage.Backups) }

    @Test fun numberEntry() = capture("settings-number-entry") { Settings(SettingsPage.NumberEntry) }

    @Test fun eraseConfirmation() = capture("settings-erase") { ErasePage(object : SettingsActions {}, {}, confirming = true) }

    @Test fun restored() = capture("settings-restored") {
        Settings(SettingsPage.Backups, state.copy(prompt = Prompt.Notice("Restore complete", "Items added back: 12.")))
    }

    @Test fun export() = capture("settings-export") {
        val months = List(3) { YearMonth.of(2025, 2) } + List(5) { YearMonth.of(2025, 1) } + YearMonth.of(2024, 11)
        Settings(state = state.copy(export = ExportCatalog(months)))
    }
}
