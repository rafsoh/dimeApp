package com.rafaelsoh.dime.data.prefs

import android.content.Context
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

private val Context.dataStore by preferencesDataStore(name = "settings")

class Setting<T>(val key: Preferences.Key<T>, val default: T)

private fun flag(name: String, default: Boolean) = Setting(booleanPreferencesKey(name), default)
private fun number(name: String, default: Int) = Setting(intPreferencesKey(name), default)
private fun text(name: String, default: String) = Setting(stringPreferencesKey(name), default)

/**
 * Settings, under the same names and with the same defaults as iOS's `@AppStorage`, so ported code reads the
 * same. Add keys as screens are ported.
 */
object Keys {
    val firstLaunch = flag("firstLaunch", true)
    /** The main currency, ISO 4217. */
    val currency = text("currency", runCatching { Currency.getInstance(Locale.getDefault()).currencyCode }.getOrNull() ?: "USD")
    /** 0 follows the system, 1 light, 2 dark. */
    val colourScheme = number("colourScheme", 0)
    /** 1 Sunday … 7 Saturday. */
    val firstWeekday = number("firstWeekday", 1)
    /** 1…28. */
    val firstDayOfMonth = number("firstDayOfMonth", 1)
    val showCents = flag("showCents", true)
    val showExpenseOrIncomeSign = flag("showExpenseOrIncomeSign", true)
    val incomeTracking = flag("incomeTracking", true)
    val haptics = number("haptics", 1)
    /** Number entry on the add screen; fresh iOS installs get 2. */
    val numberEntryType = number("numberEntryType", 2)
    val confetti = flag("confetti", false)
}

class SettingsStore(private val context: Context) {
    fun <T> flow(setting: Setting<T>): Flow<T> = context.dataStore.data.map { it[setting.key] ?: setting.default }

    suspend fun <T> set(setting: Setting<T>, value: T) {
        context.dataStore.edit { it[setting.key] = value }
    }
}
