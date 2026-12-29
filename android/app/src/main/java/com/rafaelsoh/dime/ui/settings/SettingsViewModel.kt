package com.rafaelsoh.dime.ui.settings

import android.content.ContentResolver
import android.net.Uri
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.rafaelsoh.dime.data.backup.BackupFile
import com.rafaelsoh.dime.data.backup.BackupService
import com.rafaelsoh.dime.data.backup.BackupSummary
import com.rafaelsoh.dime.data.backup.BackupJson
import com.rafaelsoh.dime.data.backup.restoreRows
import com.rafaelsoh.dime.data.backup.stoppedRepeating
import com.rafaelsoh.dime.data.db.DimeDao
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.Setting
import com.rafaelsoh.dime.data.prefs.SettingValues
import com.rafaelsoh.dime.data.prefs.SettingsStore
import com.rafaelsoh.dime.domain.BackupRead
import com.rafaelsoh.dime.domain.ExportCatalog
import com.rafaelsoh.dime.domain.DimeCsv
import com.rafaelsoh.dime.domain.ExportPeriod
import com.rafaelsoh.dime.domain.currency.ExchangeRateStore
import com.rafaelsoh.dime.domain.currency.RateSource
import com.rafaelsoh.dime.domain.currency.RefreshResult
import com.rafaelsoh.dime.domain.itemCount
import com.rafaelsoh.dime.domain.readBackup
import com.rafaelsoh.dime.t
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException
import java.time.Instant
import java.time.YearMonth
import java.time.ZoneId

/** Settings > Exchange Rates' figures. */
data class RatesInfo(val source: RateSource? = null, val lastUpdated: Instant? = null, val days: Int = 0)

/** A question or a result, asked or told in a sheet over the page. */
sealed interface Prompt {
    data class Restore(val backup: BackupSummary) : Prompt
    /** A backup file picked to import, and how many transactions this device has now. */
    data class Import(val file: BackupFile, val transactionsNow: Int) : Prompt
    /** Changing the main currency with data in the old one: relabel it, or convert it. */
    data class Currency(val old: String, val new: String) : Prompt
    data class Notice(val title: String, val message: String) : Prompt
}

data class SettingsState(
    val values: SettingValues = SettingValues(),
    /** Automatic backups, newest first. */
    val backups: List<BackupSummary> = emptyList(),
    /** The backup folder's name; null when there's none, or it's gone. */
    val folderName: String? = null,
    val rates: RatesInfo = RatesInfo(),
    /** Months with transactions, while Export Data is open. */
    val export: ExportCatalog? = null,
    /** Backing up, restoring or importing. */
    val working: Boolean = false,
    val prompt: Prompt? = null,
    val zone: ZoneId = ZoneId.systemDefault(),
)

/** What Settings' pages do. The defaults do nothing, for screenshots. */
interface SettingsActions {
    fun <T> set(setting: Setting<T>, value: T) {}
    fun categories() {}
    fun accounts() {}
    fun quickAdd() {}
    suspend fun refreshRates(): RefreshResult? = null
    fun backUpNow() {}
    fun askToRestore(backup: BackupSummary) {}
    fun confirm() {}
    fun dismissPrompt() {}
    /** Asks where to save a copy of the data, then saves it there. */
    fun exportBackup() {}
    /** Asks for a backup file, then offers to restore it. */
    fun importBackup() {}
    /** Asks for a CSV from Export Data, then adds what's in it. */
    fun importCsv() {}
    fun openExport() {}
    fun closeExport() {}
    /** Asks where to save the [period]'s CSV, then saves it there. */
    fun exportCsv(period: ExportPeriod) {}
    fun eraseAll() {}
    fun changeCurrency(code: String) {}
    fun confirmCurrency(relabel: Boolean) {}
    /** Asks for a folder to copy automatic backups to. */
    fun chooseBackupFolder() {}
    fun stopBackupFolder() {}
    fun setAppLock(on: Boolean) {}
    fun open(link: Link) {}
}

/** A file being saved, between asking where and writing it. */
sealed interface Outgoing {
    val fileName: String

    data class Csv(val period: ExportPeriod) : Outgoing {
        override val fileName get() = period.fileName
    }

    data class Backup(override val fileName: String) : Outgoing
}

class SettingsViewModel(
    private val dao: DimeDao,
    private val settings: SettingsStore,
    private val backups: BackupService,
    private val rates: ExchangeRateStore,
    private val files: ContentResolver,
    private val zone: ZoneId = ZoneId.systemDefault(),
) : ViewModel() {
    private val local = MutableStateFlow(SettingsState(backups = backups.store.list(), rates = ratesInfo(), zone = zone))

    val state: StateFlow<SettingsState> = combine(settings.all, local) { values, state -> state.copy(values = values) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), local.value)

    /** What the system's file picker is saving, once it says where. */
    private var outgoing: Outgoing? = null

    fun <T> set(setting: Setting<T>, value: T) {
        viewModelScope.launch { settings.set(setting, value) }
    }

    /** Saves something changed outside this view model. */
    fun perform(block: suspend () -> Unit) { work { block() } }

    suspend fun refreshRates(): RefreshResult {
        val result = rates.refresh(dao.foreignCurrencyDates(settings.flow(Keys.currency).first()), Instant.now(), force = true)
        local.update { it.copy(rates = ratesInfo()) }
        return result
    }

    private fun ratesInfo() = RatesInfo(rates.latestSource, rates.lastUpdated, rates.dayCount)

    /** Reads the backups and rates again, which change in the background. */
    fun reload() {
        local.update { it.copy(backups = backups.store.list(), rates = ratesInfo()) }
        viewModelScope.launch {
            val tree = settings.flow(Keys.backupFolder).first()
            val name = if (tree.isEmpty()) null else withContext(Dispatchers.IO) { backups.folder?.name(Uri.parse(tree)) }
            local.update { it.copy(folderName = name) }
        }
    }

    fun backUpNow() = work {
        backups.write(backups.file())
        reload()
    }

    fun askToRestore(backup: BackupSummary) = local.update { it.copy(prompt = Prompt.Restore(backup)) }

    fun dismissPrompt() = local.update { it.copy(prompt = null) }

    /** Goes ahead with the prompt's restore. */
    fun confirm() {
        val file: suspend () -> BackupFile = when (val prompt = local.value.prompt) {
            is Prompt.Restore -> ({ withContext(Dispatchers.IO) { backups.store.read(prompt.backup) } })
            is Prompt.Import -> ({ prompt.file })
            else -> return
        }
        dismissPrompt()
        work {
            // Read before backing up, which can push out the oldest backup.
            val backup = file()
            backups.backUpFirst()
            val rows = restoreRows(backup, dao.snapshot(), settings.flow(Keys.currency).first(), zone = zone)
            dao.insert(rows)
            reload()
            val count = rows.itemCount
            val stopped = stoppedRepeating(backup, rows)
            notify(
                if (count == 0) t("Nothing was missing") else t("Restore complete"),
                if (count == 0) t("Everything in this backup is already in Dime.") else t("Items added back: %lld.", count) + when (stopped) {
                    0 -> ""
                    1 -> " One repeating transaction came back without repeating, because its next date has passed. Turn it on again if you still need it."
                    else -> " $stopped repeating transactions came back without repeating, because their next dates have passed. Turn them on again if you still need them."
                },
            )
        }
    }

    fun prepare(file: Outgoing) {
        outgoing = file
    }

    /** Writes the file being saved to [uri], the place the person picked; null if they cancelled. */
    fun save(uri: Uri?) {
        val file = outgoing ?: return
        outgoing = null
        if (uri == null) return
        work {
            val text = when (file) {
                is Outgoing.Backup -> BackupJson.encode(backups.file())
                is Outgoing.Csv -> {
                    val data = dao.snapshot()
                    val inPeriod = data.transactions.filter { YearMonth.from(it.date.atZone(zone)) in file.period }
                    DimeCsv.write(inPeriod, data.categories.associateBy { it.id }, data.accounts.associateBy { it.id }, zone)
                }
            }
            withContext(Dispatchers.IO) {
                files.openOutputStream(uri, "wt")?.use { it.write(text.toByteArray()) } ?: throw IOException("Couldn't open $uri")
            }
        }
    }

    /** Reads the backup file at [uri] and asks whether to restore it; null if the person cancelled. */
    fun importBackup(uri: Uri?) {
        if (uri == null) return
        viewModelScope.launch {
            val text = read(uri) ?: return@launch
            val title = t("Couldn't Read File")
            when (val read = readBackup(text)) {
                is BackupRead.Backup -> local.update { it.copy(prompt = Prompt.Import(read.file, dao.transactionCount())) }
                BackupRead.Empty -> notify(title, t("This file is empty."))
                is BackupRead.Newer -> notify(title, t("This backup is from a newer version of Dime. Update Dime, then try again."))
                BackupRead.Unreadable -> notify(title, t("This file isn't a Dime backup, or it's damaged."))
            }
        }
    }

    /** From onboarding: a backup or a CSV, whichever [uri] is. A backup is JSON, and a CSV can't start as one does. */
    fun importFile(uri: Uri?) {
        if (uri == null) return
        viewModelScope.launch {
            val text = read(uri) ?: return@launch
            if (text.trimStart('\uFEFF', ' ', '\n', '\r').startsWith("{")) importBackup(uri) else importCsv(uri)
        }
    }

    /** Adds the transactions in the CSV that Export Data wrote at [uri], on iPhone or here; null if the person cancelled. */
    fun importCsv(uri: Uri?) {
        if (uri == null) return
        work {
            val text = read(uri) ?: return@work
            when (val result = DimeCsv.read(text, dao.snapshot(), settings.flow(Keys.currency).first())) {
                is DimeCsv.Result.Rows -> {
                    if (!result.rows.isEmpty) {
                        backups.backUpFirst()
                        dao.insert(result.rows)
                    }
                    val added = result.rows.transactions.size
                    val message = if (added == 1) t("1 transaction was added to Dime.") else t("%lld transactions were added to Dime.", added)
                    val skipped = if (result.skipped > 0) " " + t("%lld were already in Dime.", result.skipped) else ""
                    notify(t("Import Complete"), message + skipped)
                }
                is DimeCsv.Result.Unreadable -> notify(
                    t("Couldn't Read File"),
                    when (result.line) {
                        null -> t("This file is empty.")
                        1 -> t("This isn't a file from Export Data.")
                        else -> t("Line %lld of this file can't be read.", result.line)
                    },
                )
            }
        }
    }

    /** The file's text, or null after telling the person it couldn't be opened. */
    private suspend fun read(uri: Uri): String? {
        val text = withContext(Dispatchers.IO) {
            try {
                files.openInputStream(uri)?.use { it.readBytes().decodeToString() }
            } catch (_: IOException) {
                null
            } catch (_: SecurityException) {
                null
            }
        }
        if (text == null) notify(t("Couldn't Open File"), t("Dime couldn't finish. Please try again."))
        return text
    }

    fun openExport() {
        viewModelScope.launch {
            val months = dao.snapshot().transactions.map { YearMonth.from(it.date.atZone(zone)) }
            local.update { it.copy(export = ExportCatalog(months)) }
        }
    }

    fun closeExport() = local.update { it.copy(export = null) }

    fun eraseAll() = work {
        backups.backUpFirst()
        dao.eraseAll()
        // They name accounts that are gone.
        settings.set(Keys.lastUsedAccount, Keys.lastUsedAccount.default)
        settings.set(Keys.insightsAccount, Keys.insightsAccount.default)
        settings.set(Keys.savingsReminderDays, Keys.savingsReminderDays.default)
    }

    /** Asks which way to change the main currency, or changes it straight away when nothing is in the old one. */
    fun changeCurrency(new: String) = work {
        val old = settings.flow(Keys.currency).first()
        when {
            old == new -> Unit
            dao.countInMainCurrency(old) == 0 -> settings.set(Keys.currency, new)
            else -> local.update { it.copy(prompt = Prompt.Currency(old, new)) }
        }
    }

    /** iOS `MainCurrencyChangeManager`: backs up, then relabels everything as the new currency, or converts to it. */
    fun confirmCurrency(relabel: Boolean) {
        val prompt = local.value.prompt as? Prompt.Currency ?: return
        dismissPrompt()
        work {
            backups.backUpFirst()
            dao.changeMainCurrency(prompt.old, prompt.new, relabel)
            settings.set(Keys.currency, prompt.new)
            // New entries start in the new currency, not in the last one used.
            settings.set(Keys.recentCurrencies, "")
            reload()
        }
    }

    /** Copies automatic backups to the folder at [tree] from now on, starting with one now; null if the person cancelled. */
    fun chooseBackupFolder(tree: Uri?) {
        if (tree == null) return
        work {
            val folder = backups.folder ?: return@work
            forgetBackupFolder()
            folder.take(tree)
            settings.set(Keys.backupFolder, tree.toString())
            backups.write(backups.file())
            reload()
        }
    }

    fun stopBackupFolder() = work {
        forgetBackupFolder()
        reload()
    }

    private suspend fun forgetBackupFolder() {
        val old = settings.flow(Keys.backupFolder).first()
        if (old.isNotEmpty()) backups.folder?.release(Uri.parse(old))
        settings.set(Keys.backupFolder, "")
        settings.set(Keys.backupFolderFailed, false)
    }

    private fun notify(title: String, message: String) = local.update { it.copy(prompt = Prompt.Notice(title, message)) }

    /** Runs [block] with the page marked busy, telling the person if it fails. */
    private fun work(block: suspend () -> Unit) {
        if (local.value.working) return
        local.update { it.copy(working = true) }
        viewModelScope.launch {
            try {
                block()
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                notify(t("Something went wrong"), t("Dime couldn't finish. Please try again."))
            } finally {
                local.update { it.copy(working = false) }
            }
        }
    }
}
