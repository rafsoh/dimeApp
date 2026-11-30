package com.rafaelsoh.dime.data.db

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.TypeConverters
import androidx.sqlite.db.SupportSQLiteDatabase
import java.time.Instant

@Database(
    entities = [Account::class, Category::class, Transaction::class, Budget::class, QuickAdd::class],
    version = 1,
    exportSchema = true,
)
@TypeConverters(Converters::class)
abstract class DimeDatabase : RoomDatabase() {
    abstract fun dao(): DimeDao

    companion object {
        private const val FILE_NAME = "dime.db"

        /** Schema changes need a Migration and a new exported schema in app/schemas; never destructive. */
        fun build(context: Context): DimeDatabase =
            Room.databaseBuilder(context, DimeDatabase::class.java, FILE_NAME).addCallback(EnsureMain).build()

        fun inMemory(context: Context): DimeDatabase =
            Room.inMemoryDatabaseBuilder(context, DimeDatabase::class.java).addCallback(EnsureMain).build()

        fun mainAccount() = Account(id = Account.MAIN_ID, name = "Main", createdAt = Instant.EPOCH)
    }

    /** Main exists from the start, and comes back if anything ever removes it. */
    private object EnsureMain : Callback() {
        override fun onOpen(db: SupportSQLiteDatabase) {
            val main = mainAccount()
            db.execSQL(
                "INSERT OR IGNORE INTO accounts (id, name, symbol, sortOrder, createdAt) VALUES (?, ?, ?, ?, ?)",
                arrayOf<Any>(main.id, main.name, main.symbol, main.sortOrder, main.createdAt.toEpochMilli()),
            )
        }
    }
}
