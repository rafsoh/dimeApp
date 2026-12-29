package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.currency.ExchangeRates
import com.rafaelsoh.dime.ui.log.LogFilter
import com.rafaelsoh.dime.ui.log.LogFilterType
import com.rafaelsoh.dime.ui.log.LogStep
import com.rafaelsoh.dime.ui.log.LogOptions
import com.rafaelsoh.dime.ui.log.logState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.Locale

class LogTest {
    private val zone = ZoneId.of("Asia/Singapore")
    private val now = at("2025-02-11T22:00")
    private val usd = CurrencyConverter("USD", null)

    private fun at(text: String) = LocalDateTime.parse(text).atZone(zone).toInstant()
    private fun day(text: String) = LocalDate.parse(text)

    private fun tx(
        id: String,
        amount: String,
        date: String,
        income: Boolean = false,
        note: String = "",
        currency: String = "USD",
        transferId: String? = null,
        accountId: String = "main",
        repeat: Repeat? = null,
    ) = Transaction(id, BigDecimal(amount), currency, income, at(date), note, accountId = accountId, transferId = transferId, repeat = repeat)

    /** A transfer of [amount] from Main to Savings. */
    private fun transfer(id: String, amount: String, date: String, repeat: Repeat? = null) = listOf(
        tx("$id-out", amount, date, transferId = id, repeat = repeat),
        tx("$id-in", amount, date, income = true, transferId = id, accountId = "savings", repeat = repeat),
    )

    @Test fun eachTransferOnceByItsOutgoingLeg() {
        val legs = transfer("TR", "50", "2025-02-11T09:00")
        assertEquals(listOf("TR-out"), legs.oneLegPerTransfer().map { it.id })
        assertEquals(listOf("TR-out"), legs.reversed().oneLegPerTransfer().map { it.id })
        // The incoming leg stands in when the outgoing one is missing.
        assertEquals(listOf("TR-in"), legs.drop(1).oneLegPerTransfer().map { it.id })
        assertEquals(listOf("A"), listOf(tx("A", "1", "2025-02-11T09:00", income = true)).oneLegPerTransfer().map { it.id })
    }

    private val accounts = listOf(Account(id = "main", name = "Main"), Account(id = "savings", name = "Savings"))

    @Test fun anAccountsLogShowsItsSideOfATransferAndCountsIt() {
        val legs = transfer("TR", "50", "2025-02-11T09:00")
        val state = logState(
            legs + tx("other", "20", "2025-02-11T10:00", accountId = "savings"),
            emptyList(), accounts, LogOptions(), null, now, zone,
            filter = LogFilter(type = LogFilterType.Account, accountId = "savings"),
        )

        val day = state.days.single()
        assertEquals(listOf("other", "TR-in"), day.transactions.map { it.id })
        // 50 in, 20 out.
        assertEquals(0, BigDecimal("30").compareTo(day.total!!.value))
    }

    @Test fun searchSpansEveryAccountWhateverTheFilter() {
        val legs = transfer("TR", "50", "2025-02-11T09:00")
        val state = logState(
            legs + tx("other", "20", "2025-02-11T10:00", accountId = "savings"),
            emptyList(), accounts, LogOptions(), null, now, zone,
            query = "main",
            filter = LogFilter(type = LogFilterType.Account, accountId = "savings"),
        )

        assertEquals(listOf("TR-out"), state.days.single().transactions.map { it.id })
        assertEquals("Main → Savings", state.transferRoutes.getValue("TR").title(state.accountNames))
        assertEquals(emptyList<Upcoming>(), state.upcoming)
    }

    @Test fun typeFilterSeparatesExpensesIncomeAndTransfers() {
        val rows = transfer("TR", "50", "2025-02-11T09:00") + tx("food", "5", "2025-02-11T10:00") + tx("pay", "9", "2025-02-11T11:00", income = true)
        fun shown(kind: EntryKind) = logState(rows, emptyList(), accounts, LogOptions(), null, now, zone, filter = LogFilter(LogFilterType.Type, kind = kind))
            .days.flatMap { day -> day.transactions.map { it.id } }

        assertEquals(listOf("food"), shown(EntryKind.Expense))
        assertEquals(listOf("pay"), shown(EntryKind.Income))
        assertEquals(listOf("TR-out"), shown(EntryKind.Transfer))
    }

    @Test fun dateFilterStartsAtTheLatestAvailablePeriodAndStepsNoFurther() {
        val rows = listOf(tx("jan", "1", "2025-01-20T10:00"), tx("feb", "2", "2025-02-03T10:00"), tx("later", "3", "2025-03-01T10:00"))
        val month = logState(rows, emptyList(), accounts, LogOptions(), null, now, zone, filter = LogFilter(LogFilterType.Date, dateFrame = TimeFrame.Month))
        assertEquals(LogStep(Period(day("2025-02-01"), day("2025-03-01")), hasPrevious = true, hasNext = false), month.step)
        assertEquals(listOf("feb"), month.days.flatMap { d -> d.transactions.map { it.id } })

        val january = logState(rows, emptyList(), accounts, LogOptions(), null, now, zone, filter = LogFilter(LogFilterType.Date, dateFrame = TimeFrame.Month, dateStart = day("2025-01-01")))
        assertEquals(LogStep(Period(day("2025-01-01"), day("2025-02-01")), hasPrevious = false, hasNext = true), january.step)

        val today = logState(rows, emptyList(), accounts, LogOptions(), null, now, zone, filter = LogFilter(LogFilterType.Date))
        assertEquals(LogStep(Period(day("2025-02-11"), day("2025-02-12")), hasPrevious = true, hasNext = false), today.step)
        assertEquals(true, today.days.isEmpty())
    }

    @Test fun yearFilterUsesCalendarYearsAndExcludesFutureTransactions() {
        val rows = listOf(
            tx("previous", "1", "2024-12-31T23:59"),
            tx("start", "2", "2025-01-01T00:00"),
            tx("future", "3", "2025-03-01T10:00"),
        )
        val year = LogFilter(LogFilterType.Date, dateFrame = TimeFrame.Year)
        fun state(filter: LogFilter) = logState(rows, emptyList(), accounts, LogOptions(), null, now, zone, filter = filter)

        val current = state(year)
        assertEquals(LogStep(Period(day("2025-01-01"), day("2026-01-01")), hasPrevious = true, hasNext = false), current.step)
        assertEquals(listOf("start"), current.days.flatMap { it.transactions.map { tx -> tx.id } })

        val previous = state(year.copy(dateStart = day("2024-01-01")))
        assertEquals(LogStep(Period(day("2024-01-01"), day("2025-01-01")), hasPrevious = false, hasNext = true), previous.step)
        assertEquals(listOf("previous"), previous.days.flatMap { it.transactions.map { tx -> tx.id } })
    }

    @Test fun customDateRangeIncludesBothEndpoints() {
        val rows = listOf(
            tx("before", "1", "2025-01-30T23:59"),
            tx("first", "2", "2025-01-31T00:00"),
            tx("last", "3", "2025-02-02T23:59"),
            tx("after", "4", "2025-02-03T00:00"),
            tx("future", "5", "2025-02-11T23:00"),
        )
        val custom = LogFilter(LogFilterType.Date, dateFrame = null)
        fun state(filter: LogFilter) = logState(rows, emptyList(), accounts, LogOptions(), null, now, zone, filter = filter)

        val default = state(custom)
        assertEquals(Period(day("2025-01-29"), day("2025-02-12")), default.step?.period)
        assertEquals(listOf("after", "last", "first", "before"), default.days.flatMap { it.transactions.map { tx -> tx.id } })

        val range = state(custom.copy(customDates = day("2025-01-31")..day("2025-02-02")))
        assertEquals(listOf("last", "first"), range.days.flatMap { it.transactions.map { tx -> tx.id } })

        val single = state(custom.copy(customDates = day("2025-02-02")..day("2025-02-02")))
        assertEquals(listOf("last"), single.days.flatMap { it.transactions.map { tx -> tx.id } })
    }

    @Test fun daysAreNewestFirstWithSignedTotals() {
        val days = logDays(
            listOf(
                tx("old", "5", "2025-02-09T12:00"),
                tx("lunch", "7.5", "2025-02-11T12:00", note = "b"),
                tx("pay", "100", "2025-02-11T12:00", income = true, note = "a"),
                tx("late", "3", "2025-02-11T23:30"),
                tx("night", "2", "2025-02-10T23:59"),
            ) + transfer("TR", "50", "2025-02-11T08:00"),
            now, zone, usd,
        )

        assertEquals(listOf(day("2025-02-11"), day("2025-02-10"), day("2025-02-09")), days.map { it.day })
        // Not "late", which is still to come; same-time transactions by note.
        assertEquals(listOf("pay", "lunch", "TR-out"), days[0].transactions.map { it.id })
        // Transfers are neither spending nor income.
        assertEquals(BigDecimal("92.5"), days[0].total!!.value)
        assertEquals(BigDecimal("-2"), days[1].total!!.value)
    }

    @Test fun aDayOfOnlyTransfersHasNoTotal() {
        val days = logDays(transfer("TR", "50", "2025-02-11T08:00"), now, zone, usd)
        assertEquals(listOf("TR-out"), days.single().transactions.map { it.id })
        assertNull(days.single().total)
    }

    @Test fun totalsLeaveOutAmountsWithoutARate() {
        val rates = ExchangeRates { currency, _ -> mapOf("EUR" to 0.5)[currency] }
        val total = logDays(listOf(tx("A", "10", "2025-02-11T09:00"), tx("B", "1", "2025-02-11T09:00", currency = "JPY")), now, zone, CurrencyConverter("USD", rates)).single().total!!
        assertEquals(BigDecimal("-10"), total.value)
        assertEquals(1, total.report.excludedCount)
    }

    @Test fun upcomingShowsRepeatsOnTheirNextDayAndFutureTransactions() {
        val monthly = Repeat(RepeatUnit.Month, 1)
        val transactions = listOf(
            tx("netflix", "15.49", "2025-01-15T09:00", repeat = monthly),
            tx("trip", "300", "2025-03-20T10:00"),
            tx("tonight", "9", "2025-02-11T23:00"),
            tx("past", "4", "2025-02-10T09:00"),
        ) + transfer("TR", "310", "2025-02-01T00:00", Repeat(RepeatUnit.Week, 2))

        val upcoming = upcoming(transactions, now, zone, soon = false)
        assertEquals(
            listOf("trip" to day("2025-03-20"), "TR-out" to day("2025-02-15"), "netflix" to day("2025-02-15"), "tonight" to day("2025-02-11")),
            upcoming.map { it.transaction.id to it.day },
        )
        assertEquals(BigDecimal("-324.49"), signedTotal(upcoming.map { it.transaction }, usd)!!.value)

        // The next two weeks: up to, not including, 25 February.
        assertEquals(listOf("TR-out", "netflix", "tonight"), upcoming(transactions, now, zone, soon = true).map { it.transaction.id })
    }

    @Test fun summaryCountsTheTimeFrameUpToNow() {
        val transactions = listOf(
            tx("lastWeek", "100", "2025-02-08T12:00"),
            tx("sunday", "10", "2025-02-09T00:00"),
            tx("pay", "250", "2025-02-10T09:00", income = true),
            tx("today", "5.5", "2025-02-11T09:00"),
            tx("tonight", "1000", "2025-02-11T23:00"),
        ) + transfer("TR", "50", "2025-02-11T08:00")

        // Weeks start on Sunday by default; 9 February 2025 is one.
        val week = logSummary(transactions, LogTimeFrame.Week, now, zone, PeriodSettings(), usd)
        assertEquals(BigDecimal("234.5"), week.net.value)
        assertEquals(BigDecimal("15.5"), week.spent.value)
        assertEquals(BigDecimal("250"), week.income.value)

        assertEquals(BigDecimal("-5.5"), logSummary(transactions, LogTimeFrame.Today, now, zone, PeriodSettings(), usd).net.value)
        assertEquals(BigDecimal("134.5"), logSummary(transactions, LogTimeFrame.AllTime, now, zone, PeriodSettings(), usd).net.value)
        // Weeks from Monday leave out Sunday.
        assertEquals(BigDecimal("5.5"), logSummary(transactions, LogTimeFrame.Week, now, zone, PeriodSettings(firstWeekday = 2), usd).spent.value)
    }

    @Test fun dayLabels() {
        val today = day("2025-02-11")
        assertEquals("today", dayLabel(today, today, Locale.UK))
        assertEquals("yesterday", dayLabel(day("2025-02-10"), today, Locale.UK))
        assertEquals("Sun, 9 Feb", dayLabel(day("2025-02-09"), today, Locale.UK))
        assertEquals("Tue, 31 Dec '24", dayLabel(day("2024-12-31"), today, Locale.UK))
    }

    private fun search(query: String, rows: List<Transaction>, options: LogOptions = LogOptions(), accounts: List<Account> = this.accounts) =
        logState(rows, emptyList(), accounts, options, null, now, zone, query = query).days.flatMap { day -> day.transactions.map { it.id } }

    @Test fun searchReadsDatesAndTheWordsBesideThem() {
        val rows = listOf(
            tx("coffee", "4", "2025-02-05T09:00", note = "Coffee"),
            tx("lunch", "9", "2025-02-05T12:00", note = "Lunch"),
            tx("later", "4", "2025-02-11T09:00", note = "Coffee"),
            tx("noted", "1", "2025-01-01T09:00", note = "Paid for last week"),
        )
        assertEquals(listOf("coffee"), search("coffee last week", rows))
        // The words as they're written still count.
        assertEquals(listOf("lunch", "coffee", "noted"), search("last week", rows))
    }

    @Test fun searchReadsAmountsCurrenciesAndAccents() {
        val rows = listOf(
            tx("cafe", "1250.5", "2025-02-05T09:00", note = "Café"),
            tx("yen", "300", "2025-02-05T08:00", currency = "JPY"),
            tx("future", "8", "2025-06-01T08:00", note = "Holiday"),
        )
        assertEquals(listOf("cafe"), search("$1,250.50", rows))
        assertEquals(emptyList<String>(), search("125", rows))
        assertEquals(listOf("cafe"), search("cafe", rows))
        assertEquals(listOf("yen"), search("jpy", rows))
        assertEquals(listOf("future"), search("holiday", rows))
    }

    @Test fun balanceAdjustmentsAreNotTransfers() {
        val adjustment = tx("adj", "25", "2025-02-11T09:00", income = true).copy(transferId = "adj")
        val rows = transfer("TR", "50", "2025-02-11T08:00") + adjustment
        val transfers = logState(rows, emptyList(), accounts, LogOptions(), null, now, zone, filter = LogFilter(LogFilterType.Type, kind = EntryKind.Transfer))
        assertEquals(listOf("TR-out"), transfers.days.flatMap { day -> day.transactions.map { it.id } })
        assertEquals(listOf("adj"), search("adjustment", rows))
        assertEquals("Balance adjustment", adjustment.displayTitle(null))
    }

    @Test fun balancesKeepGoalsAndDebtsApartFromCash() {
        val goal = Account(id = "goal", name = "Trip", kind = AccountKind.Goal, currencyCode = "EUR")
        val rows = listOf(
            tx("pay", "100", "2025-02-10T09:00", income = true),
            tx("saved", "10", "2025-02-10T10:00", income = true, currency = "EUR", accountId = "goal"),
            tx("future", "999", "2025-03-01T09:00", income = true),
        )
        val converter = CurrencyConverter("USD") { currency, _ -> mapOf("USD" to 1.0, "EUR" to 0.5)[currency] }
        val balances = logBalances(accounts + goal, rows, converter, now)
        assertEquals(0, BigDecimal(120).compareTo(balances.netWorth.value))
        assertEquals(0, BigDecimal(100).compareTo(balances.cash!!.value))
        assertEquals(0, BigDecimal(10).compareTo(balances.byAccount.getValue("goal").value))
        assertNull(logBalances(accounts, rows, converter, now).cash)
    }
}
