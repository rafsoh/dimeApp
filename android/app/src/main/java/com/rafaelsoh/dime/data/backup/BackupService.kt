package com.rafaelsoh.dime.data.backup

import android.net.Uri
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.DimeDao
import com.rafaelsoh.dime.data.db.Snapshot
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingsStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withContext
import java.io.IOException
import java.time.Instant
import java.time.ZoneId

/** Backs up everything on this device: in Dime's own storage, and in the folder the person picked, if they did. */
class BackupService(
    private val dao: DimeDao,
    private val settings: SettingsStore,
    val store: BackupStore,
    val folder: BackupFolder?,
    private val zone: ZoneId = ZoneId.systemDefault(),
) {
    suspend fun file(now: Instant = Instant.now()): BackupFile = backupOf(dao.snapshot(), settings.flow(Keys.currency).first(), now, zone)

    /** The daily backup, if it's time. A Dime with nothing in it isn't worth one, and mustn't push out one that is. */
    suspend fun backUpIfDue(now: Instant) {
        if (!store.isDue(now)) return
        val data = dao.snapshot()
        if (data.hasContent) write(backupOf(data, settings.flow(Keys.currency).first(), now, zone))
    }

    /** Before an import, a restore, a change of currency or Erase Data, so what it changed can be looked up again. Throws when it can't. */
    suspend fun backUpFirst() {
        val data = dao.snapshot()
        if (data.hasContent) write(backupOf(data, settings.flow(Keys.currency).first(), Instant.now(), zone))
    }

    /** Backs up now. Throws [IOException] when this device's own copy couldn't be saved. */
    suspend fun write(file: BackupFile) = withContext(Dispatchers.IO) {
        store.write(file)
        val tree = settings.flow(Keys.backupFolder).first()
        if (folder == null || tree.isEmpty()) return@withContext
        // The copy outside Dime is an extra: when it fails the page says so, and the backup itself still counts.
        val failed = try {
            folder.write(Uri.parse(tree), BackupJson.fileName(file.createdAt, file.transactions.size), BackupJson.encode(file))
            false
        } catch (_: IOException) {
            true
        }
        settings.set(Keys.backupFolderFailed, failed)
    }

    private val Snapshot.hasContent get() = transactions.isNotEmpty() || accounts.any { it.kind != AccountKind.Everyday }
}
