package com.rafaelsoh.dime.data.prefs

import android.content.Context
import androidx.datastore.core.handlers.ReplaceFileCorruptionHandler
import androidx.datastore.preferences.core.MutablePreferences
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.emptyPreferences
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.preferencesOf
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import java.util.Currency
import java.util.Locale

/**
 * A damaged file starts again with the defaults; without this, every launch would crash on reading it. It isn't a first
 * launch, so onboarding stays away from someone who has data.
 */
private val Context.dataStore by preferencesDataStore(
    name = "settings",
    corruptionHandler = ReplaceFileCorruptionHandler { preferencesOf(booleanPreferencesKey("firstLaunch") to false) },
)

class Setting<T>(val key: Preferences.Key<T>, val default: T)

private fun flag(name: String, default: Boolean) = Setting(booleanPreferencesKey(name), default)
private fun number(name: String, default: Int) = Setting(intPreferencesKey(name), default)
private fun text(name: String, default: String) = Setting(stringPreferencesKey(name), default)

/**
 * Settings, under the same names and with the same defaults as iOS's `@AppStorage`, so ported code reads the
 * same. Add keys as screens are ported.
 */
object Keys {
    val savingsReminderDays = text("savingsReminderDays", "")
    val savingsIntroSeen = flag("savingsIntroSeen", false)
    val firstLaunch = flag("firstLaunch", true)
    /** Set at the first launch and cleared at Continue on onboarding's Accounts, so leaving before that shows it again. */
    val onboardingPending = flag("onboardingPending", false)
    // Settings > Notifications.
    val showNotifications = flag("showNotifications", false)
    val dailyReminder = flag("dailyReminderEnabled", true)
    val upcomingCharges = flag("upcomingChargeRemindersEnabled", true)
    /** How many days ahead a charge is announced, 0…7. */
    val upcomingChargeLeadDays = number("upcomingChargeLeadDays", 1)
    /** 1 every morning, 2 every evening, 3 [customHour] and [customMinute]. */
    val notificationOption = number("notificationOption", 1)
    val customHour = number("customHour", 20)
    val customMinute = number("customMinute", 0)
    val appLockEnabled = flag("appLockEnabled", false)
    /** Seconds after unlocking in which Dime stays unlocked. */
    val appLockGracePeriod = number("appLockGracePeriod", 0)
    /** Android's own: the folder automatic backups are copied to, as a tree URI, or empty for none. */
    val backupFolder = text("backupFolder", "")
    /** Android's own: the last copy to [backupFolder] couldn't be saved. */
    val backupFolderFailed = flag("backupFolderFailed", false)
    /** The main currency, ISO 4217. */
    val currency = text("currency", runCatching { Currency.getInstance(Locale.getDefault()).currencyCode }.getOrNull() ?: "USD")
    /** The last currencies entries were made in, newest first (iOS `recentCurrencies`); see `Currencies.recent`. */
    val recentCurrencies = text("recentCurrencies", "")
    /** 0 follows the system, 1 light, 2 dark. */
    val colourScheme = number("colourScheme", 0)
    /** 1 Sunday … 7 Saturday. */
    val firstWeekday = number("firstWeekday", 1)
    /** 1…28, or 31 for the last day of each month. */
    val firstDayOfMonth = number("firstDayOfMonth", 1)
    val showCents = flag("showCents", true)
    val showExpenseOrIncomeSign = flag("showExpenseOrIncomeSign", true)
    val incomeTracking = flag("incomeTracking", true)
    val haptics = number("haptics", 1)
    /** Number entry on the add screen; fresh iOS installs get 2. */
    val numberEntryType = number("numberEntryType", 2)
    val confetti = flag("confetti", false)
    /** The log header's time frame: 1 today, 2 this week, 3 this month, 4 this year, 5 all time. */
    val logInsightsTimeFrame = number("logInsightsTimeFrame", 2)
    /** The log header's total: 1 net, 2 income, 3 spent, 4 balances. */
    val logInsightsType = number("logInsightsType", 1)
    val showUpcomingTransactions = flag("showUpcomingTransactions", true)
    /** Upcoming shows only the next two weeks. */
    val showUpcomingTransactionsWhenUpcoming = flag("showUpcomingTransactionsWhenUpcoming", false)
    /** Rows show the category instead of the time. */
    val swapTimeLabel = flag("swapTimeLabel", false)
    /** Insights' time frame: 1 week, 2 month, 3 year, 4 quarter. */
    val chartTimeFrame = number("chartTimeFrame", 1)
    /** Budgets in one column rather than two (Feature Lab). */
    val budgetViewStyle = flag("budgetViewStyle", false)
    /** The orders the Plan tab's cards were dragged into, on this device; see `LocalOrder`. */
    val budgetOrder = text("localOrder.budgets", "")
    val goalOrder = text("localOrder.goals", "")
    val debtOrder = text("localOrder.debts", "")
    /** The categories page shows suggested categories. */
    val categorySuggestions = flag("categorySuggestions", true)
    /** New transactions go into the account the last one went into (iOS `AccountPreferences`); "main" or an id. */
    val lastUsedAccount = text("lastUsedAccount", "main")
    /** The account Insights shows; empty for every account (iOS `InsightsAccountFilter`). */
    val insightsAccount = text("insightsAccount", "")
    /** What Insights' top row has picked: spent, income or transfers (iOS `InsightsSide`). */
    val insightsSide = text("insightsSide", "spent")

    /** What iOS sets on the first launch. Most equal their defaults; the currency is pinned so a locale change can't move it. */
    internal val firstLaunchDefaults = listOf(firstWeekday, haptics, firstDayOfMonth, confetti, showCents, numberEntryType, currency)
}

/** Every setting at once, for a screen that shows many: `values[Keys.showCents]`. */
data class SettingValues(private val preferences: Preferences = emptyPreferences()) {
    operator fun <T> get(setting: Setting<T>): T = preferences[setting.key] ?: setting.default
}

class SettingsStore(private val context: Context) {
    fun <T> flow(setting: Setting<T>): Flow<T> = context.dataStore.data.map { it[setting.key] ?: setting.default }

    /** One flow for good: a new one each time would restart whatever collects it in a composable, redrawing nonstop. */
    val all: Flow<SettingValues> = context.dataStore.data.map(::SettingValues)

    suspend fun <T> set(setting: Setting<T>, value: T) {
        context.dataStore.edit { it[setting.key] = value }
    }

    suspend fun setSavingsReminder(accountId: String, day: Int?) {
        context.dataStore.edit { prefs ->
            val key = Keys.savingsReminderDays.key
            val days = savingsReminderDays(prefs[key].orEmpty()).toMutableMap()
            if (day != null && day in 1..28) days[accountId] = day else days.remove(accountId)
            prefs[key] = days.entries.joinToString(",") { (id, value) -> "$id:$value" }
        }
    }

    /**
     * Whether this launch opens on onboarding (iOS `Onboarding.isPending`): the first one, and any after it until
     * [Keys.onboardingPending] is cleared. The first stores the first-launch defaults and clears [Keys.firstLaunch].
     */
    suspend fun takeFirstLaunch(): Boolean {
        var first = false
        context.dataStore.edit { prefs ->
            val isNew = prefs[Keys.firstLaunch.key] ?: Keys.firstLaunch.default
            first = isNew || prefs[Keys.onboardingPending.key] == true
            if (isNew) {
                prefs[Keys.firstLaunch.key] = false
                prefs[Keys.onboardingPending.key] = true
                prefs[Keys.savingsIntroSeen.key] = true
                Keys.firstLaunchDefaults.forEach { prefs.pin(it) }
            }
        }
        return first
    }

    private fun <T> MutablePreferences.pin(setting: Setting<T>) {
        this[setting.key] = this[setting.key] ?: setting.default
    }
}


fun savingsReminderDays(stored: String): Map<String, Int> =
    stored.split(',').mapNotNull { entry ->
        val id = entry.substringBeforeLast(':')
        entry.substringAfterLast(':').toIntOrNull()?.takeIf { it in 1..28 && id.isNotEmpty() }?.let { id to it }
    }.toMap()
