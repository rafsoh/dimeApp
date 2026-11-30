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
import com.rafaelsoh.dime.domain.LogDay
import com.rafaelsoh.dime.domain.LogSummary
import com.rafaelsoh.dime.domain.LogTimeFrame
import com.rafaelsoh.dime.domain.PeriodSettings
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
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.ZoneId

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
): LogState {
    val converter = CurrencyConverter(options.currency, rates)
    val upcoming = if (options.showUpcoming) upcoming(transactions, now, zone, options.upcomingSoonOnly) else emptyList()
    return LogState(
        loaded = true,
        isEmpty = transactions.isEmpty(),
        summary = logSummary(transactions, options.timeFrame, now, zone, options.periods, converter),
        upcoming = upcoming,
        upcomingTotal = signedTotal(upcoming.map { it.transaction }, converter),
        days = logDays(transactions, now, zone, converter),
        categories = categories.associateBy { it.id },
        accountNames = accounts.associate { it.id to it.name },
        transferRoutes = transferRoutes(transactions),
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
    val state: StateFlow<LogState> =
        combine(dao.transactions(), dao.categories(), dao.accounts(), settings.logOptions(), minutes()) { transactions, categories, accounts, options, now ->
            logState(transactions, categories, accounts, options, rates, now, zone)
        }
            .flowOn(Dispatchers.Default)
            .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), LogState())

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
