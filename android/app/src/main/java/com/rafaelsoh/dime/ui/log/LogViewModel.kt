package com.rafaelsoh.dime.ui.log

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.DimeDao
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.db.now
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingsStore
import com.rafaelsoh.dime.domain.CategorySlice
import com.rafaelsoh.dime.domain.EntryKind
import com.rafaelsoh.dime.domain.LogDay
import com.rafaelsoh.dime.domain.slice
import java.time.LocalDate
import com.rafaelsoh.dime.domain.LogSummary
import com.rafaelsoh.dime.domain.LogTimeFrame
import com.rafaelsoh.dime.domain.PeriodSettings
import com.rafaelsoh.dime.domain.Periods
import com.rafaelsoh.dime.domain.TimeFrame
import com.rafaelsoh.dime.domain.amountText
import com.rafaelsoh.dime.domain.isTransfer
import com.rafaelsoh.dime.domain.title
import com.rafaelsoh.dime.domain.TransferRoute
import com.rafaelsoh.dime.domain.Upcoming
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.currency.ExchangeRates
import com.rafaelsoh.dime.domain.currency.MoneyTotal
import com.rafaelsoh.dime.domain.logDays
import com.rafaelsoh.dime.domain.logSummary
import com.rafaelsoh.dime.domain.signedTotal
import com.rafaelsoh.dime.domain.transferRoutes
import com.rafaelsoh.dime.domain.upcoming
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

/** The log header's total (iOS `logInsightsType`). */
enum class LogTotal(val raw: Int) {
    Net(1), Income(2), Spent(3);

    companion object {
        fun fromRaw(raw: Int) = entries.firstOrNull { it.raw == raw } ?: Net
    }
}

/** The settings the log follows. */
data class LogOptions(
    val currency: String = "USD",
    val showCents: Boolean = true,
    val showSign: Boolean = true,
    val swapTimeLabel: Boolean = false,
    val incomeTracking: Boolean = true,
    val timeFrame: LogTimeFrame = LogTimeFrame.Week,
    val total: LogTotal = LogTotal.Net,
    val showUpcoming: Boolean = true,
    val upcomingSoonOnly: Boolean = false,
    val periods: PeriodSettings = PeriodSettings(),
) {
    /** Without income tracking, the header can only show spending. */
    val shownTotal get() = if (incomeTracking) total else LogTotal.Spent
}

/** The log's filters, in iOS's menu order (iOS `FilterType`). */
enum class LogFilterType { All, Type, Day, Week, Month, Category, Account, Recurring, Upcoming }

/**
 * What the log is filtered to (iOS `LogView`'s filter state): the [type], and what each type's bar over the tab bar
 * has picked. A null day, week or month is the latest one with something logged.
 */
data class LogFilter(
    val type: LogFilterType = LogFilterType.All,
    val kind: EntryKind = EntryKind.Expense,
    /** Null until a category is picked: the kind's first category, or No Category without any. */
    val category: CategorySlice? = null,
    val accountId: String = Account.MAIN_ID,
    val day: LocalDate? = null,
    val week: LocalDate? = null,
    val month: LocalDate? = null,
)

/** A stepper's position and whether it can step back or on. */
data class LogStep(val start: LocalDate, val hasPrevious: Boolean, val hasNext: Boolean)

data class LogState(
    /** False until the database has been read, so neither the empty state nor zero totals flash up first. */
    val loaded: Boolean = false,
    /** There are no transactions at all, not even upcoming ones. */
    val isEmpty: Boolean = false,
    val summary: LogSummary? = null,
    val upcoming: List<Upcoming> = emptyList(),
    val upcomingTotal: MoneyTotal? = null,
    val days: List<LogDay> = emptyList(),
    val categories: Map<String, Category> = emptyMap(),
    val accountNames: Map<String, String> = emptyMap(),
    val transferRoutes: Map<String, TransferRoute> = emptyMap(),
    val converter: CurrencyConverter = CurrencyConverter("USD", null),
    val options: LogOptions = LogOptions(),
    val now: Instant = Instant.EPOCH,
    val zone: ZoneId = ZoneId.systemDefault(),
    val query: String = "",
    val filter: LogFilter = LogFilter(),
    /** The day, week or month the filter shows, for its stepper. */
    val step: LogStep? = null,
    /** The category the category filter shows. */
    val categorySlice: CategorySlice? = null,
    val accounts: List<Account> = emptyList(),
) {
    /** Rows name their account once there's one besides Main. */
    val showsAccountNames get() = accountNames.size > 1
}

/** Everything the log shows, worked out from the database's rows and the settings. */
fun logState(
    transactions: List<Transaction>,
    categories: List<Category>,
    accounts: List<Account>,
    options: LogOptions,
    rates: ExchangeRates?,
    now: Instant,
    zone: ZoneId,
    query: String = "",
    filter: LogFilter = LogFilter(),
): LogState {
    val converter = CurrencyConverter(options.currency, rates)
    val categoryById = categories.associateBy { it.id }
    val accountNames = accounts.associate { it.id to it.name }
    val routes = transferRoutes(transactions)
    val term = query.trim()
    val today = now.atZone(zone).toLocalDate()
    val day = { transaction: Transaction -> transaction.date.atZone(zone).toLocalDate() }
    // The latest day anything was logged on: every transaction can be upcoming, leaving none before now.
    val lastLogged = transactions.filter { it.date < now }.maxOfOrNull { it.date }?.let { it.atZone(zone).toLocalDate() } ?: today
    val firstLogged = transactions.minOfOrNull { it.date }?.let { it.atZone(zone).toLocalDate() } ?: today
    val firstCategory = { income: Boolean -> CategorySlice(categories.firstOrNull { it.income == income }?.id, income) }

    // A search spans every transaction, whatever the filter.
    val searching = term.isNotEmpty()
    val type = if (searching) LogFilterType.All else filter.type
    val weekOf = { date: LocalDate -> Periods.containing(date, TimeFrame.Week, options.periods).start }
    // The day, week or month a stepper shows; calendar months, as iOS's month stepper.
    val step = when (type) {
        LogFilterType.Day -> (filter.day ?: today).let { LogStep(it, it > firstLogged, it < today) }
        LogFilterType.Week -> (filter.week ?: weekOf(lastLogged)).let { LogStep(it, it > weekOf(firstLogged), it < weekOf(lastLogged)) }
        LogFilterType.Month -> (filter.month ?: lastLogged.withDayOfMonth(1)).let { LogStep(it, it > firstLogged.withDayOfMonth(1), it < lastLogged.withDayOfMonth(1)) }
        else -> null
    }
    val categorySlice = if (type != LogFilterType.Category) null else
        filter.category?.takeIf { it.categoryId == null || it.categoryId in categoryById } ?: firstCategory(false)
    val accountId = filter.accountId.takeIf { it in accountNames } ?: Account.MAIN_ID
    val matches: (Transaction) -> Boolean = when (type) {
        LogFilterType.All, LogFilterType.Upcoming -> { _ -> true }
        LogFilterType.Type -> when (filter.kind) {
            EntryKind.Transfer -> { tx -> tx.isTransfer }
            EntryKind.Income -> { tx -> tx.income && !tx.isTransfer }
            EntryKind.Expense -> { tx -> !tx.income && !tx.isTransfer }
        }
        LogFilterType.Day -> { tx -> day(tx) == step!!.start }
        LogFilterType.Week -> { tx -> day(tx).let { it >= step!!.start && it < step.start.plusWeeks(1) } }
        LogFilterType.Month -> { tx -> day(tx).withDayOfMonth(1) == step!!.start }
        LogFilterType.Category -> { tx -> !tx.isTransfer && tx.slice == categorySlice }
        LogFilterType.Account -> { tx -> tx.accountId == accountId }
        LogFilterType.Recurring -> { tx -> tx.fromRepeat && !tx.isTransfer }
    }
    val dateFormat = DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withZone(zone)
    val matching = transactions.filter { transaction ->
        matches(transaction) && (!searching || sequenceOf(
            transaction.note,
            transaction.categoryId?.let { categoryById[it]?.let { category -> "${category.emoji} ${category.name}" } },
            accountNames[transaction.accountId],
            transaction.transferId?.let { routes[it]?.title(accountNames) },
            transaction.amount.toPlainString(),
            transaction.amountText(options.showCents, options.showSign, neutral = transaction.isTransfer),
            day(transaction).toString(),
            dateFormat.format(transaction.date),
            transaction.currency,
        ).filterNotNull().any { it.contains(term, ignoreCase = true) })
    }
    // iOS shows upcoming transactions above everything, or alone when filtered to them.
    val upcoming = when {
        searching -> emptyList()
        type == LogFilterType.Upcoming -> upcoming(matching, now, zone, soon = false)
        type == LogFilterType.All && options.showUpcoming -> upcoming(matching, now, zone, options.upcomingSoonOnly)
        else -> emptyList()
    }
    val logged = if (type == LogFilterType.Upcoming) emptyList() else matching
    // An account's own list counts its transfers in each day's total: money did leave or reach it.
    val days = logDays(logged, now, zone, converter, countsTransfers = type == LogFilterType.Account)
    val narrowed = type != LogFilterType.All || searching
    return LogState(
        loaded = true,
        isEmpty = if (narrowed) days.isEmpty() && upcoming.isEmpty() else transactions.isEmpty(),
        query = query,
        filter = filter,
        step = step,
        categorySlice = categorySlice,
        summary = logSummary(transactions, options.timeFrame, now, zone, options.periods, converter),
        upcoming = upcoming,
        upcomingTotal = signedTotal(upcoming.map { it.transaction }, converter),
        days = days,
        categories = categoryById,
        accountNames = accountNames,
        accounts = accounts,
        transferRoutes = routes,
        converter = converter,
        options = options,
        now = now,
        zone = zone,
    )
}

class LogViewModel(
    private val dao: DimeDao,
    private val settings: SettingsStore,
    rates: ExchangeRates,
    zone: ZoneId = ZoneId.systemDefault(),
) : ViewModel() {
    private val query = MutableStateFlow("")
    private val filter = MutableStateFlow(LogFilter())
    private class Rows(val transactions: List<Transaction>, val categories: List<Category>, val accounts: List<Account>)

    val state: StateFlow<LogState> = combine(
        combine(dao.transactions(), dao.categories(), dao.accounts(), ::Rows),
        settings.logOptions(),
        minutes(),
        query,
        filter,
    ) { rows, options, now, query, filter ->
        logState(rows.transactions, rows.categories, rows.accounts, options, rates, now, zone, query, filter)
    }
        .flowOn(Dispatchers.Default)
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), LogState())

    fun search(text: String) { query.value = text }

    fun setFilter(change: (LogFilter) -> LogFilter) = filter.update(change)

    fun setTimeFrame(frame: LogTimeFrame) = viewModelScope.launch { settings.set(Keys.logInsightsTimeFrame, frame.raw) }

    fun setTotal(total: LogTotal) = viewModelScope.launch { settings.set(Keys.logInsightsType, total.raw) }

    fun delete(transaction: Transaction) = viewModelScope.launch { dao.delete(transaction) }

    fun stopRepeating(transaction: Transaction) = viewModelScope.launch { dao.stopRepeating(transaction) }

    /**
     * The time, each minute: future transactions join the log when their time comes, "today" moves on at
     * midnight, and newly fetched exchange rates are picked up.
     */
    private fun minutes(): Flow<Instant> = flow {
        while (true) {
            emit(now())
            delay(60_000)
        }
    }
}

private fun SettingsStore.logOptions(): Flow<LogOptions> {
    val display = combine(flow(Keys.currency), flow(Keys.showCents), flow(Keys.showExpenseOrIncomeSign), flow(Keys.swapTimeLabel), flow(Keys.incomeTracking)) { currency, cents, sign, swap, income ->
        LogOptions(currency, cents, sign, swap, income)
    }
    val periods = combine(flow(Keys.firstWeekday), flow(Keys.firstDayOfMonth), ::PeriodSettings)
    return combine(display, flow(Keys.logInsightsTimeFrame), flow(Keys.logInsightsType), combine(flow(Keys.showUpcomingTransactions), flow(Keys.showUpcomingTransactionsWhenUpcoming), ::Pair), periods) { options, frame, total, (upcoming, soon), periods ->
        options.copy(
            timeFrame = LogTimeFrame.fromRaw(frame),
            total = LogTotal.fromRaw(total),
            showUpcoming = upcoming,
            upcomingSoonOnly = soon,
            periods = periods,
        )
    }
}
