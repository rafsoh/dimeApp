package com.rafaelsoh.dime.ui.insights

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.DimeDao
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.db.now
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingsStore
import com.rafaelsoh.dime.domain.Insights
import com.rafaelsoh.dime.domain.InsightsDashboard
import com.rafaelsoh.dime.domain.InsightsFormatter
import com.rafaelsoh.dime.domain.InsightsTimeFrame
import com.rafaelsoh.dime.domain.PeriodSettings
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

data class InsightsState(
    /** False until the database has been read, so the empty state doesn't flash up first. */
    val loaded: Boolean = false,
    val insights: Insights? = null,
    val dashboard: InsightsDashboard? = null,
    val canStepBack: Boolean = false,
    val canStepForward: Boolean = false,
    val categories: Map<String, Category> = emptyMap(),
    val converter: CurrencyConverter = CurrencyConverter("USD", null),
    val options: InsightsOptions = InsightsOptions(),
    val today: LocalDate = LocalDate.EPOCH,
    val zone: ZoneId = ZoneId.systemDefault(),
) {
    val formatter get() = InsightsFormatter(options.currency, options.showCents)
}

/** Insights for the period [offset] periods before the current one. */
fun insightsState(
    transactions: List<Transaction>,
    categories: List<Category>,
    options: InsightsOptions,
    offset: Int,
    rates: ExchangeRates?,
    now: Instant,
    zone: ZoneId,
): InsightsState {
    val converter = CurrencyConverter(options.currency, rates)
    if (transactions.isEmpty()) return InsightsState(loaded = true, converter = converter, options = options)
    val insights = Insights(transactions, converter, now, zone, options.periods)
    val period = insights.currentPeriod(options.timeFrame).shifted(offset)
    return InsightsState(
        loaded = true,
        insights = insights,
        dashboard = insights.dashboard(period, options.incomeTracking),
        canStepBack = !period.shifted(-1).start.isBefore(insights.earliestStart(options.timeFrame)),
        canStepForward = offset < 0,
        categories = categories.associateBy { it.id },
        converter = converter,
        options = options,
        today = now.atZone(zone).toLocalDate(),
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
    private val now = MutableStateFlow(now())

    val state: StateFlow<InsightsState> =
        combine(dao.transactions(), dao.categories(), settings.insightsOptions(), offset, now) { transactions, categories, options, offset, now ->
            insightsState(transactions, categories, options, offset, rates, now, zone)
        }
            .flowOn(Dispatchers.Default)
            .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), InsightsState())

    fun step(by: Int) = offset.update { minOf(0, it + by) }

    fun setTimeFrame(frame: InsightsTimeFrame) {
        offset.value = 0
        viewModelScope.launch { settings.set(Keys.chartTimeFrame, frame.raw) }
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
