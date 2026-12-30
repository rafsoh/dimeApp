package com.rafaelsoh.dime.ui.budget

import com.rafaelsoh.dime.domain.DeleteAction
import com.rafaelsoh.dime.ui.ticks
import com.rafaelsoh.dime.ui.saving
import android.icu.text.ListFormatter
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Budget
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.DimeDao
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.db.now
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingsStore
import com.rafaelsoh.dime.domain.BudgetDraft
import com.rafaelsoh.dime.domain.BudgetFigures
import com.rafaelsoh.dime.domain.BudgetMoney
import com.rafaelsoh.dime.domain.BudgetSegment
import com.rafaelsoh.dime.domain.BudgetSnapshot
import com.rafaelsoh.dime.domain.LocalOrder
import com.rafaelsoh.dime.domain.BudgetChart
import com.rafaelsoh.dime.domain.CategoryTotal
import com.rafaelsoh.dime.domain.LogDay
import com.rafaelsoh.dime.domain.categoryTotals
import com.rafaelsoh.dime.domain.chart
import com.rafaelsoh.dime.domain.anchored
import com.rafaelsoh.dime.domain.PeriodSettings
import com.rafaelsoh.dime.domain.RolloverNotice
import com.rafaelsoh.dime.domain.budgetFigures
import com.rafaelsoh.dime.domain.budgetSegments
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.currency.ExchangeRates
import com.rafaelsoh.dime.domain.logDays
import com.rafaelsoh.dime.domain.reaches
import com.rafaelsoh.dime.domain.rolloverNotice
import com.rafaelsoh.dime.domain.scope
import com.rafaelsoh.dime.domain.withoutGoalSpending
import com.rafaelsoh.dime.domain.span
import com.rafaelsoh.dime.t
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import java.math.BigDecimal
import java.time.Instant
import java.time.ZoneId

/** The settings the Budget tab follows. */
data class BudgetOptions(
    val currency: String = "USD",
    val showCents: Boolean = true,
    val showSign: Boolean = true,
    val swapTimeLabel: Boolean = false,
    /** iOS `budgetViewStyle`: one column of budgets rather than two. */
    val rows: Boolean = false,
    /** iOS `numberEntryType` 2. */
    val decimalPoint: Boolean = true,
    val periods: PeriodSettings = PeriodSettings(),
    /** The order the category budgets were dragged into; see [LocalOrder]. */
    val order: String = "",
    /** iOS `haptics`: 0 none, 1 subtle, 2 also every number pad key. */
    val haptics: Int = 1,
)

/** A budget as the tab shows it, in the period it's at. */
data class BudgetCard(val budget: Budget, val category: Category?, val figures: BudgetFigures, val segments: List<BudgetSegment>) {
    val snapshot: BudgetSnapshot get() = figures.snapshot
    /** "🍜 Food", or "Overall budget". */
    val title get() = category?.let { "${it.emoji} ${it.name}" } ?: "Overall budget"
}

/** Which budget's detail is open, [offset] periods back. */
data class DetailRoute(val budgetId: String, val offset: Long = 0)

/** The budget being made, or edited when [budgetId] is set. */
data class Editing(val draft: BudgetDraft, val budgetId: String? = null)

/** The detail sheet (iOS `BudgetDetailSheet`). */
data class BudgetDetail(
    val card: BudgetCard,
    val offset: Long,
    /** The period's range, as the stepper shows it. */
    val title: String,
    val hasPrevious: Boolean,
    val hasNext: Boolean,
    val days: List<LogDay>,
    /** The overall budget's spending by category; empty for a category's. */
    val breakdown: List<CategoryTotal>,
    val chart: BudgetChart?,
    /** "Only Card and Cash", for a budget limited to some accounts. */
    val accounts: String?,
)

/** The new and edit page (iOS `BrandNewBudgetView`). */
data class BudgetEditor(
    val draft: BudgetDraft,
    val original: Budget?,
    /** Expense categories it can be for: those without a budget, and its own. */
    val categories: List<Category>,
    /** The accounts it can count: Main, everyday accounts and debts. Spending from goals never counts. */
    val accounts: List<Account>,
    val allAccounts: List<Account>,
    /** A new budget can be the overall one while there isn't one. */
    val canChooseOverall: Boolean,
    /** What rolled into the edited budget's current period. */
    val carry: BigDecimal,
    /** Shown before saving, when the edit changes rollover. */
    val notice: RolloverNotice?,
)

data class BudgetState(
    /** False until the database has been read, so the empty state doesn't flash up first. */
    val loaded: Boolean = false,
    val overall: BudgetCard? = null,
    val budgets: List<BudgetCard> = emptyList(),
    val detail: BudgetDetail? = null,
    val editor: BudgetEditor? = null,
    val categories: Map<String, Category> = emptyMap(),
    val accountNames: Map<String, String> = emptyMap(),
    val converter: CurrencyConverter = CurrencyConverter("USD", null),
    val options: BudgetOptions = BudgetOptions(),
    val money: BudgetMoney = BudgetMoney("USD", true),
    val now: Instant = Instant.EPOCH,
    val zone: ZoneId = ZoneId.systemDefault(),
    /** Everything that repeats, to say whether the repeat a past payment came from goes on. */
    val repeating: List<Transaction> = emptyList(),
) {
    val isEmpty get() = overall == null && budgets.isEmpty()
}

/** Everything the tab shows, from the database's rows, the settings, and what's open. */
fun budgetState(
    rows: List<Budget>,
    transactions: List<Transaction>,
    categories: List<Category>,
    accounts: List<Account>,
    options: BudgetOptions,
    rates: ExchangeRates?,
    now: Instant,
    zone: ZoneId,
    route: DetailRoute? = null,
    editing: Editing? = null,
): BudgetState {
    val budgets = rows.map { it.anchored(options.periods, zone) }
    val converter = CurrencyConverter(options.currency, rates)
    val counted = transactions.withoutGoalSpending(accounts)
    val byId = categories.associateBy { it.id }
    val accountIds = accounts.mapTo(HashSet()) { it.id }
    val budgeted = budgets.mapNotNull { budget -> budget.categoryId?.let { byId[it] } }.associateBy { it.id }

    fun card(budget: Budget, offset: Long = 0): BudgetCard? {
        val category = budget.categoryId?.let { byId[it] ?: return null }
        val figures = budgetFigures(budget, counted, budget.span(now, zone, offset), accountIds, converter)
        val snapshot = figures.snapshot
        val segments = if (category != null) listOf(BudgetSegment("fill", snapshot.share, category.colour))
        else budgetSegments(figures.transactions, budgeted, snapshot.amount.max(snapshot.spent), converter)
        return BudgetCard(budget, category, figures, segments)
    }

    val detail = route?.let { route ->
        val budget = budgets.find { it.id == route.budgetId } ?: return@let null
        val card = card(budget, route.offset) ?: return@let null
        val earliest = transactions.filter { budget.categoryId == null || it.categoryId == budget.categoryId }.minOfOrNull { it.date }?.atZone(zone)?.toLocalDate()
        BudgetDetail(
            card = card,
            offset = route.offset,
            title = card.snapshot.span.rangeTitle(),
            hasPrevious = budget.reaches(route.offset + 1, earliest, now, zone),
            hasNext = budget.reaches(route.offset - 1, earliest, now, zone),
            days = logDays(card.figures.transactions, now, zone, converter),
            breakdown = if (card.category == null) card.figures.categoryTotals(converter) else emptyList(),
            chart = card.figures.chart(converter),
            // "Only Card and Cash", listed in the user's language.
            accounts = budget.scope(accountIds)?.let { scope ->
                accounts.filter { it.id in scope }.map { it.name }.takeIf { it.isNotEmpty() }?.let { t("Only %@", ListFormatter.getInstance().format(it)) }
            },
        )
    }

    val editor = editing?.let { editing ->
        val original = editing.budgetId?.let { id -> budgets.find { it.id == id } }
        val today = now.atZone(zone).toLocalDate()
        val countable = accounts.filter { it.kind != AccountKind.Goal }
        val carry = original?.let { card(it)?.snapshot?.carryIn } ?: BigDecimal.ZERO
        BudgetEditor(
            draft = editing.draft,
            original = original,
            categories = categories.filter { !it.income && (it.id !in budgeted || it.id == original?.categoryId) },
            accounts = countable,
            allAccounts = accounts,
            canChooseOverall = original == null && budgets.none { it.isOverall },
            carry = carry,
            notice = rolloverNotice(editing.draft, original, carry, today, zone, BudgetMoney(options.currency, options.showCents), countable.map { it.id }),
        )
    }

    return BudgetState(
        loaded = true,
        overall = budgets.find { it.isOverall }?.let { card(it) },
        budgets = budgets.filter { !it.isOverall }
            .mapNotNull { card(it) }
            .sortedWith(compareBy<BudgetCard> { it.category?.sortOrder }.thenBy { it.budget.createdAt })
            .let { cards -> LocalOrder.sorted(cards, options.order) { it.budget.id } },
        detail = detail,
        editor = editor,
        categories = byId,
        accountNames = accounts.associate { it.id to it.name },
        converter = converter,
        repeating = transactions.filter { it.repeat != null },
        options = options,
        money = BudgetMoney(options.currency, options.showCents),
        now = now,
        zone = zone,
    )
}

/** What the tab's screens can do; each does nothing by default, for previews and screenshots. */
interface BudgetActions {
    fun open(budget: Budget) {}
    /** Moves the open detail to the period [offset] back. */
    fun step(offset: Long) {}
    fun closeDetail() {}
    fun newBudget() {}
    fun edit(budget: Budget) {}
    fun change(change: (BudgetDraft) -> BudgetDraft) {}
    fun closeEditor() {}
    fun save() {}
    fun delete(budget: Budget) {}
    /** Keeps the order the category budgets were dragged into. */
    fun reorder(budgets: List<Budget>) {}
    /** Adds an account from the editor, which counts it unless it counts every account anyway. */
    fun addAccount(account: Account) {}
    fun editTransaction(id: String) {}
    fun deleteTransaction(transaction: Transaction, action: DeleteAction = DeleteAction.Delete) {}
}

class BudgetViewModel(
    private val dao: DimeDao,
    private val settings: SettingsStore,
    rates: ExchangeRates,
    private val zone: ZoneId = ZoneId.systemDefault(),
) : ViewModel(), BudgetActions {
    private val route = MutableStateFlow<DetailRoute?>(null)
    private val editing = MutableStateFlow<Editing?>(null)

    private class Rows(val budgets: List<Budget>, val transactions: List<Transaction>, val categories: List<Category>, val accounts: List<Account>)

    val state: StateFlow<BudgetState> = combine(
        combine(dao.budgets(), dao.transactions(), dao.categories(), dao.accounts(), ::Rows),
        settings.budgetOptions(),
        rates.ticks(),
        route,
        editing,
    ) { rows, options, _, route, editing ->
        budgetState(rows.budgets, rows.transactions, rows.categories, rows.accounts, options, rates, now(), zone, route, editing)
    }
        .flowOn(Dispatchers.Default)
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), BudgetState())

    override fun open(budget: Budget) {
        route.value = DetailRoute(budget.id)
    }

    override fun step(offset: Long) = route.update { it?.copy(offset = offset) }

    override fun closeDetail() {
        route.value = null
    }

    override fun newBudget() {
        val options = state.value.options
        editing.value = Editing(BudgetDraft.new(options.currency, options.decimalPoint, today(), options.periods))
    }

    override fun edit(budget: Budget) {
        val options = state.value.options
        editing.value = Editing(BudgetDraft.of(budget, options.currency, options.decimalPoint, today(), zone, options.periods), budget.id)
    }

    override fun change(change: (BudgetDraft) -> BudgetDraft) = editing.update { it?.copy(draft = change(it.draft)) }

    override fun closeEditor() {
        editing.value = null
    }

    /** Saves the page's budget; the page checks first that it has an amount and a category. */
    override fun save() {
        val editor = state.value.editor ?: return
        val budget = editor.draft.toBudget(editor.original, today(), zone, editor.carry, editor.accounts.map { it.id })
        editing.value = null
        viewModelScope.saving { dao.save(budget) }
    }

    override fun delete(budget: Budget) {
        if (route.value?.budgetId == budget.id) route.value = null
        viewModelScope.saving { dao.delete(budget) }
    }

    override fun reorder(budgets: List<Budget>) {
        viewModelScope.launch { settings.set(Keys.budgetOrder, LocalOrder.saving(budgets.map { it.id }, settings.flow(Keys.budgetOrder).first())) }
    }

    override fun addAccount(account: Account) {
        viewModelScope.saving {
            dao.save(account)
            change { draft -> draft.copy(accounts = draft.accounts?.plus(account.id)) }
        }
    }

    override fun deleteTransaction(transaction: Transaction, action: DeleteAction) {
        viewModelScope.saving { dao.delete(transaction, action, upcoming = false, ZoneId.systemDefault()) }
    }

    private fun today() = now().atZone(zone).toLocalDate()
}

private fun SettingsStore.budgetOptions(): Flow<BudgetOptions> {
    val display = combine(flow(Keys.currency), flow(Keys.showCents), flow(Keys.showExpenseOrIncomeSign), flow(Keys.swapTimeLabel), flow(Keys.budgetViewStyle)) { currency, cents, sign, swap, rows ->
        BudgetOptions(currency, cents, sign, swap, rows)
    }
    val periods = combine(flow(Keys.firstWeekday), flow(Keys.firstDayOfMonth), ::PeriodSettings)
    return combine(display, flow(Keys.numberEntryType), periods, flow(Keys.haptics), flow(Keys.budgetOrder)) { options, entry, periods, haptics, order ->
        options.copy(decimalPoint = entry == 2, periods = periods, haptics = haptics, order = order)
    }
}
