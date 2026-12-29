package com.rafaelsoh.dime.data.db

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.io.File
import java.io.RandomAccessFile
import java.math.BigDecimal
import java.time.Instant

@RunWith(AndroidJUnit4::class)
// A plain application: the real one opens the same file in the background.
@Config(sdk = [36], application = android.app.Application::class)
class DatabaseRescueTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val file get() = context.getDatabasePath(DimeDatabase.FILE_NAME)
    private val kept get() = File(context.noBackupFilesDir, "database")

    @Test fun aDamagedDatabaseIsKeptAsideAndSaidSo() = runBlocking {
        file.parentFile!!.mkdirs()
        val damaged = ByteArray(8192) { 7 }
        file.writeBytes(damaged)

        val rescue = DatabaseRescue(context, DimeDatabase.FILE_NAME)
        val db = DimeDatabase.build(context, rescue)
        // The first read may fail; the next one must work, on a fresh database.
        runCatching { db.dao().transactionCount() }
        assertEquals(0, db.dao().transactionCount())
        assertTrue(rescue.isRecoveryDue)
        assertTrue(damaged.contentEquals(File(kept, "damaged.db").readBytes()))
        rescue.recovered()
        assertFalse(DatabaseRescue(context, DimeDatabase.FILE_NAME).isRecoveryDue)
        db.close()
    }

    @Test fun aHealthyDatabaseIsLeftAlone() = runBlocking {
        val rescue = DatabaseRescue(context, DimeDatabase.FILE_NAME)
        DimeDatabase.build(context, rescue).run {
            dao().save(Transaction(amount = BigDecimal.ONE, currency = "SGD", income = false, date = Instant.EPOCH))
            close()
        }
        DimeDatabase.build(context, rescue).run {
            assertEquals(1, dao().transactionCount())
            close()
        }
        assertFalse(rescue.isRecoveryDue)
        assertFalse(File(kept, "before-upgrade.db").exists())
    }

    @Test fun anOlderSchemaIsCopiedFirst() {
        file.parentFile!!.mkdirs()
        RandomAccessFile(file, "rw").use { it.setLength(4096); it.seek(60); it.writeInt(2) }
        DatabaseRescue(context, DimeDatabase.FILE_NAME).copyBeforeUpgrade(3)
        assertTrue(File(kept, "before-upgrade.db").exists())
    }
}
