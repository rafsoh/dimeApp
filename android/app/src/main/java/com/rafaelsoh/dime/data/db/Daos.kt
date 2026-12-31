package com.rafaelsoh.dime.data.db

import com.rafaelsoh.dime.domain.canSplitRepeat
import com.rafaelsoh.dime.domain.DeleteAction
import androidx.room.Dao
import androidx.room.Delete
import androidx.room.Insert
import androidx.room.MapColumn
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.Upsert
import com.rafaelsoh.dime.domain.Recurrence
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.currency
import com.rafaelsoh.dime.domain.ledgerBalance
import com.rafaelsoh.dime.domain.ledgerConverter
import com.rafaelsoh.dime.domain.monthlyDebtInterest
import com.rafaelsoh.dime.domain.rounded
import java.math.BigDecimal
import kotlinx.coroutines.flow.Flow
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import androidx.room.Transaction as RoomTransaction

private const val FOREIGN_DATES = """
    SELECT date FROM transactions WHERE currency != :mainCurrency
        OR accountId IN (SELECT id FROM accounts WHERE currencyCode IS NOT NULL AND currencyCode != :mainCurrency)
"""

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

    /** Dates of transactions in other currencies, or in accounts kept in one, whose exchange rates are needed. */
    @Query(FOREIGN_DATES)
    abstract suspend fun foreignCurrencyDates(mainCurrency: String): List<Instant>

    @Query(FOREIGN_DATES)
    abstract fun foreignCurrencyDatesFlow(mainCurrency: String): Flow<List<Instant>>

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

    @Query("SELECT * FROM accounts WHERE id = :id")
    abstract suspend fun account(id: String): Account?

    @Query("SELECT * FROM transactions WHERE accountId = :id AND date <= :asOf")
    protected abstract suspend fun accountEntries(id: String, asOf: Instant): List<Transaction>

    @Query("SELECT id FROM accounts WHERE id = :id")
    protected abstract suspend fun existingAccountId(id: String): String?

    /** Both legs and any interest expense are committed together. */
    @RoomTransaction
    open suspend fun saveTransfer(
        expense: Transaction,
        income: Transaction,
        converter: CurrencyConverter? = null,
        interestNote: String = "Interest",
        zone: ZoneId = ZoneId.systemDefault(),
    ): Boolean {
        val id = requireNotNull(expense.transferId)
        require(id == income.transferId && !expense.income && income.income && expense.accountId != income.accountId)
        val debt = account(income.accountId) ?: return false
        if (existingAccountId(expense.accountId) == null) return false

        val previous = transfer(id).firstOrNull { it.income }
        val repriced = previous == null || previous.accountId != income.accountId || previous.date != income.date ||
            previous.currency != income.currency || previous.amount.compareTo(income.amount) != 0
        if (repriced) {
            var charge = BigDecimal.ZERO
            // What's owed and the interest on it are in the debt's own currency. Only one payment a month carries
            // interest: a second one in the same month all goes to what's owed.
            val inDebt = converter?.let { debt.ledgerConverter(it) }
            val month = YearMonth.from(income.date.atZone(zone))
            val pricesInterest = (previous == null || previous.accountId != income.accountId || hasInterest(id)) &&
                interestIn(debt.id, id).none { YearMonth.from(it.atZone(zone)) == month }
            if (pricesInterest && debt.kind == AccountKind.Debt && debt.interestRate.signum() > 0) {
                converter ?: return false
                val entries = accountEntries(debt.id, income.date).filter { it.transferId != id && it.splitId != id }
                val balance = debt.ledgerBalance(entries, inDebt!!, income.date)
                val paid = inDebt.convert(income.amount, income.currency, income.date) ?: return false
                if (!balance.report.isComplete) return false
                charge = monthlyDebtInterest(-balance.value, debt.interestRate, inDebt.mainCurrency).min(paid)
            }
            deleteInterest(id)
            if (charge.signum() > 0) {
                save(Transaction(
                    amount = charge, currency = inDebt!!.mainCurrency, income = false, date = income.date,
                    note = interestNote, accountId = debt.id, splitId = id, fromRepeat = income.fromRepeat,
                ))
            }
        }
        save(expense)
        save(income)
        return true
    }

    @Query("SELECT EXISTS (SELECT 1 FROM transactions WHERE splitId = :id)")
    protected abstract suspend fun hasInterest(id: String): Boolean

    /** When the debt was charged interest by payments other than [transferId]. */
    @Query("SELECT date FROM transactions WHERE accountId = :debtId AND splitId IS NOT NULL AND splitId != :transferId")
    protected abstract suspend fun interestIn(debtId: String, transferId: String): List<Instant>

    @Query("DELETE FROM transactions WHERE splitId = :id")
    protected abstract suspend fun deleteInterest(id: String)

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

    @Query("DELETE FROM transactions WHERE transferId = :transferId OR splitId = :transferId")
    protected abstract suspend fun deleteTransfer(transferId: String)

    /**
     * Logs every occurrence of repeating transactions that's due by [today], each at the start of its day.
     * The repeat moves to the newest occurrence, which logs the next one. Returns how many were logged.
     */
    @RoomTransaction
    open suspend fun logDueRepeats(
        today: LocalDate,
        zone: ZoneId,
        converter: CurrencyConverter? = null,
        interestNote: String = "Interest",
    ): Int {
        data class Occurrence(val sources: List<Transaction>, val day: LocalDate)
        val occurrences = repeating().groupBy { it.transferId ?: it.id }.values.flatMap { sources ->
            val source = sources.first()
            val repeat = source.repeat ?: return@flatMap emptyList()
            val day = source.date.atZone(zone).toLocalDate()
            // Its end date leaves nothing more to log.
            if (Recurrence.next(day, repeat) == null) stopRepeating(source)
            Recurrence.due(day, repeat, today).map { Occurrence(sources, it) }
        }.sortedBy { it.day }
        val latest = mutableMapOf<String, List<Transaction>>()
        val deferred = mutableSetOf<String>()
        var logged = 0
        for ((sources, day) in occurrences) {
            val key = sources.first().id
            if (key in deferred) continue
            val transferId = sources.first().transferId?.let { newId() }
            val rows = sources.map { source ->
                // The last payment doesn't repeat.
                val repeat = source.repeat?.let { Recurrence.carriedTo(day, from = source.date.atZone(zone).toLocalDate(), it) }
                source.copy(id = newId(), date = day.atStartOfDay(zone).toInstant(), transferId = transferId, repeat = repeat, fromRepeat = true)
            }
            val saved = if (transferId == null) {
                save(rows.single())
                true
            } else {
                val expense = rows.firstOrNull { !it.income }
                val income = rows.firstOrNull { it.income }
                expense != null && income != null && saveTransfer(expense, income, converter, interestNote, zone)
            }
            if (saved) {
                (latest.put(key, rows) ?: sources).forEach { save(it.copy(repeat = null, fromRepeat = true)) }
                logged += rows.size
            } else deferred += key
        }
        return logged
    }

    @Query("SELECT * FROM transactions WHERE repeat_unit IS NOT NULL")
    abstract suspend fun repeating(): List<Transaction>

    /** Stops a transaction repeating; for a transfer, both legs. */
    open suspend fun stopRepeating(transaction: Transaction) = stopRepeating(transaction.id, transaction.transferId)

    @Query("UPDATE transactions SET repeat_unit = NULL, repeat_every = NULL, repeat_until = NULL, repeat_monthDay = NULL WHERE id = :id OR transferId = :transferId")
    protected abstract suspend fun stopRepeating(id: String, transferId: String?)

    /**
     * Adds the payment after this one ahead of time and moves the repeat to it, so either can change or be deleted
     * without the other. Null when this was the last one, which then stops repeating.
     */
    @RoomTransaction
    open suspend fun splitRepeat(transaction: Transaction, zone: ZoneId): Transaction? {
        require(transaction.canSplitRepeat) { "Only an expense or income that repeats can be split" }
        val repeat = transaction.repeat!!
        val day = transaction.date.atZone(zone).toLocalDate()
        val next = Recurrence.next(day, repeat)?.let {
            transaction.copy(
                id = newId(), date = it.atStartOfDay(zone).toInstant(),
                repeat = Recurrence.carriedTo(it, from = day, repeat), fromRepeat = true,
            )
        }
        if (next != null) save(next)
        save(transaction.copy(repeat = null, fromRepeat = true))
        return next
    }

    /**
     * Saves [edit] to a payment, or with [upcoming] to the one after it, which leaves [transaction] as it is. With
     * [onlyThis] the payments after that stay as they were.
     */
    @RoomTransaction
    open suspend fun saveToRepeat(transaction: Transaction, upcoming: Boolean, onlyThis: Boolean, zone: ZoneId, edit: (Transaction) -> Transaction): Transaction {
        var target = if (upcoming) splitRepeat(transaction, zone) ?: return transaction else transaction
        if (onlyThis && target.canSplitRepeat) {
            splitRepeat(target, zone)
            target = target.copy(repeat = null, fromRepeat = true)
        }
        return edit(target).let { if (onlyThis) it.copy(repeat = null) else it }.also { saveToAccount(it) }
    }

    /** Deletes a payment of a repeat, or with [upcoming] the one after it, which hasn't been logged yet. */
    @RoomTransaction
    open suspend fun delete(transaction: Transaction, action: DeleteAction, upcoming: Boolean, zone: ZoneId) {
        when {
            action == DeleteAction.StopRepeat || (upcoming && action == DeleteAction.Delete) -> stopRepeating(transaction)
            action == DeleteAction.Delete -> delete(transaction)
            else -> {
                val target = if (upcoming) splitRepeat(transaction, zone) ?: return else transaction
                if (target.canSplitRepeat) splitRepeat(target, zone)
                delete(target)
            }
        }
    }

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

    /**
     * Writes plan edits against the current ledger so a simultaneous payment is preserved. [openingOrOwed] is in the
     * draft's currency. [convertsAmounts] moves the amounts kept for the account itself to a new currency at the latest
     * rate; its transactions keep their own currencies either way, so its balance follows.
     */
    @RoomTransaction
    open suspend fun saveSavings(
        draft: Account,
        existingId: String?,
        openingOrOwed: BigDecimal?,
        converter: CurrencyConverter,
        asOf: Instant,
        convertsAmounts: Boolean = false,
    ): Boolean {
        val stored = existingId?.let { account(it) ?: return false }
        if (stored?.isMain == true || draft.isMain) return false
        val previousCurrency = stored?.currency(converter.mainCurrency)
        val currency = draft.currency(converter.mainCurrency)
        val current = if (stored == null || !convertsAmounts || previousCurrency == null || previousCurrency == currency) stored else {
            fun converted(amount: BigDecimal) = converter.rounded(amount, previousCurrency, currency, asOf)
            stored.copy(
                startingBalance = converted(stored.startingBalance) ?: return false,
                targetAmount = converted(stored.targetAmount) ?: return false,
            )
        }
        val balance = current?.ledgerBalance(accountEntries(current.id, asOf), draft.ledgerConverter(converter), asOf)
        val convertingToDebt = draft.kind == AccountKind.Debt && current?.kind != AccountKind.Debt
        if ((convertingToDebt || (draft.kind == AccountKind.Debt && openingOrOwed != null)) &&
            balance?.report?.isComplete == false
        ) return false
        val starting = current?.startingBalance ?: BigDecimal.ZERO
        val owed = (balance?.value ?: BigDecimal.ZERO).negate()
        val adjustment = openingOrOwed?.minus(owed) ?: BigDecimal.ZERO
        val order = current?.sortOrder ?: ((allAccounts().maxOfOrNull { it.sortOrder } ?: 0) + 1)
        val updated = draft.copy(sortOrder = order, createdAt = current?.createdAt ?: draft.createdAt)
        save(when (draft.kind) {
            AccountKind.Everyday -> updated.copy(startingBalance = starting)
            AccountKind.Goal -> updated.copy(startingBalance = openingOrOwed ?: starting)
            AccountKind.Debt -> updated.copy(
                startingBalance = starting - adjustment,
                targetAmount = if (convertingToDebt) (openingOrOwed ?: owed).max(BigDecimal.ZERO)
                    else ((current?.targetAmount ?: BigDecimal.ZERO) + adjustment).max(openingOrOwed ?: BigDecimal.ZERO),
            )
        })
        return true
    }

    @Query("""
        DELETE FROM transactions WHERE (transferId IN (
            SELECT source.transferId FROM transactions AS source JOIN transactions AS destination
            ON source.transferId = destination.transferId
            WHERE source.accountId = :id AND destination.accountId = 'main'
        ) OR splitId IN (
            SELECT source.transferId FROM transactions AS source JOIN transactions AS destination
            ON source.transferId = destination.transferId
            WHERE source.accountId = :id AND destination.accountId = 'main'
        ))
    """)
    protected abstract suspend fun deleteTransfersWithMain(id: String)

    @RoomTransaction
    open suspend fun deleteSavings(account: Account) {
        if (this.account(account.id)?.kind !in listOf(AccountKind.Goal, AccountKind.Debt)) return
        deleteSavingsEntries(account.id)
        deleteAccount(account)
    }

    @Query("""
        DELETE FROM transactions WHERE transferId IN (
            SELECT transferId FROM transactions WHERE accountId = :id AND transferId IS NOT NULL
        ) OR splitId IN (
            SELECT transferId FROM transactions WHERE accountId = :id AND transferId IS NOT NULL
        )
    """)
    protected abstract suspend fun deleteSavingsEntries(id: String)

    @Delete protected abstract suspend fun deleteAccount(account: Account)

    /** Main always exists. */
    @Insert(onConflict = OnConflictStrategy.IGNORE)
    abstract suspend fun insertIfMissing(account: Account)

    // Budgets

    @Upsert abstract suspend fun save(budget: Budget)
    @Delete abstract suspend fun delete(budget: Budget)

    // Quick Adds

    @Query("SELECT id FROM categories WHERE id = :id")
    protected abstract suspend fun existingCategoryId(id: String): String?

    @Upsert abstract suspend fun save(quickAdd: QuickAdd)
    @Delete abstract suspend fun delete(quickAdd: QuickAdd)

    @Query("SELECT * FROM quick_adds WHERE id = :id")
    abstract suspend fun quickAdd(id: String): QuickAdd?

    @RoomTransaction
    open suspend fun saveQuickAdd(template: QuickAdd): Boolean {
        val templates = allQuickAdds()
        val previous = templates.firstOrNull { it.id == template.id }
        if (previous == null && templates.size >= QuickAdd.LIMIT) return false
        val slot = previous?.sortOrder ?: (0 until QuickAdd.LIMIT).firstOrNull { slot -> templates.none { it.sortOrder == slot } }
            ?: return false
        val destination = existingAccountId(template.accountId) ?: Account.MAIN_ID
        val category = template.categoryId?.let { existingCategoryId(it) }
        save(template.copy(sortOrder = slot, accountId = destination, categoryId = category))
        return true
    }

    @RoomTransaction
    open suspend fun reorderQuickAdds(order: List<QuickAdd>) {
        val remaining = allQuickAdds().sortedBy { it.sortOrder }.associateBy { it.id }
        val orderedIds = (order.map { it.id } + remaining.keys).distinct()
        orderedIds.mapNotNull(remaining::get).forEachIndexed { index, row -> save(row.copy(sortOrder = index)) }
    }

    /** Called from trusted widget PendingIntents. A deleted template is a no-op. */
    @RoomTransaction
    open suspend fun logQuickAdd(id: String): Boolean {
        val template = quickAdd(id) ?: return false
        save(Transaction(
            amount = template.amount, currency = template.currency, income = template.income, date = now(),
            note = template.note, categoryId = template.categoryId, accountId = template.accountId, repeat = template.repeat,
        ))
        return true
    }

    // The main currency

    /** How much [changeMainCurrency] would change. Nothing means it can change without asking which way. */
    @Query("""
        SELECT (SELECT COUNT(*) FROM transactions WHERE currency = :old) + (SELECT COUNT(*) FROM quick_adds WHERE currency = :old)
            + (SELECT COUNT(*) FROM accounts WHERE id != 'main' AND (currencyCode IS NULL OR currencyCode = :old))
    """)
    abstract suspend fun countInMainCurrency(old: String): Int

    /**
     * What changing the main currency from [old] to [new] does to the data (iOS `MainCurrencyChanger`). With [relabel],
     * everything was in [new] all along: amounts stay and take its code. Otherwise nothing is renamed, and accounts
     * that followed the main currency are pinned to [old], so their targets and starting balances keep their worth.
     * Doing it again after an interruption changes nothing more.
     */
    @RoomTransaction
    open suspend fun changeMainCurrency(old: String, new: String, relabel: Boolean) {
        if (relabel) {
            relabelTransactions(old, new)
            relabelQuickAdds(old, new)
            relabelAccounts(old, new)
        } else pinAccounts(old)
    }

    @Query("UPDATE transactions SET currency = :new WHERE currency = :old") protected abstract suspend fun relabelTransactions(old: String, new: String)
    @Query("UPDATE quick_adds SET currency = :new WHERE currency = :old") protected abstract suspend fun relabelQuickAdds(old: String, new: String)
    @Query("UPDATE accounts SET currencyCode = :new WHERE currencyCode = :old") protected abstract suspend fun relabelAccounts(old: String, new: String)
    @Query("UPDATE accounts SET currencyCode = :old WHERE currencyCode IS NULL AND id != 'main'") protected abstract suspend fun pinAccounts(old: String)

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
