package com.rafaelsoh.dime.domain

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.math.BigDecimal
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.Locale

/** Net worth, balances, transfers, what went into goals and debts, and the Pace card. */
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36])
class InsightsBalancesTest {
    private val zone = ZoneId.of("Asia/Singapore")
    private val now = at("2025-02-11T22:00")
    private val usd = CurrencyConverter("USD", null)
    private val main = Account(id = Account.MAIN_ID, name = "Main", createdAt = at("2024-01-01T00:00"))
    private val trip = Account(id = "trip", name = "Trip", kind = AccountKind.Goal, targetAmount = BigDecimal(1000), startingBalance = BigDecimal(600), createdAt = at("2025-01-01T00:00"))
    private val loan = Account(id = "loan", name = "Loan", kind = AccountKind.Debt, targetAmount = BigDecimal(1000), startingBalance = BigDecimal(-1000), createdAt = at("2025-01-01T00:00"))

    private fun at(text: String) = LocalDateTime.parse(text).atZone(zone).toInstant()
    private fun day(text: String) = LocalDate.parse(text)
    private fun assertAmount(expected: String, actual: BigDecimal?) = assertEquals("$expected but was $actual", 0, BigDecimal(expected).compareTo(actual))

    private fun tx(amount: String, date: String, income: Boolean = false, account: Account = main) =
        Transaction("$amount-$date-${account.id}", BigDecimal(amount), "USD", income, at(date), accountId = account.id)

    private fun transfer(amount: String, from: Account, to: Account, date: String, repeat: Repeat? = null): List<Transaction> {
        val id = "$amount-$date-${from.id}-${to.id}"
        return listOf(
            Transaction("$id-out", BigDecimal(amount), "USD", false, at(date), accountId = from.id, transferId = id, repeat = repeat),
            Transaction("$id-in", BigDecimal(amount), "USD", true, at(date), accountId = to.id, transferId = id, repeat = repeat),
        )
    }

    private fun dashboard(transactions: List<Transaction>, accounts: List<Account>, account: Account? = null, frame: InsightsTimeFrame = InsightsTimeFrame.Month, offset: Int = 0): InsightsDashboard {
        val insights = Insights(transactions, usd, now, zone, PeriodSettings(), account?.id, accounts)
        return insights.dashboard(insights.currentPeriod(frame).shifted(offset), incomeTracking = true, breaksDownByAccount = account == null)
    }

    private fun pace(goal: Account, transactions: List<Transaction> = emptyList()) = insightsPace(goal, transactions, usd, now, zone)

    /** As iOS's `testInsightsNetWorthAcrossEveryAccountMatchesTheLog`. */
    @Test fun netWorthCountsEveryAccountAndTransfersCancelOut() {
        val transactions = transfer("100", main, trip, "2025-02-05T09:00") + tx("50", "2025-02-06T09:00") + tx("20", "2025-01-10T09:00")
        val overview = dashboard(transactions, listOf(main, trip, loan)).overview
        // 600 saved, less 1,000 owed, less January's 20, then less 50 more.
        assertAmount("-420", overview.startBalance)
        assertAmount("-470", overview.endBalance)
        assertAmount("-470", overview.line.last())
        // The start, then the 11 days so far of February's 28, over January's 31.
        assertEquals(12, overview.line.size)
        assertEquals(32, overview.previousLine.size)
        assertAmount("-400", overview.previousLine.first())
        assertAmount("-420", overview.previousLine.last())
        assertTrue(overview.transfers.isEmpty())
    }

    /** As iOS's `testInsightsKeepsTransfersWithZeroNet`. */
    @Test fun oneAccountListsItsTransfers() {
        val adjustment = Transaction("adj", BigDecimal(5), "USD", true, at("2025-02-08T09:00"), accountId = trip.id, transferId = "adj")
        val transactions = transfer("100", main, trip, "2025-02-05T09:00") + transfer("100", trip, main, "2025-02-06T09:00") + adjustment
        val dashboard = dashboard(transactions, listOf(main, trip), trip)
        val overview = dashboard.overview
        assertAmount("0", overview.transfersNet)
        assertEquals(listOf(-100, 100), overview.transfers.map { it.amount.toInt() })
        assertEquals(listOf(main.id, main.id), overview.transfers.map { it.otherId })
        assertEquals(listOf(100, 0, 0, 0), overview.transfersIn.map { it.value.toInt() })
        assertEquals(listOf(100, 0, 0, 0), overview.transfersOut.map { it.value.toInt() })
        // The adjustment moves the balance without being a transfer.
        assertAmount("605", overview.endBalance)
        assertEquals(InsightsSide.Transfers, dashboard.side(InsightsSide.Transfers))
        assertEquals(InsightsSide.Spent, dashboard(transactions, listOf(main, trip)).side(InsightsSide.Transfers))
    }

    @Test fun transfersCompareWithTheSamePointOfTheLastPeriod() {
        val transactions = transfer("80", main, trip, "2025-01-05T09:00") + transfer("500", main, trip, "2025-01-25T09:00") + transfer("100", main, trip, "2025-02-05T09:00")
        assertAmount("80", dashboard(transactions, listOf(main, trip), trip).overview.previousTransfersNet)
    }

    @Test fun setAsideCountsWhatMovedForwardFromEverydayAccounts() {
        val visa = loan.copy(id = "visa", name = "Visa")
        val accounts = listOf(main, trip, loan, visa)
        val transactions = transfer("100", main, trip, "2025-02-05T09:00") + transfer("250", main, loan, "2025-02-06T09:00") +
            // Between two of them, and back out again: neither is set aside.
            transfer("40", trip, visa, "2025-02-07T09:00") + tx("30", "2025-02-08T09:00", account = trip)
        val setAside = dashboard(transactions, accounts).setAside!!
        assertEquals(listOf("loan" to 250, "trip" to 100), setAside.items.map { it.account.id to it.amount.toInt() })
        assertAmount("350", setAside.total)
        assertEquals("Goals & debts", setAside.title)
        val formatter = InsightsFormatter("USD", true, Locale.US)
        assertEquals(listOf("25% paid off", "63% of $1,000"), setAside.items.map { it.status(formatter, Locale.US) })
        assertNull(dashboard(transactions, accounts, main).setAside)
        assertNull(dashboard(transactions, accounts, offset = -1).setAside)
    }

    @Test fun aMonthlyGoalSaysWhichMonth() {
        val rent = Account(id = "rent", name = "Rent", kind = AccountKind.Goal, targetAmount = BigDecimal(500), repeatsMonthly = true, createdAt = at("2025-01-01T00:00"))
        val transactions = transfer("200", main, rent, "2025-01-05T09:00") + transfer("500", main, rent, "2025-02-05T09:00")
        val formatter = InsightsFormatter("USD", true, Locale.US)
        fun status(offset: Int) = dashboard(transactions, listOf(main, rent), offset = offset).setAside!!.items.single().status(formatter, Locale.US)
        assertEquals("Done this month", status(0))
        assertEquals("$200 of $500 in January", status(-1))

        val pace = pace(rent, transactions)!!
        assertEquals(PaceState.MonthDone(BigDecimal(500), streak = 1, met = 0, of = 1), pace.state)
        assertEquals(listOf(0.4f, 1f), pace.months.map { it.share })
    }

    @Test fun aGoalIsOnTrackBehindOrAdding() {
        // 100 a month for three months, and nothing yet this month: 900 by now, 100 to go.
        val monthly = listOf("2024-11-05", "2024-12-05", "2025-01-05").flatMap { transfer("100", main, trip, "${it}T09:00") }
        val adding = pace(trip, monthly)!!.state as PaceState.Adding
        assertAmount("100", adding.perMonth)
        assertEquals(day("2025-02-28"), adding.reach)

        val onTrack = pace(trip.copy(targetDate = at("2025-04-30T00:00")), monthly)!!
        assertEquals(2, (onTrack.state as PaceState.OnTrack).monthsEarly)
        assertEquals(1f, onTrack.projected)

        val behind = pace(trip.copy(targetAmount = BigDecimal(1500), targetDate = at("2025-04-30T00:00")), monthly)!!
        // 600 more at 100 a month takes until July, three months late; 1,200 of 1,500 by the deadline.
        assertEquals(PaceState.Behind(day("2025-07-31"), (behind.state as PaceState.Behind).perMonth, 3), behind.state)
        assertEquals(0.8f, behind.projected, 0.001f)
    }

    @Test fun aGoalsOwnRepeatingTransferSetsItsPace() {
        val repeating = transfer("50", main, trip, "2025-02-10T09:00", Repeat(RepeatUnit.Week, 1))
        val state = pace(trip, repeating)!!.state as PaceState.Adding
        // 350 to go, 50 every Monday from the 17th.
        assertEquals(day("2025-03-31"), state.reach)
        assertEquals(217.4, state.perMonth.toDouble(), 0.1)
    }

    @Test fun aGoalWithNothingGoingInIsPausedOrNotStarted() {
        assertEquals(PaceState.Paused(null, false), pace(trip)!!.state)
        val empty = trip.copy(startingBalance = BigDecimal.ZERO, targetDate = at("2025-05-31T00:00"))
        // February to May: four month ends.
        assertAmount("250", (pace(empty)!!.state as PaceState.NotStarted).needed)
        // The 15th comes before May's end, so three.
        assertEquals(333.33, (pace(empty.copy(targetDate = at("2025-05-15T00:00")))!!.state as PaceState.NotStarted).needed!!.toDouble(), 0.01)
        assertNull((pace(empty.copy(targetDate = null))!!.state as PaceState.NotStarted).needed)
    }

    @Test fun aGoalIsReachedWhenItLastGotThere() {
        val reached = pace(trip.copy(targetDate = at("2025-03-31T00:00")), transfer("400", main, trip, "2025-01-20T09:00"))!!
        assertEquals(PaceState.Reached(day("2025-01-20"), 2), reached.state)
        assertTrue(reached.isDone)
        // Every account and Main have no pace, nor does a period that's over.
        assertNull(pace(main))
        assertNull(dashboard(emptyList(), listOf(main, trip), trip, offset = -1).pace)
        assertNotNull(dashboard(emptyList(), listOf(main, trip), trip).pace)
    }

    @Test fun aDebtSaysWhenItsPaidOff() {
        val paying = loan.copy(paymentAmount = BigDecimal(250))
        val state = pace(paying)!!.state as PaceState.Debt
        assertAmount("0", state.interest)
        assertAmount("250", state.payment)
        assertNull(pace(loan))
        assertEquals(PaceState.PaidOff(day("2025-02-05")), pace(paying, transfer("1000", main, paying, "2025-02-05T09:00"))!!.state)
    }
}
