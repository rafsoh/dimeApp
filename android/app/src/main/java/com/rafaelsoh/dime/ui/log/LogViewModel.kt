package com.rafaelsoh.dime.ui.log

import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.distinctUntilChanged
import java.math.BigDecimal
import com.rafaelsoh.dime.ui.saving
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.domain.isTransferBetweenAccounts
import com.rafaelsoh.dime.domain.isBalanceAdjustment
import com.rafaelsoh.dime.domain.searchedAmount
import com.rafaelsoh.dime.domain.searchFold
import com.rafaelsoh.dime.domain.TransactionSearch
import com.rafaelsoh.dime.domain.logBalances
import com.rafaelsoh.dime.domain.LogBalances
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
import com.rafaelsoh.dime.domain.Period
import com.rafaelsoh.dime.domain.PeriodSettings
import com.rafaelsoh.dime.domain.Periods
import com.rafaelsoh.dime.domain.TimeFrame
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

/** The log header's total (iOS `logInsightsType`). */
enum class LogTotal(val raw: Int) {
    Net(1), Income(2), Spent(3), Balances(4);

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
    /** Without income tracking, the header can only show spending or balances. */
    val shownTotal get() = if (incomeTracking || total == LogTotal.Balances) total else LogTotal.Spent
}

/** The log's filters, in iOS's menu order (iOS `FilterType`). */
enum class LogFilterType { All, Type, Date, Category, Account, Recurring, Upcoming }

/**
 * What the log is filtered to (iOS `LogView`'s filter state): the [type], and what each type's bar over the tab bar
 * has picked. A null date start uses the latest available period.
 */
data class LogFilter(
    val type: LogFilterType = LogFilterType.All,
    val kind: EntryKind = EntryKind.Expense,
    /** Null until a category is picked: the kind's first category, or No Category without any. */
    val category: CategorySlice? = null,
    val accountId: String = Account.MAIN_ID,
    val dateFrame: TimeFrame? = TimeFrame.Day,
    val dateStart: LocalDate? = null,
    val customDates: ClosedRange<LocalDate>? = null,
)

/** A stepper's position and whether it can step back or on. */
data class LogStep(val period: Period, val hasPrevious: Boolean, val hasNext: Boolean)

data class LogState(
    /** False until the database has been read, so neither the empty state nor zero totals flash up first. */
    val loaded: Boolean = false,
    /** There are no transactions at all, not even upcoming ones. */
    val isEmpty: Boolean = false,
    val summary: LogSummary? = null,
    /** Only while the header shows them. */
    val balances: LogBalances? = null,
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
    /** The date period the filter shows, for its stepper. */
    val step: LogStep? = null,
    val datePickerDays: ClosedRange<LocalDate>? = null,
    /** The category the category filter shows. */
    val categorySlice: CategorySlice? = null,
    val accounts: List<Account> = emptyList(),
) {
    /** Rows name their account once there's one besides Main. */
    val showsAccountNames get() = accountNames.size > 1

    /** The account the account filter shows. */
    val filteredAccount get() = accounts.firstOrNull { it.id == filter.accountId } ?: accounts.firstOrNull { it.isMain }

    /** Everything listed by id, for the page beside the log. */
    fun transaction(id: String): Transaction? =
        days.firstNotNullOfOrNull { day -> day.transactions.firstOrNull { it.id == id } } ?: upcoming.firstOrNull { it.transaction.id == id }?.transaction
}

/** One wording of a search, read as text, an amount and a currency (iOS `FilteredSearchView.textPredicate`). */
private class SearchWords(words: String, currency: String) {
    private val needle = searchFold(words)
    private val amount = searchedAmount(words, currency)
    private val code = words.takeIf { it.length == 3 && it.all(Char::isLetter) }
    // Not stored, but it's what an adjustment is titled.
    private val adjustments = needle in searchFold(t("Balance adjustment"))

    fun matches(transaction: Transaction, category: String?, account: String?, route: String?): Boolean =
        sequenceOf(transaction.note, category, account, route).any { it != null && needle in searchFold(it) } ||
            adjustments && transaction.isBalanceAdjustment ||
            // To the cent, however many decimals are stored.
            amount != null && (transaction.amount - amount).abs() < HALF_CENT ||
            code != null && transaction.currency.equals(code, ignoreCase = true)

    private companion object {
        val HALF_CENT = BigDecimal("0.005")
    }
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
    val firstCategory = { income: Boolean -> CategorySlice(categories.firstOrNull { it.income == income }?.id, income) }

    // A search spans every transaction, whatever the filter.
    val searching = term.isNotEmpty()
    val type = if (searching) LogFilterType.All else filter.type
    val dateFrame = filter.dateFrame
    var datePickerDays: ClosedRange<LocalDate>? = null
    val step = if (type != LogFilterType.Date) {
        null
    } else if (dateFrame == null) {
        val dates = filter.customDates ?: (today.minusDays(13)..today)
        val start = minOf(dates.start, today)
        val end = dates.endInclusive.coerceIn(start, today)
        val firstLogged = transactions.minOfOrNull { it.date }?.atZone(zone)?.toLocalDate() ?: today
        datePickerDays = minOf(start, firstLogged, today.minusYears(5))..today
        LogStep(Period(start, end.plusDays(1)), hasPrevious = false, hasNext = false)
    } else {
        val settings = options.periods
        var firstLogged = today
        var lastLogged: LocalDate? = null
        for (transaction in transactions) {
            if (transaction.date > now) continue
            val date = day(transaction)
            firstLogged = minOf(firstLogged, date)
            lastLogged = maxOf(lastLogged ?: date, date)
        }
        val latestDate = if (dateFrame == TimeFrame.Day) today else lastLogged ?: today
        val earliest = Periods.containing(firstLogged, dateFrame, settings).start
        val latest = Periods.containing(latestDate, dateFrame, settings).start
        val period = Periods.containing((filter.dateStart ?: latest).coerceIn(earliest, latest), dateFrame, settings)
        LogStep(period, period.start > earliest, period.start < latest)
    }
    val categorySlice = if (type != LogFilterType.Category) null else
        filter.category?.takeIf { it.categoryId == null || it.categoryId in categoryById } ?: firstCategory(false)
    val accountId = filter.accountId.takeIf { it in accountNames } ?: Account.MAIN_ID
    val matches: (Transaction) -> Boolean = when (type) {
        LogFilterType.All, LogFilterType.Upcoming -> { _ -> true }
        LogFilterType.Type -> when (filter.kind) {
            EntryKind.Transfer -> { tx -> tx.isTransferBetweenAccounts }
            EntryKind.Income -> { tx -> tx.income && !tx.isTransfer }
            EntryKind.Expense -> { tx -> !tx.income && !tx.isTransfer }
        }
        LogFilterType.Date -> requireNotNull(step).period.let { period ->
            { tx -> day(tx) in period }
        }
        LogFilterType.Category -> { tx -> !tx.isTransfer && tx.slice == categorySlice }
        LogFilterType.Account -> { tx -> tx.accountId == accountId }
        LogFilterType.Recurring -> { tx -> tx.fromRepeat }
    }
    val matching = if (searching) {
        val dates = TransactionSearch(today, options.periods).parse(term)
        val words = SearchWords(term, options.currency)
        // A date narrows the list, and words beside it have to match too. The original wording still counts on its own.
        val rest = dates.remainder.takeIf { it.isNotEmpty() }?.let { SearchWords(it, options.currency) }
        fun SearchWords.match(tx: Transaction) =
            matches(tx, tx.categoryId?.let(categoryById::get)?.name, accountNames[tx.accountId], tx.transferId?.let { routes[it]?.title(accountNames) })
        transactions.filter { tx ->
            (dates.period != null && day(tx) in dates.period && rest?.match(tx) != false) || words.match(tx)
        }
    } else {
        transactions.filter(matches)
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
    val days = logDays(logged, now, zone, converter, countsTransfers = type == LogFilterType.Account, includesFuture = searching)
    val narrowed = type != LogFilterType.All || searching
    return LogState(
        loaded = true,
        isEmpty = if (narrowed) days.isEmpty() && upcoming.isEmpty() else transactions.isEmpty(),
        query = query,
        filter = filter,
        step = step,
        datePickerDays = datePickerDays,
        categorySlice = categorySlice,
        balances = if (options.shownTotal == LogTotal.Balances) logBalances(accounts, transactions, converter, now) else null,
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

    init {
        // The period picked no longer starts where it did.
        viewModelScope.launch {
            settings.logOptions().map { it.periods }.distinctUntilChanged().drop(1).collect { filter.update { it.copy(dateStart = null) } }
        }
    }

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

    fun delete(transaction: Transaction) = viewModelScope.saving { dao.delete(transaction) }

    fun stopRepeating(transaction: Transaction) = viewModelScope.saving { dao.stopRepeating(transaction) }

    fun save(account: Account) = viewModelScope.saving { dao.save(account) }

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
