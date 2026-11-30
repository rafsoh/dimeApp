package com.rafaelsoh.dime.data.backup

import java.io.File
import java.time.Duration
import java.time.Instant

/** A backup on this device. The file name carries its date and size, so listing never reads the files. */
data class BackupSummary(val file: File, val createdAt: Instant, val transactionCount: Int)

/**
 * Automatic backups in app storage (`files/backups`), which Android Auto Backup also copies to Google Drive.
 * Keeps the newest [keep].
 */
class BackupStore(private val directory: File, private val keep: Int = 14) {

    fun list(): List<BackupSummary> =
        directory.listFiles().orEmpty().mapNotNull(::summary).sortedByDescending { it.createdAt }

    /** iOS backs up when the newest backup is older than 20 hours. */
    fun isDue(now: Instant) = list().firstOrNull()?.let { Duration.between(it.createdAt, now) >= Duration.ofHours(20) } ?: true

    fun write(file: BackupFile): BackupSummary {
        directory.mkdirs()
        val target = File(directory, BackupJson.fileName(file.createdAt, file.transactions.size))
        // Written beside the target and renamed, so a backup is never half written.
        val partial = File(directory, target.name + ".partial")
        partial.writeText(BackupJson.encode(file))
        check(partial.renameTo(target)) { "Couldn't save ${target.name}" }
        list().drop(keep).forEach { it.file.delete() }
        return summary(target)!!
    }

    fun read(backup: BackupSummary): BackupFile = BackupJson.decode(backup.file.readText())

    private fun summary(file: File): BackupSummary? {
        val parts = file.name.removeSuffix(".json").split('-')
        if (!file.name.endsWith(".json") || parts.size != 3 || parts[0] != "backup") return null
        val seconds = parts[1].toLongOrNull() ?: return null
        val count = parts[2].toIntOrNull() ?: return null
        return BackupSummary(file, Instant.ofEpochSecond(seconds), count)
    }
}
