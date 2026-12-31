package com.rafaelsoh.dime.data.backup

import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Budget
import com.rafaelsoh.dime.data.db.BudgetPeriod
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.DimeDatabase
import com.rafaelsoh.dime.data.db.QuickAdd
import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import com.rafaelsoh.dime.data.db.Snapshot
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.db.newId
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID

@RunWith(AndroidJUnit4::class)
@Config(sdk = [36])
class BackupsTest {
    private val zone = ZoneId.of("Asia/Singapore")
    private val at = Instant.parse("2025-06-01T03:00:00Z")

    private val today = LocalDate.of(2025, 6, 1)

    private val savings = Account(id = newId(), name = "Savings", symbol = "banknote", sortOrder = 1, createdAt = at, currencyCode = "JPY")
    private val food = Category(id = newId(), name = "Food", emoji = "🍔", colour = "#279AF4", income = false, createdAt = at)
    private val transferId = newId()
    private val data = Snapshot(
        accounts = listOf(DimeDatabase.mainAccount().copy(name = "Wallet"), savings),
        categories = listOf(food),
        transactions = listOf(
            Transaction(amount = BigDecimal("5.99"), currency = "SGD", income = false, date = at, note = "Filet o' Fish", categoryId = food.id),
            Transaction(amount = BigDecimal("1000"), currency = "USD", income = false, date = at, repeat = Repeat(RepeatUnit.Month, 1), fromRepeat = true),
            Transaction(amount = BigDecimal("50"), currency = "SGD", income = false, date = at, transferId = transferId),
            Transaction(amount = BigDecimal("50"), currency = "SGD", income = true, date = at, transferId = transferId, accountId = savings.id),
        ),
        budgets = listOf(
            Budget(id = Budget.OVERALL_ID, amount = BigDecimal("1800.25"), period = BudgetPeriod.Month, start = at, accountScope = setOf(Account.MAIN_ID, savings.id), createdAt = at),
            Budget(categoryId = food.id, amount = BigDecimal("320.4"), period = BudgetPeriod.Week, start = at, green = true, createdAt = at),
        ),
        quickAdds = listOf(QuickAdd(amount = BigDecimal("3.5"), currency = "SGD", income = false, note = "Coffee", categoryId = food.id, accountId = savings.id)),
    )

    @Test fun roundTripsThroughAFreshDevice() = runTest {
        val db = DimeDatabase.inMemory(ApplicationProvider.getApplicationContext())
        val dao = db.dao()
        val text = BackupJson.encode(backupOf(data, "SGD", at, zone))

        dao.insert(restoreRows(BackupJson.decode(text), dao.snapshot(), "SGD", today, zone))
        val restored = dao.snapshot()

        assertEquals(data.accounts.toSet(), restored.accounts.toSet())
        assertEquals(data.categories, restored.categories)
        assertEquals(data.transactions.sortedBy { it.id }, restored.transactions.sortedBy { it.id })
        assertEquals(data.budgets.sortedBy { it.id }, restored.budgets.sortedBy { it.id })
        assertEquals(data.quickAdds, restored.quickAdds)

        // Restoring again adds nothing.
        assertTrue(restoreRows(BackupJson.decode(text), restored, "SGD", today, zone).isEmpty)
        db.close()
    }

    @Test fun writesOnlyIdsIosCanRead() {
        val file = backupOf(data, "SGD", at, zone)
        val ids = file.transactions.map { it.id } + file.categories.map { it.id } + file.accounts!!.map { it.id } +
            file.budgets.map { it.id } + file.templates.map { it.id }
        ids.forEach { UUID.fromString(it) }
        // iOS stores Main as no account, and the overall budget as a MainBudget.
        assertEquals(1, file.accounts.size)
        assertEquals(null, file.transactions.first().accountRef)
        assertEquals("Wallet", file.mainAccountName)
        assertEquals(1, file.mainBudgets.size)
        // iOS reads day and month for grouping.
        assertEquals(Instant.parse("2025-05-31T16:00:00Z"), file.transactions.first().day)
        assertEquals(Instant.parse("2025-05-31T16:00:00Z"), file.transactions.first().month)
    }

    @Test fun oldIosBackupsFillInWhatTheyLack() {
        val ios = BackupFile(
            version = 1, createdAt = at, mainCurrency = null,
            categories = listOf(CategoryRecord(ref = "x-coredata://1", name = "food", emoji = "🍕", income = false, order = 0)),
            transactions = listOf(
                TransactionRecord(amount = 2.5, date = at, income = false, onceRecurring = false, recurringType = 3, recurringCoefficient = 0, categoryRef = "x-coredata://1"),
                // The same transaction again, without an id: matched by its content.
                TransactionRecord(amount = 2.50, date = at, income = false, onceRecurring = false, recurringType = 3, recurringCoefficient = 0),
            ),
            budgets = emptyList(), mainBudgets = emptyList(), templates = emptyList(),
        )
        val existing = Snapshot(accounts = listOf(DimeDatabase.mainAccount()), categories = listOf(food))

        val rows = restoreRows(ios, existing, mainCurrency = "EUR", today = today, zone = zone)

        // "food" is the existing Food, matched by name.
        assertTrue(rows.categories.isEmpty())
        val transaction = rows.transactions.single()
        assertEquals(food.id, transaction.categoryId)
        assertEquals("EUR", transaction.currency)
        assertEquals(Account.MAIN_ID, transaction.accountId)
        // A coefficient of 0 meant every 1.
        assertEquals(Repeat(RepeatUnit.Month, 1), transaction.repeat)
    }

    @Test fun accountsWithoutACurrencyKeepTheBackupsMainCurrency() {
        val file = BackupFile(
            version = 3, createdAt = at, mainCurrency = "EUR",
            categories = emptyList(), transactions = emptyList(), budgets = emptyList(), mainBudgets = emptyList(), templates = emptyList(),
            accounts = listOf(
                AccountRecord(ref = "a", id = newId(), name = "Euro savings", order = 0),
                AccountRecord(ref = "b", id = newId(), name = "Yen", order = 1, currencyCode = "jpy"),
            ),
        )
        val existing = Snapshot(accounts = listOf(DimeDatabase.mainAccount()))

        val elsewhere = restoreRows(file, existing, mainCurrency = "SGD").accounts.associate { it.name to it.currencyCode }
        assertEquals(mapOf("Euro savings" to "EUR", "Yen" to "JPY"), elsewhere)
        // On a device whose main currency is the backup's, the account just follows the main currency.
        val same = restoreRows(file, existing, mainCurrency = "EUR").accounts.associate { it.name to it.currencyCode }
        assertEquals(mapOf("Euro savings" to null, "Yen" to "JPY"), same)
        assertEquals(4, backupOf(data, "SGD", at, zone).version)
    }

    @Test fun keepsTheNewestBackups() {
        val dir = createTempDirectory()
        val store = BackupStore(dir, keep = 2, keepMonths = 0)
        listOf(1L, 3L, 2L).forEach { day ->
            store.write(backupOf(Snapshot(), "SGD", Instant.EPOCH.plusSeconds(day * 86_400), zone))
        }
        assertEquals(listOf(3L, 2L), store.list().map { it.createdAt.epochSecond / 86_400 })
        assertTrue(store.isDue(Instant.EPOCH.plusSeconds(4 * 86_400)))
        assertEquals(false, store.isDue(Instant.EPOCH.plusSeconds(3 * 86_400 + 3600)))
        dir.deleteRecursively()
    }

    @Test fun repeatsThatAlreadyCameDueComeBackWithoutRepeating() {
        val file = backupOf(data, "SGD", at, zone)
        val restored = restoreRows(file, Snapshot(accounts = listOf(DimeDatabase.mainAccount())), "SGD", LocalDate.of(2025, 9, 1), zone)
        // Otherwise the next launch would log July, August and September again.
        assertEquals(4, restored.transactions.size)
        assertTrue(restored.transactions.all { it.repeat == null })
        assertEquals(1, stoppedRepeating(file, restored))
    }

    @Test fun keepsAnOlderBackupFromEachMonth() {
        val dir = createTempDirectory()
        val store = BackupStore(dir, keep = 2, keepMonths = 3)
        for (day in listOf("2025-01-05", "2025-01-20", "2025-02-10", "2025-03-01", "2025-03-02", "2025-03-03")) {
            store.write(backupOf(Snapshot(), "SGD", Instant.parse("${day}T00:00:00Z"), zone))
        }
        assertEquals(listOf("2025-03-03", "2025-03-02", "2025-02-10", "2025-01-20"), store.list().map { it.createdAt.toString().take(10) })
        dir.deleteRecursively()
    }

    @Test fun aBackupFromTheFutureDoesntStopNewOnes() {
        val dir = createTempDirectory()
        val store = BackupStore(dir)
        store.write(backupOf(Snapshot(), "SGD", at.plusSeconds(999_999_999), zone))
        assertTrue(store.isDue(at))
        dir.deleteRecursively()
    }

    @Test fun recoverySkipsABackupItCantRead() {
        val dir = createTempDirectory()
        val store = BackupStore(dir)
        store.write(backupOf(data, "SGD", at, zone))
        java.io.File(dir, "backup-${at.epochSecond + 86_400}-9.json").writeText("{ half a fi")
        assertEquals(4, store.newestReadable()?.transactions?.size)
        dir.deleteRecursively()
    }

    private fun createTempDirectory() = kotlin.io.path.createTempDirectory("backups").toFile()

    /** An app from before ends would drop them and go on forever, so it has to refuse the file. */
    @Test fun anEndNeedsTheNewVersion() {
        val ends = Repeat(RepeatUnit.Month, 1, until = LocalDate.parse("2026-01-31"), monthDay = 31)
        val loan = data.transactions[1].copy(repeat = ends)
        val file = backupOf(data.copy(transactions = listOf(loan)), "SGD", at, zone)
        assertEquals(6, file.version)
        val existing = Snapshot(accounts = listOf(DimeDatabase.mainAccount()))
        assertEquals(ends, restoreRows(BackupJson.decode(BackupJson.encode(file)), existing, "SGD", today, zone).transactions.single().repeat)
    }
}
