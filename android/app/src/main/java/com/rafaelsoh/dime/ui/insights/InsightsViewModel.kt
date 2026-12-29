package com.rafaelsoh.dime.ui.insights

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.DimeDao
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.db.now
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingsStore
import com.rafaelsoh.dime.domain.Insights
import com.rafaelsoh.dime.domain.InsightsDashboard
import com.rafaelsoh.dime.domain.InsightsFormatter
import com.rafaelsoh.dime.domain.InsightsPeriod
import com.rafaelsoh.dime.domain.InsightsSide
import com.rafaelsoh.dime.domain.InsightsTimeFrame
import com.rafaelsoh.dime.domain.PeriodSettings
import com.rafaelsoh.dime.domain.currency
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.currency.ExchangeRates
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/** The settings Insights follows. */
data class InsightsOptions(
    val currency: String = "USD",
    val showCents: Boolean = true,
    val showSign: Boolean = true,
    val incomeTracking: Boolean = true,
    val timeFrame: InsightsTimeFrame = InsightsTimeFrame.Week,
    val periods: PeriodSettings = PeriodSettings(),
)

/** Until the database is read. `LocalDate.EPOCH` is only there from Android 14 and crashes before it. */
private val NO_DAY: LocalDate = LocalDate.ofEpochDay(0)

data class InsightsState(
    /** False until the database has been read, so the empty state doesn't flash up first. */
    val loaded: Boolean = false,
    val insights: Insights? = null,
    val dashboard: InsightsDashboard? = null,
    val canStepBack: Boolean = false,
    val canStepForward: Boolean = false,
    val categories: Map<String, Category> = emptyMap(),
    val accounts: List<Account> = emptyList(),
    /** The account the dashboard shows, or null for every account, including when the chosen one was deleted. */
    val accountId: String? = null,
    val converter: CurrencyConverter = CurrencyConverter("USD", null),
    val options: InsightsOptions = InsightsOptions(),
    /** What the top row has picked; the dashboard falls back to spending when it can't show it. */
    val side: InsightsSide = InsightsSide.Spent,
    /** The days a custom range can be picked from. */
    val pickableDays: ClosedRange<LocalDate> = NO_DAY..NO_DAY,
    val today: LocalDate = NO_DAY,
    val zone: ZoneId = ZoneId.systemDefault(),
) {
    /** One account with a currency of its own is shown in that currency throughout; otherwise the main one. */
    fun formatter(showCents: Boolean) = InsightsFormatter(dashboard?.account?.currency(options.currency) ?: options.currency, showCents)

    val formatter get() = formatter(options.showCents)
}

/** A custom range in place of the saved time frame: [days], or the last two weeks until some are picked. */
data class CustomRange(val days: ClosedRange<LocalDate>? = null)

/** Insights for the period [offset] periods before the current one, or for a [custom] range. */
fun insightsState(
    transactions: List<Transaction>,
    categories: List<Category>,
    options: InsightsOptions,
    offset: Int,
    rates: ExchangeRates?,
    now: Instant,
    zone: ZoneId,
    accounts: List<Account> = emptyList(),
    account: String = "",
    side: InsightsSide = InsightsSide.Spent,
    custom: CustomRange? = null,
): InsightsState {
    val converter = CurrencyConverter(options.currency, rates)
    if (transactions.isEmpty()) return InsightsState(loaded = true, converter = converter, options = options, accounts = accounts)
    val accountId = account.takeIf { id -> accounts.size > 1 && accounts.any { it.id == id } }
    val insights = Insights(transactions, converter, now, zone, options.periods, accountId, accounts)
    val today = insights.today
    val period = if (custom != null) InsightsPeriod.custom(custom.days, today) else insights.currentPeriod(options.timeFrame).shifted(offset)
    return InsightsState(
        loaded = true,
        insights = insights,
        dashboard = insights.dashboard(period, options.incomeTracking, breaksDownByAccount = accounts.size > 1 && accountId == null),
        canStepBack = custom == null && !period.shifted(-1).start.isBefore(insights.earliestStart(options.timeFrame)),
        canStepForward = custom == null && offset < 0,
        categories = categories.associateBy { it.id },
        accounts = accounts,
        accountId = accountId,
        converter = converter,
        options = options,
        side = side,
        pickableDays = listOfNotNull(period.start, insights.firstDay, today.minusYears(5)).min()..today,
        today = today,
        zone = zone,
    )
}

class InsightsViewModel(
    dao: DimeDao,
    private val settings: SettingsStore,
    rates: ExchangeRates,
    zone: ZoneId = ZoneId.systemDefault(),
) : ViewModel() {
    /** Periods back from the current one. */
    private val offset = MutableStateFlow(0)
    /** Not saved: Insights opens on the time frame picked before it. */
    private val custom = MutableStateFlow<CustomRange?>(null)
    private val now = MutableStateFlow(now())

    private class Rows(val transactions: List<Transaction>, val categories: List<Category>, val accounts: List<Account>)

    val state: StateFlow<InsightsState> =
        combine(
            combine(dao.transactions(), dao.categories(), dao.accounts(), ::Rows),
            settings.insightsOptions(),
            combine(settings.flow(Keys.insightsAccount), settings.flow(Keys.insightsSide), ::Pair),
            combine(offset, custom, ::Pair),
            now,
        ) { rows, options, (account, side), (offset, custom), now ->
            insightsState(rows.transactions, rows.categories, options, offset, rates, now, zone, rows.accounts, account, InsightsSide.fromRaw(side), custom)
        }
            .flowOn(Dispatchers.Default)
            .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), InsightsState())

    fun step(by: Int) = offset.update { minOf(0, it + by) }

    fun setTimeFrame(frame: InsightsTimeFrame) {
        offset.value = 0
        if (frame == InsightsTimeFrame.Custom) {
            custom.update { it ?: CustomRange(lastDays) }
            return
        }
        viewModelScope.launch {
            settings.set(Keys.chartTimeFrame, frame.raw)
            custom.value = null
        }
    }

    /** The range picked last, for coming back to it. */
    private var lastDays: ClosedRange<LocalDate>? = null

    fun setCustomDays(days: ClosedRange<LocalDate>) {
        lastDays = days
        custom.value = CustomRange(days)
    }

    fun setSide(side: InsightsSide) {
        viewModelScope.launch { settings.set(Keys.insightsSide, side.raw) }
    }

    /** Scopes the dashboard to an account, or every account with null. */
    fun setAccount(id: String?) {
        viewModelScope.launch { settings.set(Keys.insightsAccount, id.orEmpty()) }
    }

    /** Catches up with the time, so the current period moves on and new exchange rates are used. */
    fun refresh() {
        now.value = now()
    }
}

private fun SettingsStore.insightsOptions(): Flow<InsightsOptions> {
    val periods = combine(flow(Keys.firstWeekday), flow(Keys.firstDayOfMonth), ::PeriodSettings)
    return combine(flow(Keys.currency), flow(Keys.showCents), flow(Keys.showExpenseOrIncomeSign), flow(Keys.incomeTracking), combine(flow(Keys.chartTimeFrame), periods, ::Pair)) { currency, cents, sign, income, (frame, periods) ->
        InsightsOptions(currency, cents, sign, income, InsightsTimeFrame.fromRaw(frame), periods)
    }
}
