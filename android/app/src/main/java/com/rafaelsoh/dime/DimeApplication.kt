package com.rafaelsoh.dime

import android.app.Application
import android.content.res.Configuration
import android.util.Log
import com.rafaelsoh.dime.data.prefs.savingsReminderDays
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.integration.refreshWidgets
import com.rafaelsoh.dime.integration.scheduleSavingsReminders
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import com.rafaelsoh.dime.data.backup.BackupStore
import com.rafaelsoh.dime.data.backup.backupOf
import com.rafaelsoh.dime.data.db.DimeDao
import com.rafaelsoh.dime.data.db.DimeDatabase
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingsStore
import com.rafaelsoh.dime.domain.currency.ExchangeRateStore
import kotlinx.coroutines.flow.first
import java.io.File
import java.time.Instant
import java.time.ZoneId

/** Holds the app's singletons. Small enough for manual wiring; no DI framework. */
class DimeApplication : Application() {
    private val database by lazy { DimeDatabase.build(this) }
    val dao: DimeDao get() = database.dao()
    val settings by lazy { SettingsStore(this) }
    val backups by lazy { BackupStore(File(filesDir, "backups")) }
    val exchangeRates by lazy { ExchangeRateStore(File(filesDir, "exchange_rates.json")) }

    private val background = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    override fun onCreate() {
        super.onCreate()
        Strings.load(assets, resources.configuration.locales[0])
        background.launch {
            combine(
                database.invalidationTracker.createFlow("accounts", "transactions", "budgets", "categories", "quick_adds"),
                settings.all,
            ) { _, _ -> Unit }.collect { updateWidgets() }
        }
        background.launch {
            combine(dao.accounts(), settings.flow(Keys.savingsReminderDays).distinctUntilChanged()) { accounts, days ->
                accounts to savingsReminderDays(days)
            }.collect { (accounts, days) -> scheduleSavingsReminders(this@DimeApplication, accounts, days) }
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        Strings.load(assets, newConfig.locales[0])
        background.launch { updateWidgets() }
    }

    private suspend fun updateWidgets() {
        try {
            refreshWidgets(this)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            Log.w("Dime", "Could not refresh widgets", error)
        }
    }

    /**
     * Runs each time the app comes to the foreground: logs repeats that came due, backs up if it's time, and
     * fetches exchange rates for foreign transactions.
     */
    suspend fun catchUp(now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()) {
        val mainCurrency = settings.flow(Keys.currency).first()
        val converter = CurrencyConverter(mainCurrency, exchangeRates)
        val today = now.atZone(zone).toLocalDate()
        dao.logDueRepeats(today, zone, converter, t("Interest"))

        if (backups.isDue(now)) {
            val data = dao.snapshot()
            if (data.transactions.isNotEmpty() || data.accounts.any { it.kind != com.rafaelsoh.dime.data.db.AccountKind.Everyday }) backups.write(backupOf(data, mainCurrency, now, zone))
        }

        exchangeRates.refresh(dao.foreignCurrencyDates(mainCurrency), now)
        dao.logDueRepeats(today, zone, converter, t("Interest"))
        updateWidgets()
    }
}
