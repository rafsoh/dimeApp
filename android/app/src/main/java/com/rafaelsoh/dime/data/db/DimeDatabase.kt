package com.rafaelsoh.dime.data.db

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.TypeConverters
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase
import java.time.Instant

@Database(
    entities = [Account::class, Category::class, Transaction::class, Budget::class, QuickAdd::class],
    version = DimeDatabase.VERSION,
    exportSchema = true,
)
@TypeConverters(Converters::class)
abstract class DimeDatabase : RoomDatabase() {
    abstract fun dao(): DimeDao

    companion object {
        const val VERSION = 4
        const val FILE_NAME = "dime.db"

        /** Schema changes need a Migration and a new exported schema in app/schemas; never destructive. */
        fun build(context: Context, rescue: DatabaseRescue? = null, name: String = FILE_NAME): DimeDatabase {
            val rescue = rescue ?: DatabaseRescue(context, name)
            rescue.copyBeforeUpgrade(VERSION)
            return Room.databaseBuilder(context, DimeDatabase::class.java, name)
                .openHelperFactory(rescue)
                .addMigrations(AddSavings, AddAccountCurrency, AddRepeatEnds)
                .addCallback(EnsureMain)
                .build()
        }

        fun inMemory(context: Context): DimeDatabase =
            Room.inMemoryDatabaseBuilder(context, DimeDatabase::class.java).addCallback(EnsureMain).build()

        fun mainAccount() = Account(id = Account.MAIN_ID, name = "Main", createdAt = Instant.EPOCH)
    }

    private object AddSavings : Migration(1, 2) {
        override fun migrate(db: SupportSQLiteDatabase) {
            db.execSQL("ALTER TABLE accounts ADD COLUMN kind INTEGER NOT NULL DEFAULT 0")
            db.execSQL("ALTER TABLE accounts ADD COLUMN targetAmount TEXT NOT NULL DEFAULT '0'")
            db.execSQL("ALTER TABLE accounts ADD COLUMN targetDate INTEGER")
            db.execSQL("ALTER TABLE accounts ADD COLUMN repeatsMonthly INTEGER NOT NULL DEFAULT 0")
            db.execSQL("ALTER TABLE accounts ADD COLUMN startingBalance TEXT NOT NULL DEFAULT '0'")
            db.execSQL("ALTER TABLE accounts ADD COLUMN interestRate TEXT NOT NULL DEFAULT '0'")
            db.execSQL("ALTER TABLE accounts ADD COLUMN paymentAmount TEXT NOT NULL DEFAULT '0'")
            db.execSQL("ALTER TABLE accounts ADD COLUMN closedAt INTEGER")
            db.execSQL("ALTER TABLE transactions ADD COLUMN splitId TEXT")
            db.execSQL("CREATE INDEX index_transactions_splitId ON transactions (splitId)")
        }
    }

    /** iOS model 9: the currency an account's balance is kept in. Existing accounts stay in the main currency. */
    private object AddAccountCurrency : Migration(2, 3) {
        override fun migrate(db: SupportSQLiteDatabase) {
            db.execSQL("ALTER TABLE accounts ADD COLUMN currencyCode TEXT")
        }
    }

    /** iOS model 11: when a repeat ends, and the day of the month it's meant for. Existing ones go on without an end. */
    private object AddRepeatEnds : Migration(3, 4) {
        override fun migrate(db: SupportSQLiteDatabase) {
            for (table in listOf("transactions", "quick_adds")) {
                db.execSQL("ALTER TABLE $table ADD COLUMN repeat_until INTEGER")
                db.execSQL("ALTER TABLE $table ADD COLUMN repeat_monthDay INTEGER")
            }
        }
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
