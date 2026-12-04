package com.rafaelsoh.dime.data.db

import androidx.room.Dao
import androidx.room.Delete
import androidx.room.Insert
import androidx.room.MapColumn
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.Upsert
import com.rafaelsoh.dime.domain.Recurrence
import kotlinx.coroutines.flow.Flow
import java.time.LocalDate
import java.time.ZoneId
import androidx.room.Transaction as RoomTransaction

/** What happens to a deleted category's transactions and Quick Adds. */
sealed interface CategoryFate {
    /** Moved to another category, or to none. */
    data class Move(val toCategoryId: String?) : CategoryFate
    data object Delete : CategoryFate
}

/** Everything the app reads and writes. Operations that change several rows are atomic. */
@Dao
abstract class DimeDao {

    // Reading

    @Query("SELECT * FROM transactions ORDER BY date DESC")
    abstract fun transactions(): Flow<List<Transaction>>

    @Query("SELECT * FROM categories ORDER BY income, sortOrder")
    abstract fun categories(): Flow<List<Category>>

    @Query("SELECT * FROM accounts ORDER BY id != 'main', sortOrder")
    abstract fun accounts(): Flow<List<Account>>

    @Query("SELECT * FROM budgets ORDER BY categoryId IS NOT NULL, createdAt")
    abstract fun budgets(): Flow<List<Budget>>

    @Query("SELECT * FROM quick_adds ORDER BY sortOrder")
    abstract fun quickAdds(): Flow<List<QuickAdd>>

    @Query("SELECT * FROM transactions WHERE id = :id")
    abstract suspend fun transaction(id: String): Transaction?

    /** The legs of a transfer. */
    @Query("SELECT * FROM transactions WHERE transferId = :transferId")
    abstract suspend fun transfer(transferId: String): List<Transaction>

    /** Dates of transactions in other currencies, whose exchange rates are needed. */
    @Query("SELECT date FROM transactions WHERE currency != :mainCurrency")
    abstract suspend fun foreignCurrencyDates(mainCurrency: String): List<java.time.Instant>

    @Query("SELECT COUNT(*) FROM transactions")
    abstract suspend fun transactionCount(): Int

    /** How many transactions each category has, by category id; categories without any are left out. */
    @Query("SELECT categoryId, COUNT(*) AS count FROM transactions WHERE categoryId IS NOT NULL GROUP BY categoryId")
    abstract fun categoryTransactionCounts(): Flow<Map<@MapColumn("categoryId") String, @MapColumn("count") Int>>

    // Transactions

    @Upsert abstract suspend fun save(transaction: Transaction)

    @RoomTransaction
    open suspend fun saveToAccount(transaction: Transaction) {
        val accountId = existingAccountId(transaction.accountId) ?: Account.MAIN_ID
        save(transaction.copy(accountId = accountId))
    }

    @Query("SELECT id FROM accounts WHERE id = :id")
    protected abstract suspend fun existingAccountId(id: String): String?

    /** Both legs of a transfer, which must share a transfer id. */
    @RoomTransaction
    open suspend fun saveTransfer(expense: Transaction, income: Transaction) {
        require(expense.transferId != null && expense.transferId == income.transferId) { "Legs must share a transfer id" }
        require(!expense.income && income.income) { "A transfer is an expense leg and an income leg" }
        save(expense)
        save(income)
    }

    /** Saves [kept], one leg of a transfer made an expense or income, and deletes the other leg. */
    @RoomTransaction
    open suspend fun endTransfer(kept: Transaction) {
        val transferId = requireNotNull(transaction(kept.id)?.transferId) { "Not a transfer" }
        deleteTransfer(transferId)
        saveToAccount(kept.copy(transferId = null))
    }

    /** Deletes a transaction, and the other leg of a transfer: one leg alone would be money from nowhere. */
    @RoomTransaction
    open suspend fun delete(transaction: Transaction) {
        val transferId = transaction.transferId
        if (transferId != null) deleteTransfer(transferId) else deleteTransaction(transaction.id)
    }

    @Query("DELETE FROM transactions WHERE id = :id")
    protected abstract suspend fun deleteTransaction(id: String)

    @Query("DELETE FROM transactions WHERE transferId = :transferId")
    protected abstract suspend fun deleteTransfer(transferId: String)

    /**
     * Logs every occurrence of repeating transactions that's due by [today], each at the start of its day.
     * The repeat moves to the newest occurrence, which logs the next one. Returns how many were logged.
     */
    @RoomTransaction
    open suspend fun logDueRepeats(today: LocalDate, zone: ZoneId): Int {
        var logged = 0
        // A repeating transfer's two legs log together: each day's pair shares a new transfer id of its own.
        val transferIds = mutableMapOf<Pair<String, LocalDate>, String>()
        for (source in repeating()) {
            val repeat = source.repeat ?: continue
            val days = Recurrence.due(source.date.atZone(zone).toLocalDate(), repeat, today)
            if (days.isEmpty()) continue

            save(source.copy(repeat = null))
            days.forEachIndexed { index, day ->
                save(
                    source.copy(
                        id = newId(),
                        date = day.atStartOfDay(zone).toInstant(),
                        transferId = source.transferId?.let { transferIds.getOrPut(it to day, ::newId) },
                        repeat = repeat.takeIf { index == days.lastIndex },
                        fromRepeat = true,
                    ),
                )
            }
            logged += days.size
        }
        return logged
    }

    @Query("SELECT * FROM transactions WHERE repeat_unit IS NOT NULL")
    protected abstract suspend fun repeating(): List<Transaction>

    /** Stops a transaction repeating; for a transfer, both legs. */
    open suspend fun stopRepeating(transaction: Transaction) = stopRepeating(transaction.id, transaction.transferId)

    @Query("UPDATE transactions SET repeat_unit = NULL, repeat_every = NULL WHERE id = :id OR transferId = :transferId")
    protected abstract suspend fun stopRepeating(id: String, transferId: String?)

    // Categories

    @Upsert abstract suspend fun save(category: Category)

    /** Saves [categories] in the order given. */
    @RoomTransaction
    open suspend fun reorderCategories(categories: List<Category>) {
        categories.forEachIndexed { index, category -> save(category.copy(sortOrder = index.toLong())) }
    }

    /** Deletes a category, first moving or deleting its transactions and Quick Adds. Its budget goes with it. */
    @RoomTransaction
    open suspend fun delete(category: Category, fate: CategoryFate) {
        when (fate) {
            is CategoryFate.Move -> {
                moveTransactions(category.id, fate.toCategoryId)
                moveQuickAdds(category.id, fate.toCategoryId)
            }
            CategoryFate.Delete -> {
                deleteTransactionsIn(category.id)
                deleteQuickAddsIn(category.id)
            }
        }
        deleteCategory(category)
    }

    @Delete protected abstract suspend fun deleteCategory(category: Category)

    @Query("UPDATE transactions SET categoryId = :to WHERE categoryId = :from")
    protected abstract suspend fun moveTransactions(from: String, to: String?)

    @Query("UPDATE quick_adds SET categoryId = :to WHERE categoryId = :from")
    protected abstract suspend fun moveQuickAdds(from: String, to: String?)

    // Transfers are deleted whole, so a leg is never left behind without its pair.
    @Query("DELETE FROM transactions WHERE categoryId = :categoryId OR transferId IN (SELECT transferId FROM transactions WHERE categoryId = :categoryId AND transferId IS NOT NULL)")
    protected abstract suspend fun deleteTransactionsIn(categoryId: String)

    @Query("DELETE FROM quick_adds WHERE categoryId = :categoryId")
    protected abstract suspend fun deleteQuickAddsIn(categoryId: String)

    // Accounts

    @Upsert abstract suspend fun save(account: Account)

    @RoomTransaction
    open suspend fun reorderAccounts(accounts: List<Account>) {
        accounts.forEachIndexed { index, account -> save(account.copy(sortOrder = index.toLong())) }
    }

    /** Moves entries and Quick Adds to Main, removing transfers that would send money to the same account. */
    @RoomTransaction
    open suspend fun delete(account: Account) {
        require(!account.isMain) { "Main can't be deleted" }
        deleteTransfersWithMain(account.id)
        deleteAccount(account)
    }

    @Query("""
        DELETE FROM transactions WHERE transferId IN (
            SELECT source.transferId FROM transactions AS source JOIN transactions AS destination
            ON source.transferId = destination.transferId
            WHERE source.accountId = :id AND destination.accountId = 'main'
        )
    """)
    protected abstract suspend fun deleteTransfersWithMain(id: String)

    @Delete protected abstract suspend fun deleteAccount(account: Account)

    /** Main always exists. */
    @Insert(onConflict = OnConflictStrategy.IGNORE)
    abstract suspend fun insertIfMissing(account: Account)

    // Budgets

    @Upsert abstract suspend fun save(budget: Budget)
    @Delete abstract suspend fun delete(budget: Budget)

    // Quick Adds

    @Upsert abstract suspend fun save(quickAdd: QuickAdd)
    @Delete abstract suspend fun delete(quickAdd: QuickAdd)

    // Everything

    @RoomTransaction
    open suspend fun snapshot() = Snapshot(allAccounts(), allCategories(), allTransactions(), allBudgets(), allQuickAdds())

    /** Adds rows in an order the foreign keys accept. */
    @RoomTransaction
    open suspend fun insert(rows: Snapshot) {
        rows.accounts.forEach { save(it) }
        rows.categories.forEach { save(it) }
        rows.transactions.forEach { save(it) }
        rows.budgets.forEach { save(it) }
        rows.quickAdds.forEach { save(it) }
    }

    @Query("SELECT * FROM accounts") protected abstract suspend fun allAccounts(): List<Account>
    @Query("SELECT * FROM categories") protected abstract suspend fun allCategories(): List<Category>
    @Query("SELECT * FROM transactions") protected abstract suspend fun allTransactions(): List<Transaction>
    @Query("SELECT * FROM budgets") protected abstract suspend fun allBudgets(): List<Budget>
    @Query("SELECT * FROM quick_adds") protected abstract suspend fun allQuickAdds(): List<QuickAdd>

    /** Erase All Data: everything goes, and Main is back to its defaults. */
    @RoomTransaction
    open suspend fun eraseAll() {
        eraseTransactions()
        eraseQuickAdds()
        eraseBudgets()
        eraseCategories()
        eraseAccounts()
        insertIfMissing(DimeDatabase.mainAccount())
    }

    @Query("DELETE FROM transactions") protected abstract suspend fun eraseTransactions()
    @Query("DELETE FROM quick_adds") protected abstract suspend fun eraseQuickAdds()
    @Query("DELETE FROM budgets") protected abstract suspend fun eraseBudgets()
    @Query("DELETE FROM categories") protected abstract suspend fun eraseCategories()
    @Query("DELETE FROM accounts") protected abstract suspend fun eraseAccounts()
}
