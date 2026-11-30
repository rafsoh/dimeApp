package com.rafaelsoh.dime.data.db

import androidx.room.Dao
import androidx.room.Delete
import androidx.room.Embedded
import androidx.room.Query
import androidx.room.Relation
import androidx.room.Transaction
import androidx.room.Upsert
import kotlinx.coroutines.flow.Flow
import java.time.Instant

/** A transaction with its category and account, as the screens show it. */
data class TransactionWithDetails(
    @Embedded val transaction: TransactionEntity,
    @Relation(parentColumn = "categoryId", entityColumn = "id") val category: CategoryEntity?,
    @Relation(parentColumn = "accountId", entityColumn = "id") val account: AccountEntity?,
)

@Dao
interface TransactionDao {
    @Transaction
    @Query("SELECT * FROM `transaction` ORDER BY date DESC")
    fun observeAll(): Flow<List<TransactionWithDetails>>

    @Transaction
    @Query("SELECT * FROM `transaction` WHERE date >= :start AND date < :end ORDER BY date DESC")
    fun observeBetween(start: Instant, end: Instant): Flow<List<TransactionWithDetails>>

    @Query("SELECT * FROM `transaction` WHERE id = :id")
    suspend fun get(id: String): TransactionEntity?

    @Query("SELECT * FROM `transaction`")
    suspend fun all(): List<TransactionEntity>

    @Query("SELECT * FROM `transaction` WHERE recurringType BETWEEN 1 AND 3")
    suspend fun recurring(): List<TransactionEntity>

    @Query("SELECT * FROM `transaction` WHERE transferId = :transferId")
    suspend fun transferLegs(transferId: String): List<TransactionEntity>

    @Query("SELECT COUNT(*) FROM `transaction`")
    suspend fun count(): Int

    @Upsert suspend fun upsert(transaction: TransactionEntity)
    @Upsert suspend fun upsertAll(transactions: List<TransactionEntity>)
    @Delete suspend fun delete(transaction: TransactionEntity)

    @Query("DELETE FROM `transaction`") suspend fun deleteAll()
}

@Dao
interface CategoryDao {
    @Query("SELECT * FROM category WHERE income = :income ORDER BY `order`")
    fun observe(income: Boolean): Flow<List<CategoryEntity>>

    @Query("SELECT * FROM category ORDER BY income, `order`")
    fun observeAll(): Flow<List<CategoryEntity>>

    @Query("SELECT * FROM category")
    suspend fun all(): List<CategoryEntity>

    @Query("SELECT * FROM category WHERE id = :id")
    suspend fun get(id: String): CategoryEntity?

    @Upsert suspend fun upsert(category: CategoryEntity)
    @Upsert suspend fun upsertAll(categories: List<CategoryEntity>)
    @Delete suspend fun delete(category: CategoryEntity)

    @Query("UPDATE `transaction` SET categoryId = :to WHERE categoryId = :from")
    suspend fun moveTransactions(from: String, to: String?)

    @Query("UPDATE template_transaction SET categoryId = :to WHERE categoryId = :from")
    suspend fun moveTemplates(from: String, to: String?)
}

@Dao
interface AccountDao {
    @Query("SELECT * FROM account ORDER BY `order`")
    fun observeAll(): Flow<List<AccountEntity>>

    @Query("SELECT * FROM account")
    suspend fun all(): List<AccountEntity>

    @Upsert suspend fun upsert(account: AccountEntity)
    @Upsert suspend fun upsertAll(accounts: List<AccountEntity>)
    @Delete suspend fun delete(account: AccountEntity)
}

data class BudgetWithCategory(
    @Embedded val budget: BudgetEntity,
    @Relation(parentColumn = "categoryId", entityColumn = "id") val category: CategoryEntity?,
)

@Dao
interface BudgetDao {
    @Transaction
    @Query("SELECT * FROM budget ORDER BY dateCreated")
    fun observeAll(): Flow<List<BudgetWithCategory>>

    @Query("SELECT * FROM main_budget LIMIT 1")
    fun observeMain(): Flow<MainBudgetEntity?>

    @Query("SELECT * FROM budget") suspend fun all(): List<BudgetEntity>
    @Query("SELECT * FROM main_budget") suspend fun allMain(): List<MainBudgetEntity>

    @Upsert suspend fun upsert(budget: BudgetEntity)
    @Upsert suspend fun upsertAll(budgets: List<BudgetEntity>)
    @Upsert suspend fun upsertMain(budget: MainBudgetEntity)
    @Upsert suspend fun upsertAllMain(budgets: List<MainBudgetEntity>)
    @Delete suspend fun delete(budget: BudgetEntity)
    @Delete suspend fun deleteMain(budget: MainBudgetEntity)
}

@Dao
interface TemplateDao {
    @Query("SELECT * FROM template_transaction ORDER BY sort_order")
    fun observeAll(): Flow<List<TemplateTransactionEntity>>

    @Query("SELECT * FROM template_transaction") suspend fun all(): List<TemplateTransactionEntity>

    @Upsert suspend fun upsert(template: TemplateTransactionEntity)
    @Upsert suspend fun upsertAll(templates: List<TemplateTransactionEntity>)
    @Delete suspend fun delete(template: TemplateTransactionEntity)
}
