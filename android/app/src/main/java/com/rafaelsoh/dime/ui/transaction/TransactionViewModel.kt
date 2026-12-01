package com.rafaelsoh.dime.ui.transaction

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.DimeDao
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingsStore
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
    /** How many saves were refused for having no amount; each one shows "Missing Amount" for a moment. */
    val refusedSaves: Int = 0,
    /** Saved or deleted, so the page closes. */
    val done: Boolean = false,
    val accounts: List<Account> = emptyList(),
) {
    /** The draft's category, while it exists. */
    val category get() = categories.find { it.id == draft.categoryId }
    val isTransfer get() = original?.transferId != null
    /** Income is offered while income tracking is on, or when the transaction already is income. */
    val offersIncome get() = (incomeTracking || original?.income == true) && !isTransfer
    val hasChanges get() = draft.hasChanges(original)
}

class TransactionViewModel(private val dao: DimeDao, settings: SettingsStore, editingId: String?) : ViewModel() {
    private var original: Transaction? = null
    private val draft = MutableStateFlow<TransactionDraft?>(null)
    private val refusedSaves = MutableStateFlow(0)
    private val done = MutableStateFlow(false)
    private var saveJob: Job? = null

    init {
        viewModelScope.launch {
            val decimalPoint = settings.flow(Keys.numberEntryType).first() == 2
            original = editingId?.let { dao.transaction(it) }
            draft.value = original?.let { TransactionDraft.of(it, decimalPoint) }
                ?: TransactionDraft.new(settings.flow(Keys.currency).first(), decimalPoint)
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
        TransactionState(draft, original, categories, incomeTracking, haptics, firstWeekday)
    }
        .combine(refusedSaves) { state, refused -> state.copy(refusedSaves = refused) }
        .combine(dao.accounts()) { state, accounts -> state.copy(accounts = accounts) }
        .combine(done) { state, done -> state.copy(done = done) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    /** Changes apply to the latest draft, so quick taps on the number pad all count. */
    fun edit(change: (TransactionDraft) -> TransactionDraft) = draft.update { it?.let(change) }

    /** Saves, then the page is done. False, with "Missing Amount" shown, when there's no amount. */
    fun save(): Boolean {
        if (done.value || saveJob?.isActive == true) return true
        val draft = draft.value ?: return false
        if (draft.missingAmount) {
            refusedSaves.update { it + 1 }
            return false
        }

        saveJob = viewModelScope.launch {
            val category = dao.categories().first().find { it.id == draft.categoryId }
            val transaction = draft.toTransaction(original, category)
            val transferId = transaction.transferId
            if (transferId == null) {
                dao.saveToAccount(transaction)
            } else {
                // Both legs change together.
                val (income, expense) = dao.transfer(transferId)
                    .map { it.copy(amount = transaction.amount, date = transaction.date, note = transaction.note) }
                    .partition { it.income }
                dao.saveTransfer(expense.single(), income.single())
            }
            // A backdated repeat logs the occurrences already due, as iOS does on saving.
            if (transaction.repeat != null) {
                val zone = ZoneId.systemDefault()
                dao.logDueRepeats(LocalDate.now(zone), zone)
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
