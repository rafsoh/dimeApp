package com.rafaelsoh.dime.data.db

import java.time.LocalDate
import androidx.room.ColumnInfo
import androidx.room.Embedded
import androidx.room.Entity
import androidx.room.ForeignKey
import androidx.room.ForeignKey.Companion.CASCADE
import androidx.room.ForeignKey.Companion.SET_DEFAULT
import androidx.room.ForeignKey.Companion.SET_NULL
import androidx.room.Index
import androidx.room.PrimaryKey
import java.math.BigDecimal
import java.time.Instant
import java.time.temporal.ChronoUnit
import java.util.UUID

/*
 * Dime's data, a simpler model than iOS's Core Data one, which iCloud shaped:
 *  - Main is a real account (id "main"), so every transaction has an account.
 *  - Every transaction names its currency.
 *  - The overall budget is the budget without a category (id "overall"), not a separate entity.
 *  - Nothing derived is stored: a transaction's day and month come from its date when read.
 *  - Money is BigDecimal, stored as exact decimal text.
 *  - Deleting a category or account never deletes transactions: they lose the category, or go to Main.
 * Backups still read and write the iOS format; see data/backup.
 */

fun newId(): String = UUID.randomUUID().toString().uppercase()

/**
 * Without trailing zeros, so equal amounts are `equals`: BigDecimal's `equals` counts scale, and 1000 and
 * 1000.0 would differ. Never in exponent form (50, not 5E+1). Amounts are normalised where they enter: the database and backups.
 */
fun BigDecimal.normalized(): BigDecimal = stripTrailingZeros().let { if (it.scale() < 0) it.setScale(0) else it }

/** Now, at the millisecond precision the database stores, so a row reads back equal to what was saved. */
fun now(): Instant = Instant.now().truncatedTo(ChronoUnit.MILLIS)

enum class AccountKind(val raw: Int) {
    Everyday(0), Goal(1), Debt(2);

    companion object {
        fun fromRaw(raw: Int?) = entries.firstOrNull { it.raw == raw } ?: Everyday
    }
}

@Entity(tableName = "accounts")
data class Account(
    @PrimaryKey val id: String = newId(),
    val name: String,
    /** An SF Symbol name, as on iOS; empty for the default icon. */
    val symbol: String = "",
    val sortOrder: Long = 0,
    val createdAt: Instant = now(),
    @ColumnInfo(defaultValue = "0") val kind: AccountKind = AccountKind.Everyday,
    @ColumnInfo(defaultValue = "'0'") val targetAmount: BigDecimal = BigDecimal.ZERO,
    val targetDate: Instant? = null,
    @ColumnInfo(defaultValue = "0") val repeatsMonthly: Boolean = false,
    @ColumnInfo(defaultValue = "'0'") val startingBalance: BigDecimal = BigDecimal.ZERO,
    @ColumnInfo(defaultValue = "'0'") val interestRate: BigDecimal = BigDecimal.ZERO,
    @ColumnInfo(defaultValue = "'0'") val paymentAmount: BigDecimal = BigDecimal.ZERO,
    val closedAt: Instant? = null,
    /** ISO code the balance is kept in; null means the main currency. Main always stays null. */
    val currencyCode: String? = null,
) {
    val isMain get() = id == MAIN_ID

    companion object {
        /** Main's id; also what iOS calls Main in backups and budget scopes. */
        const val MAIN_ID = "main"
    }
}

@Entity(tableName = "categories")
data class Category(
    @PrimaryKey val id: String = newId(),
    val name: String,
    val emoji: String,
    /** "#RRGGBB". */
    val colour: String,
    val income: Boolean,
    val sortOrder: Long = 0,
    val createdAt: Instant = now(),
)

enum class RepeatUnit(val raw: Int) {
    Day(1), Week(2), Month(3);

    companion object {
        fun fromRaw(raw: Int) = entries.firstOrNull { it.raw == raw }
    }
}

/**
 * Repeats every [every] [unit]s, up to and including [until]. [monthDay] is the day of the month a monthly one is
 * meant for, kept once a short month has cut it: one from the 31st falls on 28 February, then on 31 March.
 */
data class Repeat(val unit: RepeatUnit, val every: Int, val until: LocalDate? = null, val monthDay: Int? = null) {
    init {
        require(every >= 1) { "A repeat must advance: every = $every" }
    }
}

@Entity(
    tableName = "transactions",
    foreignKeys = [
        ForeignKey(Category::class, ["id"], ["categoryId"], onDelete = SET_NULL),
        ForeignKey(Account::class, ["id"], ["accountId"], onDelete = SET_DEFAULT),
    ],
    indices = [Index("date"), Index("categoryId"), Index("accountId"), Index("transferId"), Index("splitId")],
)
data class Transaction(
    @PrimaryKey val id: String = newId(),
    /** Positive; [income] says which way it goes. */
    val amount: BigDecimal,
    /** ISO 4217, upper case. */
    val currency: String,
    val income: Boolean,
    val date: Instant,
    val note: String = "",
    val categoryId: String? = null,
    @ColumnInfo(defaultValue = Account.MAIN_ID) val accountId: String = Account.MAIN_ID,
    /** Shared by the two legs of a transfer: an expense in one account and income in the other. */
    val transferId: String? = null,
    /**
     * Set on the latest occurrence of a repeating transaction only. Logging the next occurrence moves it
     * there, as on iOS.
     */
    @Embedded(prefix = "repeat_") val repeat: Repeat? = null,
    /** Logged by a repeating transaction rather than entered (iOS `onceRecurring`). */
    val fromRepeat: Boolean = false,
    /** A debt interest expense shares its payment's transfer id, but is itself regular spending. */
    val splitId: String? = null,
)

enum class BudgetPeriod(val raw: Int) {
    Day(1), Week(2), Month(3), Year(4);

    companion object {
        fun fromRaw(raw: Int) = entries.firstOrNull { it.raw == raw } ?: Month
    }
}

@Entity(
    tableName = "budgets",
    foreignKeys = [ForeignKey(Category::class, ["id"], ["categoryId"], onDelete = CASCADE)],
    indices = [Index("categoryId", unique = true)],
)
data class Budget(
    @PrimaryKey val id: String = newId(),
    /** Null for the overall budget, whose id is [OVERALL_ID]. */
    val categoryId: String? = null,
    val amount: BigDecimal,
    val period: BudgetPeriod,
    /** The start of the first period; later periods follow on from it. */
    val start: Instant,
    /** Colours the budget green-to-red as it fills, rather than in its category's colour. */
    val green: Boolean = false,
    val rolloverEnabled: Boolean = false,
    val rolloverAnchor: Instant? = null,
    val rolloverBalance: BigDecimal = BigDecimal.ZERO,
    /** Account ids (including "main") it counts; null counts every account. */
    val accountScope: Set<String>? = null,
    val createdAt: Instant = now(),
) {
    val isOverall get() = categoryId == null

    companion object {
        /** There's at most one overall budget, so it has a fixed id. */
        const val OVERALL_ID = "overall"
    }
}

/** A Quick Add template (iOS `TemplateTransaction`). */
@Entity(
    tableName = "quick_adds",
    foreignKeys = [
        ForeignKey(Category::class, ["id"], ["categoryId"], onDelete = SET_NULL),
        ForeignKey(Account::class, ["id"], ["accountId"], onDelete = SET_DEFAULT),
    ],
    indices = [Index("categoryId"), Index("accountId")],
)
data class QuickAdd(
    @PrimaryKey val id: String = newId(),
    val amount: BigDecimal,
    val currency: String,
    val income: Boolean,
    val note: String = "",
    val categoryId: String? = null,
    @ColumnInfo(defaultValue = Account.MAIN_ID) val accountId: String = Account.MAIN_ID,
    @Embedded(prefix = "repeat_") val repeat: Repeat? = null,
    val sortOrder: Int = 0,
) {
    companion object {
        /** The most there can be, as many as the widgets show. */
        const val LIMIT = 4
    }
}

/** Every row, for backups. */
data class Snapshot(
    val accounts: List<Account> = emptyList(),
    val categories: List<Category> = emptyList(),
    val transactions: List<Transaction> = emptyList(),
    val budgets: List<Budget> = emptyList(),
    val quickAdds: List<QuickAdd> = emptyList(),
) {
    val isEmpty get() = accounts.isEmpty() && categories.isEmpty() && transactions.isEmpty() && budgets.isEmpty() && quickAdds.isEmpty()
}
