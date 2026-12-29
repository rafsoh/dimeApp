package com.rafaelsoh.dime.ui.transaction

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.QuickAdd
import com.rafaelsoh.dime.domain.AmountEntry
import com.rafaelsoh.dime.domain.Currencies
import com.rafaelsoh.dime.domain.Money
import com.rafaelsoh.dime.domain.currency
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.currency.ExchangeRates
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.Problems
import com.rafaelsoh.dime.ui.saving
import kotlinx.coroutines.CancellationException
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
    /** The main currency, then those used lately, for the currency picker. */
    val pinnedCurrencies: List<String> = emptyList(),
    /** The amount in the currency of the account it lands in, or the main one, when that's another: "≈ $12.30". */
    val preview: String? = null,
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
                    val currency = saved?.currency ?: currencyForNewEntry(account)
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
        .combine(combine(settings.flow(Keys.currency), settings.flow(Keys.recentCurrencies), ::Pair)) { state, (main, recent) ->
            state.copy(pinnedCurrencies = (listOf(main) + Currencies.recent(recent)).distinct(), preview = preview(state, main))
        }
        .combine(saveError) { state, error -> state.copy(saveError = error) }
        .combine(done) { state, done -> state.copy(done = done) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    private suspend fun currencyForNewEntry(accountId: String): String {
        val main = settings.flow(Keys.currency).first()
        return Currencies.forNewEntry(dao.account(accountId)?.currency(main) ?: main, main, settings.flow(Keys.recentCurrencies).first())
    }

    /** Changes apply to the latest draft, so quick taps on the number pad all count. */
    fun edit(change: (TransactionDraft) -> TransactionDraft) {
        saveError.value = null
        val before = draft.value?.accountId
        draft.update { it?.let(change) }
        // Until a currency is picked, a new entry is in the currency of the account it goes into.
        val accountId = draft.value?.accountId ?: return
        if (accountId == before || original != null || template != null) return
        viewModelScope.launch {
            val currency = currencyForNewEntry(accountId)
            draft.update { if (it != null && it.accountId == accountId && !it.currencyChosen) it.withCurrency(currency, chosen = false) else it }
        }
    }

    /** Remembers the currency, unless it only came from an account with its own: the next entry in Main shouldn't start in it. */
    private suspend fun recordCurrency(draft: TransactionDraft) {
        val main = settings.flow(Keys.currency).first()
        val accountCurrency = dao.account(draft.accountId)?.currency(main) ?: main
        if (!draft.currencyChosen && accountCurrency != main && draft.currency == accountCurrency) return
        settings.set(Keys.recentCurrencies, Currencies.recording(draft.currency, settings.flow(Keys.recentCurrencies).first()))
    }

    private fun preview(state: TransactionState, main: String): String? {
        val draft = state.draft
        val landing = state.account(if (draft.transfer) draft.transferTo else draft.accountId)?.currency(main) ?: main
        val target = if (landing == draft.currency) main else landing
        if (target == draft.currency || draft.missingAmount) return null
        val converted = CurrencyConverter(target, rates).convert(draft.entry.amount, draft.currency, draft.date) ?: return t("No exchange rate yet")
        return "≈ " + Money.format(converted, target)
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
            try {
                write(draft, original)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                // The page stays open with what was typed.
                Problems.reportSave(error)
            }
        }
        return true
    }

    private suspend fun write(draft: TransactionDraft, original: Transaction?) {
        val converter = CurrencyConverter(settings.flow(Keys.currency).first(), rates)
        if (start.template) {
            val category = dao.categories().first().find { it.id == draft.categoryId }
            val row = draft.toTransaction(null, category)
            val base = template ?: QuickAdd(amount = row.amount, currency = row.currency, income = row.income)
            if (dao.saveQuickAdd(base.copy(
                amount = row.amount, currency = row.currency, income = row.income, note = row.note,
                categoryId = row.categoryId, accountId = row.accountId, repeat = row.repeat,
            ))) done.value = true else saveError.value = t("All four template slots are filled.")
            return
        }
        val transaction = if (draft.transfer) {
            val (expense, income) = draft.toTransfer(original, legs.firstOrNull { it.id != original?.id })
            if (!dao.saveTransfer(expense, income, converter, t("Interest"))) {
                saveError.value = t("This transfer couldn’t be saved. Check the accounts and exchange rates.")
                return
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
        recordCurrency(draft)
        // A backdated repeat logs the occurrences already due, as iOS does on saving.
        if (transaction.repeat != null) {
            val zone = ZoneId.systemDefault()
            dao.logDueRepeats(LocalDate.now(zone), zone, converter, t("Interest"))
        }
        done.value = true
    }

    /** Deletes the transaction being edited, both legs if it's a transfer, then the page is done. */
    fun delete() {
        val transaction = original ?: return
        viewModelScope.saving {
            dao.delete(transaction)
            done.value = true
        }
    }
}
