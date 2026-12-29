package com.rafaelsoh.dime.data.db

import android.content.Context
import android.util.Log
import androidx.sqlite.db.SupportSQLiteDatabase
import androidx.sqlite.db.SupportSQLiteOpenHelper
import androidx.sqlite.db.framework.FrameworkSQLiteOpenHelperFactory
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile

/**
 * Keeps the database file when Android would throw it away. When SQLite reports damage, Android deletes the file and
 * starts an empty one, without a word. This moves it aside instead and says so in [isRecoveryDue], so the app restores
 * its newest backup and tells the person. It also copies the file before a new version of Dime changes its schema.
 */
class DatabaseRescue(private val context: Context, private val name: String) : SupportSQLiteOpenHelper.Factory {
    /** Never backed up or moved to another phone: these are for repairing this one. */
    private val directory = File(context.noBackupFilesDir, "database")
    private val marker = File(directory, "recovery-due")

    /** The database was damaged and moved aside, and its backup hasn't been restored yet. */
    val isRecoveryDue get() = marker.exists()

    fun recovered() {
        marker.delete()
    }

    override fun create(configuration: SupportSQLiteOpenHelper.Configuration): SupportSQLiteOpenHelper =
        FrameworkSQLiteOpenHelperFactory().create(
            SupportSQLiteOpenHelper.Configuration.builder(configuration.context)
                .name(configuration.name)
                .callback(KeepDamaged(configuration.callback))
                .build(),
        )

    private inner class KeepDamaged(private val room: SupportSQLiteOpenHelper.Callback) : SupportSQLiteOpenHelper.Callback(room.version) {
        override fun onConfigure(db: SupportSQLiteDatabase) = room.onConfigure(db)
        override fun onCreate(db: SupportSQLiteDatabase) = room.onCreate(db)
        override fun onUpgrade(db: SupportSQLiteDatabase, oldVersion: Int, newVersion: Int) = room.onUpgrade(db, oldVersion, newVersion)
        override fun onDowngrade(db: SupportSQLiteDatabase, oldVersion: Int, newVersion: Int) = room.onDowngrade(db, oldVersion, newVersion)
        override fun onOpen(db: SupportSQLiteDatabase) = room.onOpen(db)

        override fun onCorruption(db: SupportSQLiteDatabase) {
            Log.e("Dime", "The database is damaged; keeping it aside")
            runCatching { db.close() }
            setAside()
        }
    }

    internal fun setAside() {
        val source = context.getDatabasePath(name)
        if (!source.exists()) return
        directory.mkdirs()
        marker.createNewFile()
        // The first damaged file is the one with everything in it; a second failure mustn't replace it.
        val kept = File(directory, "damaged.db")
        val target = if (kept.exists()) File(directory, "damaged-latest.db") else kept
        for (suffix in SUFFIXES) File(source.path + suffix).takeIf { it.exists() }?.renameTo(File(target.path + suffix))
    }

    /** Copies the database, if its schema is older than [version]. One copy is kept, from the last upgrade. */
    fun copyBeforeUpgrade(version: Int) {
        val source = context.getDatabasePath(name)
        val from = userVersion(source) ?: return
        if (from !in 1 until version) return
        val target = File(directory, "before-upgrade.db")
        try {
            directory.mkdirs()
            for (suffix in SUFFIXES) {
                val part = File(source.path + suffix)
                val copy = File(target.path + suffix)
                if (part.exists()) part.copyTo(copy, overwrite = true) else copy.delete()
            }
        } catch (error: IOException) {
            // Migrations run in a transaction, so a full disk is no reason to stop here.
            Log.w("Dime", "Couldn't copy the database before upgrading it", error)
        }
    }

    /** SQLite keeps `user_version`, Room's schema version, at byte 60 of the file. */
    private fun userVersion(file: File): Int? = try {
        RandomAccessFile(file, "r").use {
            it.seek(60)
            it.readInt()
        }
    } catch (_: IOException) {
        null
    }

    private companion object {
        /** With the files SQLite keeps beside it, which can hold the newest changes. */
        val SUFFIXES = listOf("", "-wal", "-shm")
    }
}
