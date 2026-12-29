package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.db.newId
import com.rafaelsoh.dime.data.db.normalized
import com.rafaelsoh.dime.data.db.now
import java.time.Instant

/** What an entry is (iOS `EntryKind`). */
enum class EntryKind { Expense, Income, Transfer }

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
    /** For a transfer, where it comes from. */
    val accountId: String = Account.MAIN_ID,
    /** A transfer: money moving from [accountId] to [transferTo], neither spending nor income. */
    val transfer: Boolean = false,
    val transferTo: String? = null,
    /** The currency was picked here, so it no longer follows the account. */
    val currencyChosen: Boolean = false,
) {
    val kind get() = when {
        transfer -> EntryKind.Transfer
        income -> EntryKind.Income
        else -> EntryKind.Expense
    }

    /**
     * iOS `kindSelection`. Becoming a transfer points it at the first of [accountIds] that isn't where it comes from.
     */
    fun withKind(kind: EntryKind, accountIds: List<String>): TransactionDraft = when (kind) {
        EntryKind.Transfer -> if (transfer) this else copy(
            transfer = true,
            income = false,
            transferTo = transferTo?.takeIf { it != accountId } ?: accountIds.firstOrNull { it != accountId },
        )
        else -> copy(transfer = false).withIncome(kind == EntryKind.Income)
    }

    /** Picking where it goes as where it comes from swaps the two, rather than being refused (iOS). */
    fun withFrom(id: String) = if (id == transferTo) copy(accountId = id, transferTo = accountId) else copy(accountId = id)

    fun withTo(id: String, accountIds: List<String>) =
        if (id == accountId) copy(accountId = transferTo ?: accountIds.firstOrNull { it != id } ?: Account.MAIN_ID, transferTo = id)
        else copy(transferTo = id)

    /** Turns a transfer around, so money can go either way with only two accounts. */
    fun swapped() = transferTo?.let { copy(accountId = it, transferTo = accountId) } ?: this

    /** A transfer needs two different accounts (iOS "Pick Two Accounts"). */
    val missingAccounts get() = transfer && (transferTo == null || transferTo == accountId)

    /** Expense and income have their own categories, so switching clears it, as on iOS. */
    fun withIncome(income: Boolean) = if (income == this.income) this else copy(income = income, categoryId = null)

    fun withCurrency(code: String, chosen: Boolean) =
        copy(currency = code, entry = entry.inDigits(Money.fractionDigits(code)), currencyChosen = currencyChosen || chosen)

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
            // A transfer edited into an expense or income keeps this leg alone.
            transferId = null,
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

    /**
     * A transfer's two legs: the expense leaving [accountId] and the income reaching [transferTo]. An edit keeps
     * [original]'s legs ([partner] is its other leg); an expense or income made a transfer becomes its expense leg.
     */
    fun toTransfer(original: Transaction?, partner: Transaction?): Pair<Transaction, Transaction> {
        require(!missingAmount && !missingAccounts) { "A transfer needs an amount and two accounts" }
        val wasTransfer = original?.transferId != null
        val transferId = original?.transferId ?: newId()
        fun leg(income: Boolean) = Transaction(
            id = when {
                original == null -> newId()
                !wasTransfer -> if (income) newId() else original.id
                original.income == income -> original.id
                else -> partner?.id ?: newId()
            },
            amount = entry.amount.normalized(),
            currency = currency,
            income = income,
            date = date,
            note = note.trim(),
            accountId = if (income) transferTo!! else accountId,
            transferId = transferId,
            repeat = repeat,
            fromRepeat = original?.fromRepeat == true || repeat != null,
        )
        return leg(income = false) to leg(income = true)
    }

    /** Whether closing would lose anything: on iOS, the sheet can't be swiped away then. */
    fun hasChanges(original: Transaction?, originalTransferTo: String? = null): Boolean = when (original) {
        null -> !missingAmount || note.isNotBlank()
        else -> entry.amount.compareTo(original.amount) != 0 || note != original.note || date != original.date || currency != original.currency ||
            transfer != (original.transferId != null) || accountId != original.accountId || transferTo != originalTransferTo ||
            repeat != original.repeat || (!transfer && (income != original.income || categoryId != original.categoryId))
    }

    companion object {
        /** The note's length limit on iOS. */
        const val NOTE_LIMIT = 50

        fun new(currency: String, decimalPoint: Boolean, date: Instant = now()) =
            TransactionDraft(AmountEntry(Money.fractionDigits(currency), decimalPoint), currency, date)

        /** [legs] are a transfer's two legs, when [transaction] is one of them. */
        fun of(transaction: Transaction, decimalPoint: Boolean, legs: List<Transaction> = emptyList()) = with(transaction) {
            val from = legs.firstOrNull { !it.income }
            val to = legs.firstOrNull { it.income }
            TransactionDraft(
                entry = AmountEntry.of(amount, Money.fractionDigits(currency), decimalPoint),
                currency = currency,
                date = date,
                note = note,
                categoryId = categoryId,
                repeat = repeat,
                transfer = transferId != null,
                income = income && transferId == null,
                accountId = if (transferId != null) from?.accountId ?: accountId else accountId,
                transferTo = if (transferId != null) to?.accountId else null,
            )
        }
    }
}
