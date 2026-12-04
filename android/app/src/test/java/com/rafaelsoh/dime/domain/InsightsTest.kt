package com.rafaelsoh.dime.domain

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.ui.insights.InsightsOptions
import com.rafaelsoh.dime.ui.insights.insightsState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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

/** On Robolectric for Android's ICU, which words when a recurring charge is due. */
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36])
class InsightsTest {
    private val zone = ZoneId.of("Asia/Singapore")
    /** A Tuesday evening; weeks start on Sunday, so this week is 9 to 15 February. */
    private val now = at("2025-02-11T22:00")
    private val usd = CurrencyConverter("USD", null)
    private val us = Locale.US

    private fun at(text: String) = LocalDateTime.parse(text).atZone(zone).toInstant()
    private fun day(text: String) = LocalDate.parse(text)

    private fun tx(
        id: String,
        amount: String,
        date: String,
        income: Boolean = false,
        category: String? = null,
        currency: String = "USD",
        repeat: Repeat? = null,
        transferId: String? = null,
    ) = Transaction(id, BigDecimal(amount), currency, income, at(date), categoryId = category, repeat = repeat, transferId = transferId)

    private fun insights(vararg transactions: Transaction, settings: PeriodSettings = PeriodSettings()) =
        Insights(transactions.toList(), usd, now, zone, settings)

    private fun week(start: String) = InsightsPeriod(InsightsTimeFrame.Week, day(start), day(start).plusWeeks(1))

    private fun assertAmount(expected: String, actual: BigDecimal) = assertEquals(0, BigDecimal(expected).compareTo(actual))

    @Test fun periodTitles() {
        assertEquals("9 – 15 Feb", week("2025-02-09").title(us))
        assertEquals("26 Jan – 1 Feb", week("2025-01-26").title(us))
        assertEquals("February 2025", InsightsPeriod(InsightsTimeFrame.Month, day("2025-02-01"), day("2025-03-01")).title(us))
        assertEquals("15 Jan – 14 Feb", InsightsPeriod(InsightsTimeFrame.Month, day("2025-01-15"), day("2025-02-15")).title(us))
        assertEquals("2025", InsightsPeriod(InsightsTimeFrame.Year, day("2025-01-01"), day("2026-01-01")).title(us))
        // A month starting late is named after the month most of it falls in.
        assertEquals("Feb", InsightsPeriod(InsightsTimeFrame.Month, day("2025-01-20"), day("2025-02-20")).shortLabel(us))
    }

    @Test fun currentPeriodsFollowTheWeekAndMonthStart() {
        val insights = insights(settings = PeriodSettings(firstWeekday = 2, firstDayOfMonth = 15))
        assertEquals(week("2025-02-10"), insights.currentPeriod(InsightsTimeFrame.Week))
        assertEquals(day("2025-01-15"), insights.currentPeriod(InsightsTimeFrame.Month).start)
        assertEquals(day("2025-01-01"), insights.currentPeriod(InsightsTimeFrame.Year).start)
    }

    @Test fun bucketsTotalEachDayUpToNow() {
        val insights = insights(
            tx("a", "5", "2025-02-09T08:00"),
            tx("b", "7.5", "2025-02-11T12:00"),
            tx("c", "2.5", "2025-02-11T13:00"),
            tx("later", "100", "2025-02-11T23:00"),
            tx("pay", "50", "2025-02-10T09:00", income = true),
            tx("move", "30", "2025-02-10T09:00", transferId = "T"),
        )
        val dashboard = insights.dashboard(week("2025-02-09"), incomeTracking = true)
        val buckets = dashboard.buckets
        assertEquals(7, buckets.size)
        assertEquals(listOf(5, 0, 10, 0, 0, 0, 0), buckets.map { it.value.toInt() })
        assertEquals(listOf(false, false, true, false, false, false, false), buckets.map { it.isCurrent })
        assertEquals(listOf(false, false, false, true, true, true, true), buckets.map { it.isFuture })
        assertAmount("15", dashboard.spent.value)
        assertEquals(listOf("S", "M", "T", "W", "T", "F", "S"), buckets.mapIndexed { i, b -> b.label(InsightsTimeFrame.Week, i, us) })
    }

    @Test fun monthsAndYearsBucketByDayAndMonth() {
        val insights = insights(tx("a", "5", "2025-01-03T08:00"), tx("b", "6", "2025-02-03T08:00"))
        val month = insights.buckets(insights.currentPeriod(InsightsTimeFrame.Month), emptyList())
        assertEquals(28, month.size)
        assertEquals(listOf("1", "8", "15", "22"), month.mapIndexed { i, b -> b.label(InsightsTimeFrame.Month, i) }.filter { it.isNotEmpty() })

        val year = insights.dashboard(insights.currentPeriod(InsightsTimeFrame.Year), incomeTracking = false).buckets
        assertEquals(12, year.size)
        assertAmount("5", year[0].value)
        assertAmount("6", year[1].value)
        assertTrue(year[1].isCurrent)
        assertEquals("J", year[0].label(InsightsTimeFrame.Year, 0, us))
    }

    @Test fun averagesSkipTimeBeforeTheFirstTransaction() {
        val early = insights(tx("a", "30", "2025-01-01T08:00"))
        assertEquals(3, early.averageSpan(week("2025-02-09")))
        assertEquals(7, early.averageSpan(week("2025-02-02")))

        val recent = insights(tx("a", "30", "2025-02-10T08:00"))
        assertEquals(2, recent.averageSpan(week("2025-02-09")))

        // Years average over months, from the first one with a transaction.
        val year = InsightsPeriod(InsightsTimeFrame.Year, day("2025-01-01"), day("2026-01-01"))
        assertEquals(2, early.averageSpan(year))
        assertEquals(1, recent.averageSpan(year))
    }

    @Test fun theAverageLineNeedsDataInAQuarterOfElapsedBars() {
        fun bucket(value: Int, future: Boolean = false) = InsightsBucket(LocalDate.EPOCH, BigDecimal(value), isCurrent = false, isFuture = future)
        assertTrue(showsAverage(listOf(bucket(1), bucket(2), bucket(0), bucket(0, future = true)), BigDecimal.ONE))
        assertFalse(showsAverage(listOf(bucket(1), bucket(0)), BigDecimal.ONE))
        assertFalse(showsAverage(listOf(bucket(1), bucket(1)) + List(7) { bucket(0) }, BigDecimal.ONE))
        assertFalse(showsAverage(listOf(bucket(1), bucket(1)), BigDecimal.ZERO))
    }

    @Test fun categoriesAreLargestFirstWithShares() {
        val insights = insights()
        val totals = insights.categoryTotals(
            listOf(
                tx("a", "10", "2025-02-10T08:00", category = "food"),
                tx("b", "20", "2025-02-10T08:00", category = "food"),
                tx("c", "50", "2025-02-10T08:00", category = "rent"),
                tx("d", "20", "2025-02-10T08:00"),
            ),
        )
        assertEquals(listOf(CategorySlice("rent", false), CategorySlice("food", false), CategorySlice(null, false)), totals.map { it.slice })
        assertEquals(listOf(50, 30, 20), totals.map { it.percent })
    }

    /** Spending this week (9–15 Feb) and last, a monthly charge due on the 13th, and income. */
    private val week = arrayOf(
        tx("first", "100", "2025-02-03T08:00", category = "food"),
        tx("a", "10", "2025-02-09T08:00", category = "food"),
        tx("b", "20", "2025-02-10T08:00", category = "rent"),
        tx("c", "30", "2025-02-11T08:00", category = "food"),
        tx("pay", "250", "2025-02-10T09:00", income = true),
        tx("netflix", "15", "2025-01-13T00:00", repeat = Repeat(RepeatUnit.Month, 1)),
    )

    @Test fun projectionsAddThePaceAndScheduledCharges() {
        val dashboard = insights(*week).dashboard(week("2025-02-09"), incomeTracking = true)
        // 60 over the 3 days so far, 20 a day for the 4 left (12–15 Feb), and 15 due on the 13th; last week was 100.
        assertAmount("155", dashboard.projection!!.amount)
        assertEquals(55, dashboard.changePercent)
        assertEquals(-0.4, dashboard.change!!, 1e-9)
        assertAmount("20", dashboard.average)
        assertEquals(listOf("c", "b", "a"), dashboard.largest.map { it.id })
    }

    @Test fun pastPeriodsCompareAsTheyAre() {
        val dashboard = insights(*week).dashboard(week("2025-02-02"), incomeTracking = true)
        assertNull(dashboard.projection)
        assertTrue(dashboard.recurring.isEmpty())
        assertNull(dashboard.changePercent)
    }

    @Test fun recurringChargesAreDueNext() {
        val charge = insights(*week).recurring().single()
        assertEquals(day("2025-02-13"), charge.next)
        assertEquals("In 2 days", charge.due(day("2025-02-11")))
        assertEquals("Tomorrow", charge.due(day("2025-02-12")))
        assertEquals("Today", charge.due(day("2025-02-13")))
        assertEquals("In 2 Tagen", charge.due(day("2025-02-11"), Locale.GERMAN))
        assertEquals("Morgen", charge.due(day("2025-02-12"), Locale.GERMAN))
        assertEquals("13 Feb", charge.due(day("2025-01-01"), us))
        assertAmount("15", charge.monthly)
        assertAmount("30", charge.total(day("2025-02-01"), day("2025-03-14")))

        val weekly = charge.copy(transaction = charge.transaction.copy(repeat = Repeat(RepeatUnit.Week, 2)))
        assertEquals(32.6116, weekly.monthly.toDouble(), 1e-4)
    }

    @Test fun cashFlowComparesWholePeriodsOnceTrackingCoversThem() {
        val cashFlow = insights(*week).cashFlow(week("2025-02-09"), 6, us)
        assertTrue(cashFlow.usesPeriods)
        assertEquals(listOf("5 Jan", "12 Jan", "19 Jan", "26 Jan", "2 Feb", "9 Feb"), cashFlow.points.map { it.label })
        assertAmount("250", cashFlow.income)
        assertAmount("60", cashFlow.spent)
        assertAmount("100", cashFlow.points[4].spent)
        assertEquals(listOf(false, false, false, false, false, true), cashFlow.points.map { it.inPeriod })

        val dashboard = insights(*week).dashboard(week("2025-02-09"), incomeTracking = true)
        assertTrue(dashboard.showsCashFlow)
        assertAmount("190", dashboard.net)
        assertFalse(insights(*week).dashboard(week("2025-02-09"), incomeTracking = false).showsCashFlow)
    }

    @Test fun cashFlowStepsDownToDaysForANewWeek() {
        val cashFlow = insights(tx("a", "10", "2025-02-10T08:00"), tx("p", "5", "2025-02-11T08:00", income = true)).cashFlow(week("2025-02-09"), 6, us)
        assertFalse(cashFlow.usesPeriods)
        assertEquals(listOf("Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"), cashFlow.points.map { it.label })
        assertAmount("10", cashFlow.points[1].spent)
        assertAmount("5", cashFlow.points[2].income)
    }

    @Test fun barsAndCategoriesHaveDetails() {
        val insights = insights(*week)
        val period = week("2025-02-09")
        val bar = insights.bucketDetail(period, day("2025-02-11"))
        assertAmount("30", bar.total.value)
        assertEquals(1.5, bar.ratio, 1e-9)
        assertEquals(listOf("c"), bar.transactions.map { it.id })

        val food = insights.categoryDetail(period, CategorySlice("food", false))
        assertAmount("40", food.total.value)
        assertEquals(67, food.percent)
        assertEquals(listOf("c", "a"), food.transactions.map { it.id })
        // Last week's food up to the same point (Sunday to Tuesday evening) was 100.
        assertEquals(-60, food.change)
    }

    @Test fun stepsBackOnlyToTheFirstTransaction() {
        val state = insightsState(week.toList(), emptyList(), InsightsOptions(), 0, null, now, zone)
        assertTrue(state.canStepBack)
        assertFalse(state.canStepForward)
        assertEquals(day("2025-01-12"), state.insights!!.earliestStart(InsightsTimeFrame.Week))
        val earliest = insightsState(week.toList(), emptyList(), InsightsOptions(), -4, null, now, zone)
        assertFalse(earliest.canStepBack)
        assertTrue(earliest.canStepForward)
        assertNull(insightsState(emptyList(), emptyList(), InsightsOptions(), 0, null, now, zone).dashboard)
    }

    @Test fun formatsLikeIos() {
        val formatter = InsightsFormatter("USD", showCents = true, us)
        assertEquals("$1,234.50", formatter.string(BigDecimal("1234.5")))
        assertEquals("$12,345", formatter.string(BigDecimal("12345.4")))
        assertEquals("$1,235", formatter.rounded(BigDecimal("1234.5")))
        assertEquals("$42", formatter.compact(BigDecimal("41.6")))
        assertEquals("$1.2k", formatter.compact(BigDecimal("1234")))
        assertEquals("$12k", formatter.compact(BigDecimal("12345")))
        assertEquals("¥1,200", InsightsFormatter("JPY", showCents = true, us).string(BigDecimal("1200")))
        assertEquals("$3", InsightsFormatter("USD", showCents = false, us).string(BigDecimal("3.20")))
    }
}
