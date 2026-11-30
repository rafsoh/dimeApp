package com.rafaelsoh.dime

import android.app.Application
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

    /**
     * Runs each time the app comes to the foreground: logs repeats that came due, backs up if it's time, and
     * fetches exchange rates for foreign transactions.
     */
    suspend fun catchUp(now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()) {
        val mainCurrency = settings.flow(Keys.currency).first()
        dao.logDueRepeats(today = now.atZone(zone).toLocalDate(), zone = zone)

        if (backups.isDue(now)) {
            val data = dao.snapshot()
            if (data.transactions.isNotEmpty()) backups.write(backupOf(data, mainCurrency, now, zone))
        }

        exchangeRates.refresh(dao.foreignCurrencyDates(mainCurrency), now)
    }
}
