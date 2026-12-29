package com.rafaelsoh.dime.ui.settings

import android.content.Context
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.rafaelsoh.dime.data.backup.BackupService
import com.rafaelsoh.dime.data.backup.BackupStore
import com.rafaelsoh.dime.data.db.DimeDatabase
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingsStore
import com.rafaelsoh.dime.domain.currency.ExchangeRateStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.io.File
import java.math.BigDecimal
import java.time.Instant
import java.time.ZoneId

/** Moving data in and out through files, which is how people move to Android: what's added, and what they're told. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36])
class SettingsViewModelTest {
    @get:Rule val folder = TemporaryFolder()
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val zone = ZoneId.of("Asia/Singapore")
    private val databases = mutableListOf<DimeDatabase>()

    @Before fun main() = Dispatchers.setMain(UnconfinedTestDispatcher())

    @After fun close() {
        databases.forEach { it.close() }
        Dispatchers.resetMain()
    }

    /** A phone with an empty database, whose Settings state is kept current as the screen would. */
    private suspend fun TestScope.device(): Pair<SettingsViewModel, DimeDatabase> {
        val db = DimeDatabase.inMemory(context).also { databases += it }
        db.dao().insertIfMissing(DimeDatabase.mainAccount())
        val settings = SettingsStore(context).apply { set(Keys.currency, "SGD") }
        val rates = ExchangeRateStore(folder.newFile(), zone) { null }
        val viewModel = SettingsViewModel(db.dao(), settings, BackupService(db.dao(), settings, BackupStore(folder.newFolder()), null, zone), rates, context.contentResolver, zone)
        backgroundScope.launch { viewModel.state.collect {} }
        return viewModel to db
    }

    private fun file(text: String): Uri = Uri.fromFile(folder.newFile().apply { writeText(text) })

    /** The next message, which is then dismissed. */
    private suspend fun SettingsViewModel.notice(): Prompt.Notice {
        val notice = state.first { it.prompt is Prompt.Notice }.prompt as Prompt.Notice
        dismissPrompt()
        state.first { it.prompt == null }
        return notice
    }

    private val csv = """
        Date,Note,Amount,Category,Type,Currency,Account
        2025-02-11 21:13:00 +0800,"Fish, chips",5.99,Food,Expense,SGD,Main
        2025-02-10 09:00:00 +0800,Salary,3000.00,Salary,Income,SGD,Main
    """.trimIndent()

    @Test fun importsAnIphoneExportOnce() = runTest {
        val (viewModel, db) = device()

        viewModel.importCsv(file(csv))
        assertEquals(Prompt.Notice("Import Complete", "2 transactions were added to Dime."), viewModel.notice())
        assertEquals(2, db.dao().transactionCount())

        viewModel.importCsv(file(csv))
        assertEquals("0 transactions were added to Dime. 2 were already in Dime.", viewModel.notice().message)
        assertEquals(2, db.dao().transactionCount())
    }

    @Test fun explainsAFileThatIsntAnExport() = runTest {
        val (viewModel, _) = device()
        viewModel.importCsv(file("Name,Price\nTea,3\n"))
        assertEquals(Prompt.Notice("Couldn't Read File", "This isn't a file from Export Data."), viewModel.notice())
        viewModel.importCsv(file(csv.replace("5.99", "five")))
        assertEquals("Line 2 of this file can't be read.", viewModel.notice().message)
        viewModel.importCsv(file(""))
        assertEquals("This file is empty.", viewModel.notice().message)
        viewModel.importCsv(Uri.fromFile(File(folder.root, "missing.csv")))
        assertEquals("Couldn't Open File", viewModel.notice().title)
    }

    @Test fun aBackupFileMovesEverythingToAnotherPhone() = runTest {
        val (old, oldDb) = device()
        oldDb.dao().save(Transaction(amount = BigDecimal("5.99"), currency = "SGD", income = false, date = Instant.parse("2025-02-11T13:13:00Z"), note = "Fish"))
        val saved = Uri.fromFile(folder.newFile())
        old.prepare(Outgoing.Backup("dime-backup.json"))
        old.save(saved)
        old.state.first { !it.working }

        val (new, newDb) = device()
        new.importBackup(saved)
        val prompt = new.state.first { it.prompt != null }.prompt
        assertTrue(prompt is Prompt.Import)
        assertEquals(0, (prompt as Prompt.Import).transactionsNow)
        new.confirm()
        assertEquals(Prompt.Notice("Restore complete", "Items added back: 1."), new.notice())
        assertEquals(oldDb.dao().snapshot().transactions, newDb.dao().snapshot().transactions)
    }

    @Test fun explainsABackupThatCantBeRestored() = runTest {
        val (viewModel, _) = device()
        viewModel.importBackup(file(""))
        assertEquals(Prompt.Notice("Couldn't Read File", "This file is empty."), viewModel.notice())
        viewModel.importBackup(file("""{"version":6,"createdAt":0,"categories":[],"transactions":[],"budgets":[],"mainBudgets":[],"templates":[]}"""))
        assertEquals("This backup is from a newer version of Dime. Update Dime, then try again.", viewModel.notice().message)
        viewModel.importBackup(file(csv))
        assertEquals("This file isn't a Dime backup, or it's damaged.", viewModel.notice().message)
    }

    @Test fun restoringAnAutomaticBackupAddsOnlyWhatsMissing() = runTest {
        val (viewModel, db) = device()
        db.dao().save(Transaction(amount = BigDecimal("3"), currency = "SGD", income = false, date = Instant.parse("2025-02-11T13:13:00Z")))
        viewModel.backUpNow()
        val backup = viewModel.state.first { it.backups.isNotEmpty() && !it.working }.backups.single()
        assertEquals(1, backup.transactionCount)

        viewModel.askToRestore(backup)
        viewModel.confirm()
        assertEquals(Prompt.Notice("Nothing was missing", "Everything in this backup is already in Dime."), viewModel.notice())
    }
}
