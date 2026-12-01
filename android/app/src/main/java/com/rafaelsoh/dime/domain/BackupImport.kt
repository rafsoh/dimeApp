package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.backup.BackupFile
import com.rafaelsoh.dime.data.backup.BackupJson
import com.rafaelsoh.dime.data.backup.NewerVersionException
import com.rafaelsoh.dime.data.db.Snapshot

/** What a file picked to import turned out to be. */
sealed interface BackupRead {
    data class Backup(val file: BackupFile) : BackupRead
    data object Empty : BackupRead
    /** From a newer Dime, whose extra fields would be lost. */
    data class Newer(val version: Int) : BackupRead
    /** Not a Dime backup, or a damaged one. */
    data object Unreadable : BackupRead
}

/** Reads a backup file's [text]. */
fun readBackup(text: String): BackupRead = when {
    text.isBlank() -> BackupRead.Empty
    else -> try {
        BackupRead.Backup(BackupJson.decode(text))
    } catch (newer: NewerVersionException) {
        BackupRead.Newer(newer.version)
    } catch (_: IllegalArgumentException) {
        // Kotlin serialization's errors, for anything that isn't a backup.
        BackupRead.Unreadable
    }
}

/** How many things a restore added back, the one number iOS reports. Main taking the backup's name isn't one. */
val Snapshot.itemCount get() = accounts.count { !it.isMain } + categories.size + transactions.size + budgets.size + quickAdds.size
