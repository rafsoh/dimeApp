package com.rafaelsoh.dime.domain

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
) {
    /** Expense and income have their own categories, so switching clears it, as on iOS. */
    fun withIncome(income: Boolean) = if (income == this.income) this else copy(income = income, categoryId = null)

    fun withNote(note: String) = copy(note = note.take(NOTE_LIMIT))

    /**
     * What to save, or null when there's no amount (iOS "Missing Amount"). An edit keeps [original]'s id, account
     * and transfer. [category] is the draft's category if it still exists; a blank note takes its name, as on iOS.
     */
    fun toTransaction(original: Transaction?, category: Category?): Transaction? {
        if (entry.amount.signum() == 0) return null
        val base = original ?: Transaction(amount = entry.amount, currency = currency, income = income, date = date)
        return base.copy(
            amount = entry.amount.normalized(),
            currency = currency,
            income = income,
            date = date,
            note = note.trim().ifEmpty { category?.name.orEmpty() },
            categoryId = category?.id,
            repeat = repeat,
        )
    }

    /** Whether closing would lose anything: on iOS, the sheet can't be swiped away then. */
    fun hasChanges(original: Transaction?): Boolean = when (original) {
        null -> entry.amount.signum() != 0 || note.isNotBlank()
        else -> entry.amount.compareTo(original.amount) != 0 || note != original.note || date != original.date ||
            income != original.income || categoryId != original.categoryId || repeat != original.repeat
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
            )
        }
    }
}
