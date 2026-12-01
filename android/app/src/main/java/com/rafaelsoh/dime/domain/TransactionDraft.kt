package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.db.normalized
import com.rafaelsoh.dime.data.db.now
import java.time.Instant

/** A transaction being entered or edited on the add page (iOS `TransactionView`'s state). */
data class TransactionDraft(
    val entry: AmountEntry,
    /** ISO 4217; the amount is typed in its digits. */
    val currency: String,
    val date: Instant,
    val income: Boolean = false,
    val note: String = "",
    val categoryId: String? = null,
    val repeat: Repeat? = null,
    val accountId: String = Account.MAIN_ID,
) {
    /** Expense and income have their own categories, so switching clears it, as on iOS. */
    fun withIncome(income: Boolean) = if (income == this.income) this else copy(income = income, categoryId = null)

    fun withNote(note: String) = copy(note = note.take(NOTE_LIMIT))

    /** It can't be saved without an amount (iOS "Missing Amount"). */
    val missingAmount get() = entry.amount.signum() == 0

    /**
     * What to save. An edit keeps [original]'s id and transfer. [category] is the draft's category if it
     * still exists; a blank note takes its name, as on iOS.
     */
    fun toTransaction(original: Transaction?, category: Category?): Transaction {
        require(!missingAmount) { "A transaction needs an amount" }
        val base = original ?: Transaction(amount = entry.amount, currency = currency, income = income, date = date)
        return base.copy(
            amount = entry.amount.normalized(),
            currency = currency,
            income = income,
            date = date,
            note = note.trim().ifEmpty { category?.name.orEmpty() },
            categoryId = category?.id,
            repeat = repeat,
            accountId = accountId,
        )
    }

    /** Whether closing would lose anything: on iOS, the sheet can't be swiped away then. */
    fun hasChanges(original: Transaction?): Boolean = when (original) {
        null -> !missingAmount || note.isNotBlank() || accountId != Account.MAIN_ID
        else -> entry.amount.compareTo(original.amount) != 0 || note != original.note || date != original.date ||
            income != original.income || categoryId != original.categoryId || repeat != original.repeat || accountId != original.accountId
    }

    companion object {
        /** The note's length limit on iOS. */
        const val NOTE_LIMIT = 50

        fun new(currency: String, decimalPoint: Boolean, date: Instant = now()) =
            TransactionDraft(AmountEntry(Money.fractionDigits(currency), decimalPoint), currency, date)

        fun of(transaction: Transaction, decimalPoint: Boolean) = with(transaction) {
            TransactionDraft(
                entry = AmountEntry.of(amount, Money.fractionDigits(currency), decimalPoint),
                currency = currency,
                date = date,
                income = income,
                note = note,
                categoryId = categoryId,
                repeat = repeat,
                accountId = accountId,
            )
        }
    }
}
