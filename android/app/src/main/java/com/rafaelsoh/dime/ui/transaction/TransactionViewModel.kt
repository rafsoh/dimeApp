package com.rafaelsoh.dime.ui.transaction

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.QuickAdd
import com.rafaelsoh.dime.domain.AmountEntry
import com.rafaelsoh.dime.domain.Money
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.currency.ExchangeRates
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.DimeDao
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingsStore
import com.rafaelsoh.dime.domain.EntryKind
import com.rafaelsoh.dime.domain.TransactionDraft
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.time.ZoneId

data class TransactionState(
    val draft: TransactionDraft,
    /** The saved transaction being edited; null for a new one. */
    val original: Transaction? = null,
    val categories: List<Category> = emptyList(),
    val incomeTracking: Boolean = true,
    /** iOS `haptics`: 0 none, 1 subtle, 2 also every number pad key. */
    val haptics: Int = 1,
    /** 1 Sunday … 7 Saturday, for the calendar. */
    val firstWeekday: Int = 1,
    /** How many saves were refused; each one shows why for a moment. */
    val refusedSaves: Int = 0,
    /** Why the last save was refused: true for a transfer without two accounts, else a missing amount. */
    val refusedForAccounts: Boolean = false,
    val saveError: String? = null,
    val templateMode: Boolean = false,
    /** Saved or deleted, so the page closes. */
    val done: Boolean = false,
    val accounts: List<Account> = emptyList(),
    /** Where the transfer being edited went. */
    val originalTransferTo: String? = null,
) {
    /** The draft's category, while it exists. */
    val category get() = categories.find { it.id == draft.categoryId }
    val isTransfer get() = draft.transfer
    /** Income is offered while income tracking is on, or when the transaction already is income. */
    val offersIncome get() = incomeTracking || (templateMode && draft.income) || (original?.income == true && original.transferId == null)
    /** A transfer needs two accounts, so Transfer shows once there's one besides Main, or when editing one (iOS). */
    val offersTransfer get() = !templateMode && (accounts.size > 1 || original?.transferId != null)
    /** The kind menu's choices, in iOS's order. */
    val kinds get() = listOfNotNull(EntryKind.Expense, EntryKind.Income.takeIf { offersIncome }, EntryKind.Transfer.takeIf { offersTransfer })
    val accountIds get() = accounts.map { it.id }
    fun account(id: String?) = accounts.find { it.id == id }
    val hasChanges get() = draft.hasChanges(original, originalTransferTo)
}

data class TransactionStart(
    val accountId: String? = null,
    val transferTo: String? = null,
    val template: Boolean = false,
    val templateId: String? = null,
)

class TransactionViewModel(
    private val dao: DimeDao,
    private val settings: SettingsStore,
    editingId: String?,
    private val rates: ExchangeRates? = null,
    private val start: TransactionStart = TransactionStart(),
) : ViewModel() {
    private var template: QuickAdd? = null
    private val saveError = MutableStateFlow<String?>(null)
    private var original: Transaction? = null
    private var legs: List<Transaction> = emptyList()
    private val draft = MutableStateFlow<TransactionDraft?>(null)
    private val refusedSaves = MutableStateFlow(0 to false)
    private val done = MutableStateFlow(false)
    private var saveJob: Job? = null

    init {
        viewModelScope.launch {
            val decimalPoint = settings.flow(Keys.numberEntryType).first() == 2
            template = start.templateId?.let { dao.quickAdd(it) }
            original = editingId?.let { dao.transaction(it) }
            legs = original?.transferId?.let { dao.transfer(it) }.orEmpty()
            draft.value = original?.let { TransactionDraft.of(it, decimalPoint, legs) }
                ?: run {
                    // New transactions go into the account the last one went into, while it exists.
                    val last = settings.flow(Keys.lastUsedAccount).first()
                    val account = start.accountId ?: dao.accounts().first().firstOrNull {
                        it.id == last && it.kind != AccountKind.Goal
                    }?.id ?: Account.MAIN_ID
                    val saved = template
                    val currency = saved?.currency ?: settings.flow(Keys.currency).first()
                    TransactionDraft.new(currency, decimalPoint).let { fresh ->
                        if (saved == null) fresh.copy(
                            accountId = account, transfer = start.transferTo != null, transferTo = start.transferTo,
                        )
                        else fresh.copy(
                            entry = AmountEntry.of(saved.amount, Money.fractionDigits(currency), decimalPoint),
                            accountId = saved.accountId, income = saved.income, note = saved.note,
                            categoryId = saved.categoryId, repeat = saved.repeat,
                        )
                    }
                }
        }
    }

    /** Null until the transaction being edited has loaded. */
    val state: StateFlow<TransactionState?> = combine(
        draft.filterNotNull(),
        dao.categories(),
        settings.flow(Keys.incomeTracking),
        settings.flow(Keys.haptics),
        settings.flow(Keys.firstWeekday),
    ) { draft, categories, incomeTracking, haptics, firstWeekday ->
        TransactionState(draft, original, categories, incomeTracking, haptics, firstWeekday, templateMode = start.template, originalTransferTo = legs.firstOrNull { it.income }?.accountId)
    }
        .combine(refusedSaves) { state, (refused, accounts) -> state.copy(refusedSaves = refused, refusedForAccounts = accounts) }
        .combine(dao.accounts()) { state, accounts -> state.copy(accounts = accounts) }
        .combine(saveError) { state, error -> state.copy(saveError = error) }
        .combine(done) { state, done -> state.copy(done = done) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    /** Changes apply to the latest draft, so quick taps on the number pad all count. */
    fun edit(change: (TransactionDraft) -> TransactionDraft) {
        saveError.value = null
        draft.update { it?.let(change) }
    }

    /**
     * Saves, then the page is done. False, with the reason shown, when there's no amount or a transfer doesn't
     * have two accounts.
     */
    fun save(): Boolean {
        if (done.value || saveJob?.isActive == true) return true
        val draft = draft.value ?: return false
        if (draft.missingAmount || draft.missingAccounts) {
            refusedSaves.update { (count, _) -> count + 1 to !draft.missingAmount }
            return false
        }

        val original = original
        saveJob = viewModelScope.launch {
            val converter = CurrencyConverter(settings.flow(Keys.currency).first(), rates)
            if (start.template) {
                val category = dao.categories().first().find { it.id == draft.categoryId }
                val row = draft.toTransaction(null, category)
                val base = template ?: QuickAdd(amount = row.amount, currency = row.currency, income = row.income)
                if (dao.saveQuickAdd(base.copy(
                    amount = row.amount, currency = row.currency, income = row.income, note = row.note,
                    categoryId = row.categoryId, accountId = row.accountId, repeat = row.repeat,
                ))) done.value = true else saveError.value = t("All four template slots are filled.")
                return@launch
            }
            val transaction = if (draft.transfer) {
                val (expense, income) = draft.toTransfer(original, legs.firstOrNull { it.id != original?.id })
                if (!dao.saveTransfer(expense, income, converter, t("Interest"))) {
                    saveError.value = t("This transfer couldn’t be saved. Check the accounts and exchange rates.")
                    return@launch
                }
                expense
            } else {
                val category = dao.categories().first().find { it.id == draft.categoryId }
                draft.toTransaction(original, category).also {
                    // A transfer made an expense or income keeps this leg and drops the other.
                    if (original?.transferId != null) dao.endTransfer(it) else dao.saveToAccount(it)
                    if (dao.account(it.accountId)?.kind != AccountKind.Goal) settings.set(Keys.lastUsedAccount, it.accountId)
                }
            }
            // A backdated repeat logs the occurrences already due, as iOS does on saving.
            if (transaction.repeat != null) {
                val zone = ZoneId.systemDefault()
                dao.logDueRepeats(LocalDate.now(zone), zone, converter, t("Interest"))
            }
            done.value = true
        }
        return true
    }

    /** Deletes the transaction being edited, both legs if it's a transfer, then the page is done. */
    fun delete() {
        val transaction = original ?: return
        viewModelScope.launch {
            dao.delete(transaction)
            done.value = true
        }
    }
}
