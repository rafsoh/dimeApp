package com.rafaelsoh.dime.data.prefs

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import java.util.Currency
import java.util.Locale

private val Context.dataStore: DataStore<Preferences> by preferencesDataStore(name = "settings")

/**
 * A setting stored under the same key, with the same default, as the iOS app group's UserDefaults
 * (`group.com.rafaelsoh.dime`), so ported code reads the same way.
 */
sealed class Setting<T>(val default: T) {
    abstract val key: Preferences.Key<T>

    class Bool(name: String, default: kotlin.Boolean) : Setting<kotlin.Boolean>(default) {
        override val key = booleanPreferencesKey(name)
    }

    class IntSetting(name: String, default: kotlin.Int) : Setting<kotlin.Int>(default) {
        override val key = intPreferencesKey(name)
    }

    class Str(name: String, default: String) : Setting<String>(default) {
        override val key = stringPreferencesKey(name)
    }
}

object Keys {
    val firstLaunch = Setting.Bool("firstLaunch", true)
    val currency = Setting.Str("currency", localeCurrency())

    /** 0 system, 1 light, 2 dark. */
    val colourScheme = Setting.IntSetting("colourScheme", 0)
    /** AppFont raw value. */
    val appFont = Setting.IntSetting("appFont", 0)

    /** 1 Sunday … 7 Saturday (Calendar.firstWeekday). Fresh installs start on Sunday (1). */
    val firstWeekday = Setting.IntSetting("firstWeekday", 1)
    val firstDayOfMonth = Setting.IntSetting("firstDayOfMonth", 1)

    val showCents = Setting.Bool("showCents", true)
    val showExpenseOrIncomeSign = Setting.Bool("showExpenseOrIncomeSign", true)
    val incomeTracking = Setting.Bool("incomeTracking", true)
    val animated = Setting.Bool("animated", true)
    val confetti = Setting.Bool("confetti", false)
    val chromatic = Setting.Bool("chromatic", false)
    val haptics = Setting.IntSetting("haptics", 1)
    /** Number entry on the add screen; fresh installs get 2. */
    val numberEntryType = Setting.IntSetting("numberEntryType", 2)
    val swapTimeLabel = Setting.Bool("swapTimeLabel", false)
    val categorySuggestions = Setting.Bool("categorySuggestions", true)

    val showUpcomingTransactions = Setting.Bool("showUpcomingTransactions", true)
    val showUpcomingTransactionsWhenUpcoming = Setting.Bool("showUpcomingTransactionsWhenUpcoming", false)

    val logTimeFrame = Setting.IntSetting("logTimeFrame", 2)
    val logInsightsTimeFrame = Setting.IntSetting("logInsightsTimeFrame", 2)
    val logInsightsType = Setting.IntSetting("logInsightsType", 1)
    val logViewLineGraph = Setting.Bool("logViewLineGraph", false)
    val chartTimeFrame = Setting.IntSetting("chartTimeFrame", 1)
    val budgetViewStyle = Setting.Bool("budgetViewStyle", false)

    val showNotifications = Setting.Bool("showNotifications", false)
    val notificationsEnabled = Setting.Bool("notificationsEnabled", true)
    val notificationOption = Setting.IntSetting("notificationOption", 1)

    val firstTransactionViewLaunch = Setting.Bool("firstTransactionViewLaunch", true)

    val mainAccountName = Setting.Str("mainAccountName", "")
    val mainAccountSymbol = Setting.Str("mainAccountSymbol", "")

    private fun localeCurrency(): String =
        runCatching { Currency.getInstance(Locale.getDefault()).currencyCode }.getOrNull() ?: "USD"
}

class SettingsStore(private val context: Context) {
    fun <T> flow(setting: Setting<T>): Flow<T> =
        context.dataStore.data.map { it[setting.key] ?: setting.default }

    suspend fun <T> set(setting: Setting<T>, value: T) {
        context.dataStore.edit { it[setting.key] = value }
    }
}
