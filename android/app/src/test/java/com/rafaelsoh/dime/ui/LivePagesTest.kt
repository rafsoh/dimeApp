package com.rafaelsoh.dime.ui

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.rafaelsoh.dime.data.db.Budget
import com.rafaelsoh.dime.data.db.BudgetPeriod
import com.rafaelsoh.dime.data.db.DimeDatabase
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.db.now
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingsStore
import com.rafaelsoh.dime.domain.currency.ExchangeRates
import com.rafaelsoh.dime.ui.budget.BudgetViewModel
import com.rafaelsoh.dime.ui.insights.InsightsViewModel
import com.rafaelsoh.dime.ui.log.LogViewModel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.math.BigDecimal
import java.time.Instant

/** Pages that stay open show an entry as soon as it's saved, in real time: each has to beat its once-a-minute look. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], application = android.app.Application::class)
class LivePagesTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val db = DimeDatabase.inMemory(context)
    private val dao = db.dao()
    private val settings = SettingsStore(context)
    private val screen = CoroutineScope(Dispatchers.Default)
    private val rates = object : ExchangeRates {
        var euro: Double? = null
        override val changes = MutableStateFlow(0)
        override fun unitsPerDollar(currency: String, on: Instant) = if (currency == "USD") 1.0 else euro
    }

    @Before fun start() = Dispatchers.setMain(Dispatchers.Default)

    @After fun stop() {
        screen.cancel()
        db.close()
        Dispatchers.resetMain()
    }

    private suspend fun spend(amount: String, currency: String = "USD") =
        dao.save(Transaction(amount = BigDecimal(amount), currency = currency, income = false, date = now(), note = "Lunch"))

    /** Opens the page, and once it shows [before], runs [change] and waits for [after]. */
    private fun <T> live(state: StateFlow<T>, before: (T) -> Boolean, change: suspend () -> Unit, after: (T) -> Boolean) {
        runBlocking {
            screen.launch { state.collect {} }
            withTimeout(5_000) { state.first(before) }
            delay(50)
            change()
            withTimeout(5_000) { state.first(after) }
        }
    }

    private fun setUp() = runBlocking {
        settings.set(Keys.currency, "USD")
        dao.insertIfMissing(DimeDatabase.mainAccount())
    }

    @Test fun log() {
        setUp()
        live(LogViewModel(dao, settings, rates).state, { it.loaded }, { spend("12") }) { it.days.isNotEmpty() && it.upcoming.isEmpty() }
    }

    @Test fun insights() {
        setUp()
        live(InsightsViewModel(dao, settings, rates).state, { it.loaded }, { spend("12") }) { it.dashboard?.spent?.total?.value?.compareTo(BigDecimal("12")) == 0 }
    }

    @Test fun budgets() {
        setUp()
        runBlocking { dao.save(Budget(id = Budget.OVERALL_ID, amount = BigDecimal("100"), period = BudgetPeriod.Month, start = now())) }
        live(BudgetViewModel(dao, settings, rates).state, { it.overall != null }, { spend("12") }) { it.overall?.snapshot?.spent?.compareTo(BigDecimal("12")) == 0 }
    }

    @Test fun exchangeRatesThatArriveLater() {
        setUp()
        runBlocking { spend("10", "EUR") }
        live(InsightsViewModel(dao, settings, rates).state, { it.loaded }, { rates.euro = 0.5; rates.changes.value++ }) {
            it.dashboard?.spent?.total?.value?.compareTo(BigDecimal("20")) == 0
        }
    }
}
