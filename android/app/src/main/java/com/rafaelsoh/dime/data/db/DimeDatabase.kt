package com.rafaelsoh.dime.data.db

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.TypeConverters

@Database(
    entities = [
        AccountEntity::class,
        CategoryEntity::class,
        TransactionEntity::class,
        BudgetEntity::class,
        MainBudgetEntity::class,
        TemplateTransactionEntity::class,
    ],
    version = 1,
    exportSchema = true,
)
@TypeConverters(Converters::class)
abstract class DimeDatabase : RoomDatabase() {
    abstract fun transactions(): TransactionDao
    abstract fun categories(): CategoryDao
    abstract fun accounts(): AccountDao
    abstract fun budgets(): BudgetDao
    abstract fun templates(): TemplateDao

    companion object {
        const val FILE_NAME = "dime.db"

        // Schema changes need a Migration and a new exported schema in app/schemas; never destructive.
        fun build(context: Context): DimeDatabase =
            Room.databaseBuilder(context, DimeDatabase::class.java, FILE_NAME).build()
    }
}
