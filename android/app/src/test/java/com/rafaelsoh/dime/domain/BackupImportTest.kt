package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.backup.BackupJson
import com.rafaelsoh.dime.data.backup.backupOf
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.Snapshot
import com.rafaelsoh.dime.data.db.Transaction
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant
import java.time.ZoneId

/** Reading a backup file someone picked, which is how they move their data between phones. */
class BackupImportTest {
    private val at = Instant.parse("2025-02-11T13:00:00Z")
    private val data = Snapshot(
        accounts = listOf(Account(id = Account.MAIN_ID, name = "Main")),
        transactions = listOf(Transaction(amount = BigDecimal("5.99"), currency = "SGD", income = false, date = at, note = "Fish")),
    )
    private val file = BackupJson.encode(backupOf(data, "SGD", at, ZoneId.of("Asia/Singapore")))

    @Test fun readsABackup() {
        val read = readBackup(file)
        assertTrue(read is BackupRead.Backup)
        assertEquals(1, (read as BackupRead.Backup).file.transactions.size)
    }

    @Test fun anEmptyFileSaysSo() {
        assertEquals(BackupRead.Empty, readBackup(""))
        assertEquals(BackupRead.Empty, readBackup(" \n"))
    }

    @Test fun aBackupFromANewerDimeIsRefused() {
        assertEquals(BackupRead.Newer(99), readBackup(file.replace(Regex("\"version\":\\d+"), "\"version\":99")))
    }

    @Test fun anythingElseIsUnreadable() {
        assertEquals(BackupRead.Unreadable, readBackup("Date,Note,Amount\n"))
        assertEquals(BackupRead.Unreadable, readBackup("{}"))
        assertEquals(BackupRead.Unreadable, readBackup("[1, 2]"))
        assertEquals(BackupRead.Unreadable, readBackup(file.dropLast(20)))
    }

    @Test fun mainTakingTheBackupsNameIsntCountedAsAdded() {
        val rows = Snapshot(
            accounts = listOf(Account(id = Account.MAIN_ID, name = "Wallet"), Account(name = "Savings")),
            categories = listOf(Category(name = "Food", emoji = "🍔", colour = "#279AF4", income = false)),
            transactions = data.transactions,
        )
        assertEquals(3, rows.itemCount)
    }
}
