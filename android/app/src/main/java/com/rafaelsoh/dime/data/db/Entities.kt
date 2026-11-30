package com.rafaelsoh.dime.data.db

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.ForeignKey
import androidx.room.Index
import androidx.room.PrimaryKey
import java.time.Instant
import java.util.UUID

/*
 * Room mirror of the iOS Core Data model, MainModel 7 (app/dime/Data/MainModel.xcdatamodeld).
 * Same entities and attributes, so backups move between platforms unchanged. Differences:
 *  - every row has a UUID primary key (Core Data's ids were optional in old data; Android starts fresh);
 *  - relationships are foreign-key columns, with the Core Data deletion rules;
 *  - dates are Instants (epoch millis in SQLite).
 * Amounts stay Double, as on iOS, so totals sum the same way on both platforms.
 */

fun newId(): String = UUID.randomUUID().toString().uppercase()

@Entity(tableName = "account")
data class AccountEntity(
    @PrimaryKey val id: String = newId(),
    val name: String,
    /** Display order in the accounts list. */
    val order: Long = 0,
    /** An SF Symbol name on iOS; mapped to a drawable on Android (see AccountSymbols). */
    val symbol: String? = null,
    val dateCreated: Instant = Instant.now(),
)

@Entity(tableName = "category")
data class CategoryEntity(
    @PrimaryKey val id: String = newId(),
    val name: String,
    val emoji: String,
    /** "#RRGGBB". */
    val colour: String,
    val income: Boolean,
    val order: Long = 0,
    val dateCreated: Instant = Instant.now(),
)

@Entity(
    tableName = "transaction",
    foreignKeys = [
        // Core Data: Category.transactions is Cascade. The app moves transactions first when asked to.
        ForeignKey(CategoryEntity::class, ["id"], ["categoryId"], onDelete = ForeignKey.CASCADE),
        ForeignKey(AccountEntity::class, ["id"], ["accountId"], onDelete = ForeignKey.SET_NULL),
    ],
    indices = [Index("categoryId"), Index("accountId"), Index("day"), Index("transferId"), Index("recurringType")],
)
data class TransactionEntity(
    @PrimaryKey val id: String = newId(),
    val note: String = "",
    /** Always positive; `income` says which way it goes. In `currencyCode`. */
    val amount: Double,
    val income: Boolean,
    /** When it happened. */
    val date: Instant,
    /** Start of `date`'s day, in the calendar it was entered in. */
    val day: Instant,
    /** Start of `date`'s month. */
    val month: Instant,
    /** ISO 4217, upper case. Null means the main currency (legacy iOS rows only; new rows always name one). */
    val currencyCode: String? = null,
    /** 0 none, 1 daily, 2 weekly, 3 monthly; repeats every `recurringCoefficient` of those. */
    val recurringType: Int = 0,
    val recurringCoefficient: Int = 0,
    /** Logged by a recurring transaction rather than entered. */
    val onceRecurring: Boolean = false,
    /** Shared by the two legs of a transfer between accounts. */
    val transferId: String? = null,
    val categoryId: String? = null,
    /** Null for Main. */
    val accountId: String? = null,
)

@Entity(
    tableName = "budget",
    foreignKeys = [ForeignKey(CategoryEntity::class, ["id"], ["categoryId"], onDelete = ForeignKey.CASCADE)],
    indices = [Index("categoryId", unique = true)],
)
data class BudgetEntity(
    @PrimaryKey val id: String = newId(),
    val amount: Double,
    val dateCreated: Instant = Instant.now(),
    /** Colour of the budget's tile: green-to-red as it fills, or the category's colour. */
    val green: Boolean = false,
    val startDate: Instant,
    /** 1 daily, 2 weekly, 3 monthly, 4 yearly. */
    val type: Int,
    val rolloverEnabled: Boolean = false,
    val rolloverAnchor: Instant? = null,
    val rolloverBalance: Double = 0.0,
    /** Account refs (and "main"); null counts every account. */
    val accountScope: String? = null,
    val categoryId: String? = null,
)

/** The overall budget; at most one. */
@Entity(tableName = "main_budget")
data class MainBudgetEntity(
    @PrimaryKey val id: String = newId(),
    val amount: Double,
    val dateCreated: Instant = Instant.now(),
    val green: Boolean = false,
    val startDate: Instant,
    val type: Int,
    val rolloverEnabled: Boolean = false,
    val rolloverAnchor: Instant? = null,
    val rolloverBalance: Double = 0.0,
    val accountScope: String? = null,
)

/** A Quick Add template. */
@Entity(
    tableName = "template_transaction",
    foreignKeys = [
        ForeignKey(CategoryEntity::class, ["id"], ["categoryId"], onDelete = ForeignKey.CASCADE),
        ForeignKey(AccountEntity::class, ["id"], ["accountId"], onDelete = ForeignKey.SET_NULL),
    ],
    indices = [Index("categoryId"), Index("accountId")],
)
data class TemplateTransactionEntity(
    @PrimaryKey val id: String = newId(),
    val amount: Double,
    val income: Boolean,
    val note: String = "",
    @ColumnInfo(name = "sort_order") val order: Int = 0,
    val recurringType: Int = 0,
    val recurringCoefficient: Int = 0,
    val currencyCode: String? = null,
    val categoryId: String? = null,
    val accountId: String? = null,
) {
    companion object {
        /** The most Quick Add templates there can be, as many as the widgets show. */
        const val QUICK_ADD_LIMIT = 4
    }
}
