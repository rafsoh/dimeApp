package com.rafaelsoh.dime.data.backup

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.time.Duration
import java.time.Instant
import java.time.YearMonth
import java.time.ZoneOffset

/** A backup on this device. The file name carries its date and size, so listing never reads the files. */
data class BackupSummary(val file: File, val createdAt: Instant, val transactionCount: Int)

/**
 * Automatic backups in app storage (`files/backups`). They move with a phone-to-phone transfer; Google's cloud backup
 * takes the database instead, since these copies could push it over its 25 MB limit, which stops it altogether.
 * Keeps the newest [keep], and beyond those the last backup of each of the [keepMonths] newest months, so many
 * backups in a row, or data that went missing unnoticed, never push out every older one.
 */
class BackupStore(private val directory: File, private val keep: Int = 14, private val keepMonths: Int = 6) {

    fun list(): List<BackupSummary> =
        directory.listFiles().orEmpty().mapNotNull(::summary).sortedByDescending { it.createdAt }

    /** iOS backs up when the newest backup is older than 20 hours. */
    fun isDue(now: Instant) = list().firstOrNull()?.let {
        // A backup from the future means the clock was wrong; waiting for it could mean no backups for years.
        it.createdAt > now || Duration.between(it.createdAt, now) >= Duration.ofHours(20)
    } ?: true

    @Synchronized
    fun write(file: BackupFile): BackupSummary {
        directory.mkdirs()
        val target = File(directory, BackupJson.fileName(file.createdAt, file.transactions.size))
        // Written beside the target and renamed, so a backup is never half written.
        val partial = File(directory, target.name + ".partial")
        try {
            FileOutputStream(partial).use {
                it.write(BackupJson.encode(file).toByteArray())
                // On the disk before the rename, so losing power can't leave an empty file under the final name.
                it.fd.sync()
            }
            if (!partial.renameTo(target)) throw IOException("Couldn't save ${target.name}")
        } finally {
            partial.delete()
        }
        prune(target)
        return summary(target)!!
    }

    private fun prune(written: File) {
        val all = list()
        val monthly = all.distinctBy { YearMonth.from(it.createdAt.atZone(ZoneOffset.UTC)) }.take(keepMonths)
        (all.drop(keep) - monthly.toSet()).filter { it.file != written }.forEach { it.file.delete() }
    }

    /** The newest backup that can be read, for when the database couldn't be. */
    fun newestReadable(): BackupFile? = list().firstNotNullOfOrNull { backup ->
        try {
            read(backup)
        } catch (_: IOException) {
            null
        } catch (_: IllegalArgumentException) {
            null
        } catch (_: NewerVersionException) {
            null
        }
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
