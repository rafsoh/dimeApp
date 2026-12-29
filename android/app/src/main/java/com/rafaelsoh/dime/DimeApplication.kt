package com.rafaelsoh.dime

import com.rafaelsoh.dime.data.db.AccountKind
import kotlinx.coroutines.flow.collectIndexed
import android.app.Application
import android.content.res.Configuration
import android.util.Log
import com.rafaelsoh.dime.data.prefs.savingsReminderDays
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.integration.refreshWidgets
import com.rafaelsoh.dime.integration.reminderTime
import com.rafaelsoh.dime.integration.scheduleDailyReminders
import com.rafaelsoh.dime.integration.scheduleSavingsReminders
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.distinctUntilChangedBy
import kotlinx.coroutines.launch
import com.rafaelsoh.dime.data.backup.BackupStore
import com.rafaelsoh.dime.data.backup.BackupFolder
import com.rafaelsoh.dime.data.backup.BackupService
import com.rafaelsoh.dime.data.backup.restoreRows
import com.rafaelsoh.dime.data.db.DatabaseRescue
import com.rafaelsoh.dime.ui.AppLock
import com.rafaelsoh.dime.ui.Problems
import com.rafaelsoh.dime.ui.settings.dateTimeText
import com.rafaelsoh.dime.data.db.DimeDao
import com.rafaelsoh.dime.data.db.DimeDatabase
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingsStore
import com.rafaelsoh.dime.domain.currency.ExchangeRateStore
import kotlinx.coroutines.flow.first
import java.io.File
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/** Holds the app's singletons. Small enough for manual wiring; no DI framework. */
class DimeApplication : Application() {
    private val rescue by lazy { DatabaseRescue(this, DimeDatabase.FILE_NAME) }
    private val database by lazy { DimeDatabase.build(this, rescue) }
    val dao: DimeDao get() = database.dao()
    val settings by lazy { SettingsStore(this) }
    val backups by lazy { BackupService(dao, settings, BackupStore(File(filesDir, "backups")), BackupFolder(contentResolver)) }
    val exchangeRates by lazy { ExchangeRateStore(File(filesDir, "exchange_rates.json")) }

    val appLock = AppLock()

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
        keepRatesCurrent()
        background.launch {
            settings.all.distinctUntilChangedBy { v -> listOf(v[Keys.showNotifications], v[Keys.dailyReminder], v[Keys.upcomingCharges]) to reminderTime(v) }
                .collectIndexed { index, values -> attempt("schedule reminders") { scheduleDailyReminders(this@DimeApplication, values, opening = index == 0) } }
        }
        background.launch {
            combine(dao.accounts(), settings.flow(Keys.savingsReminderDays).distinctUntilChanged()) { accounts, days ->
                val plans = accounts.filter { it.kind != AccountKind.Everyday }
                plans to savingsReminderDays(days).filterKeys { id -> plans.any { it.id == id } }
            }.distinctUntilChangedBy { (_, days) -> days }
                .collectIndexed { index, (plans, days) -> attempt("schedule reminders") { scheduleSavingsReminders(this@DimeApplication, plans, days, opening = index == 0) } }
        }
    }

    /** Fetches rates as soon as they're needed: after an import, a change of currency, or an entry in a new one. */
    @OptIn(ExperimentalCoroutinesApi::class, FlowPreview::class)
    private fun keepRatesCurrent() = background.launch {
        settings.flow(Keys.currency).distinctUntilChanged()
            .flatMapLatest { dao.foreignCurrencyDatesFlow(it) }
            .distinctUntilChanged().debounce(1_000)
            .collect { dates -> if (dates.isNotEmpty()) attempt("refresh rates") { exchangeRates.refresh(dates, Instant.now()) } }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        Strings.load(assets, newConfig.locales[0])
        background.launch { updateWidgets() }
    }

    private suspend fun updateWidgets() = attempt("refresh widgets") { refreshWidgets(this) }

    /** Runs [block], and logs a failure rather than crashing: a full disk mustn't stop Dime from opening. */
    private suspend fun attempt(what: String, block: suspend () -> Unit) {
        try {
            block()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            Log.w("Dime", "Could not $what", error)
        }
    }

    /** After a damaged database was moved aside, brings back the newest backup and says so. */
    private suspend fun recoverIfNeeded(mainCurrency: String, today: LocalDate, zone: ZoneId) {
        // Opens the database, which is when damage shows.
        dao.transactionCount()
        if (!rescue.isRecoveryDue) return
        val backup = backups.store.newestReadable()
        if (backup != null) dao.insert(restoreRows(backup, dao.snapshot(), mainCurrency, today, zone))
        rescue.recovered()
        Problems.report(
            "Dime's data was damaged",
            if (backup != null) "Dime restored your backup from ${dateTimeText(backup.createdAt, zone)}. Anything you added after that needs adding again. The damaged file is kept on this device."
            else "There was no backup on this device to restore. The damaged file is kept, so please don't delete Dime, and contact support.",
        )
    }

    /**
     * Runs each time the app comes to the foreground: logs repeats that came due, backs up if it's time, and
     * fetches exchange rates for foreign transactions.
     */
    suspend fun catchUp(now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()) {
        val mainCurrency = settings.flow(Keys.currency).first()
        val converter = CurrencyConverter(mainCurrency, exchangeRates)
        val today = now.atZone(zone).toLocalDate()
        attempt("recover the database") { recoverIfNeeded(mainCurrency, today, zone) }
        // Before anything is logged, so a backup never waits on it.
        attempt("back up") { backups.backUpIfDue(now) }
        attempt("log repeats") { dao.logDueRepeats(today, zone, converter, t("Interest")) }
        attempt("refresh rates") { exchangeRates.refresh(dao.foreignCurrencyDates(mainCurrency), now) }
        attempt("log repeats") { dao.logDueRepeats(today, zone, converter, t("Interest")) }
        updateWidgets()
    }
}
