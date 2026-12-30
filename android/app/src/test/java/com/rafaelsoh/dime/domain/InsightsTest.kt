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
        assertEquals("Feb", InsightsPeriod(InsightsTimeFrame.Month, day("2025-01-20"), day("2025-02-20")).name(us))
    }

    @Test fun currentPeriodsFollowTheWeekAndMonthStart() {
        val insights = insights(settings = PeriodSettings(firstWeekday = 2, firstDayOfMonth = 15))
        assertEquals(day("2025-02-10"), insights.currentPeriod(InsightsTimeFrame.Week).start)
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
        val buckets = dashboard.spent.bars
        assertEquals(7, buckets.size)
        assertEquals(listOf(5, 0, 10, 0, 0, 0, 0), buckets.map { it.value.toInt() })
        assertEquals(listOf(false, false, true, false, false, false, false), buckets.map { it.isCurrent })
        assertEquals(listOf(false, false, false, true, true, true, true), buckets.map { it.isFuture })
        assertAmount("15", dashboard.spent.total.value)
        assertEquals(listOf("S", "M", "T", "W", "T", "F", "S"), insights.currentPeriod(InsightsTimeFrame.Week).bars(List(7) { BigDecimal.ZERO }, insights.today, us).map { it.label })
    }

    @Test fun monthsHaveABarAWeekAndYearsABarAMonth() {
        val insights = insights(tx("a", "5", "2025-01-03T08:00"), tx("b", "6", "2025-02-03T08:00"))
        val february = insights.currentPeriod(InsightsTimeFrame.Month)
        assertEquals(listOf("1–7", "8–14", "15–21", "22–28"), insights.bars(february, emptyList()).map { it.label })
        assertEquals("29–31", february.shifted(-1).bars(List(31) { BigDecimal.ONE }, insights.today, us).last().label)
        assertTrue(february.showsBarValues)

        val year = insights.dashboard(insights.currentPeriod(InsightsTimeFrame.Year), incomeTracking = false).spent.bars
        assertEquals(12, year.size)
        assertAmount("5", year[0].value)
        assertAmount("6", year[1].value)
        assertTrue(year[1].isCurrent)
        assertEquals("J", year[0].label)
        assertEquals("January", year[0].spoken)
    }

    @Test fun quartersAreCalendarQuartersOfThirteenWeeks() {
        val quarter = InsightsPeriod.containing(day("2026-08-15"), InsightsTimeFrame.Quarter, PeriodSettings(firstDayOfMonth = 15))
        assertEquals(day("2026-07-01"), quarter.start)
        assertEquals(day("2026-10-01"), quarter.end)
        assertEquals(day("2026-04-01"), quarter.shifted(-1).start)
        assertTrue(quarter.comparesWithPrevious)
        assertEquals("Q3", quarter.name(us))
        assertEquals("Jul – Sep 2026", quarter.title(us))
        // 92 days: twelve weeks, then the last one takes the day left over.
        assertEquals(92, quarter.dataDates.size)
        val bars = quarter.barRanges(quarter.dataDates)
        assertEquals(13, bars.size)
        assertEquals(8, bars.last().count())
        assertEquals(listOf("Jul", "Aug", "Sep"), quarter.bars(List(92) { BigDecimal.ONE }, day("2026-08-15"), us).map { it.label }.filter { it.isNotEmpty() })

        // January to March 2026 is 90 days: the thirteenth week is six days long.
        val first = quarter.shifted(-2)
        assertEquals(listOf(13, 6), first.barRanges(first.dataDates).let { listOf(it.size, it.last().count()) })
        assertAmount("90", first.bars(List(90) { BigDecimal.ONE }, day("2026-08-15"), us).fold(BigDecimal.ZERO) { sum, it -> sum + it.value })
    }

    @Test fun customRangeBarsGrowWithItsLength() {
        fun custom(from: String, to: String) = InsightsPeriod.custom(day(from)..day(to), day("2026-12-31"))
        val fortnight = custom("2026-03-01", "2026-03-14")
        assertEquals(14, fortnight.dayCount)
        assertEquals(BarUnit.Day, fortnight.barUnit)
        assertFalse(fortnight.comparesWithPrevious)
        assertEquals("1 Mar – 14 Mar 2026", fortnight.title(us))

        val twoMonths = custom("2026-03-01", "2026-04-29")
        assertEquals(BarUnit.Week, twoMonths.barUnit)
        assertEquals(9, twoMonths.barRanges(twoMonths.dataDates).size)

        val year = custom("2025-06-10", "2026-06-09")
        assertEquals(BarUnit.Month, year.barUnit)
        assertTrue(year.countsMonths)
        // June 2025 from the 10th, then a month at a time to June 2026.
        assertEquals(13, year.dataDates.size)
        assertEquals(day("2025-06-10"), year.dataDates.first())

        val years = custom("2023-06-01", "2026-05-31")
        assertEquals(BarUnit.Year, years.barUnit)
        assertEquals(4, years.barRanges(years.dataDates).size)
        assertAmount("120", years.barAverage(BigDecimal.TEN))
        // Never past today.
        assertEquals(day("2026-03-11"), InsightsPeriod.custom(day("2026-03-01")..day("2026-03-20"), day("2026-03-10")).end)
    }

    @Test fun aYearsBarsAreTheUsersMonths() {
        fun year(startDay: Int) = InsightsPeriod.containing(day("2025-06-01"), InsightsTimeFrame.Year, PeriodSettings(firstDayOfMonth = startDay))
        assertEquals((1..12).map { LocalDate.of(2025, it, 1) }, year(1).dataDates)

        // On the last day, 31 Jan – 27 Feb is February. The year keeps its own first and last days.
        val lastDay = year(LAST_DAY_OF_MONTH).dataDates
        assertEquals(listOf("2025-01-01", "2025-01-31", "2025-02-28", "2025-03-31").map(::day), lastDay.take(4))
        assertEquals(day("2025-11-30"), lastDay[11])
        assertEquals(listOf(0, 1, 11), listOf("2025-01-30", "2025-01-31", "2025-12-31").map { lastDay.indexAt(day(it)) })
        assertEquals("February 2025", year(LAST_DAY_OF_MONTH).barTitle(day("2025-01-31"), us))

        assertEquals(listOf(day("2025-01-01"), day("2025-02-10")), year(10).dataDates.take(2))
        assertEquals(day("2025-12-10"), year(10).dataDates[11])
    }

    /** As iOS's `testMarchComparisonEndsBeforeAnyMarchTransactions`. */
    @Test fun aLongerMonthComparesWithNoMoreThanTheLastOne() {
        val march = InsightsPeriod(InsightsTimeFrame.Month, day("2026-03-01"), day("2026-04-01"))
        assertEquals(LocalDateTime.parse("2026-03-01T00:00"), march.previousComparisonEnd(LocalDateTime.parse("2026-03-31T12:00")))
        assertEquals(LocalDateTime.parse("2026-02-10T12:00"), march.previousComparisonEnd(LocalDateTime.parse("2026-03-10T12:00")))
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
        // 60 spent, 15 due on the 13th, and the everyday rate over the 4 days left and the last hour of today. Last
        // week's 100 is a one-off, so it counts as 30 in the 27 days before; they weigh as much as 13.5 days.
        val expected = 60 + 15 + (30.0 / 27 * 13.5 + 60) / (13.5 + 2 + 15 / 16.0) * (4 + 1 / 16.0)
        assertEquals(expected, dashboard.spent.projection!!.toDouble(), 1e-6)
        assertEquals(expected / 100 - 1, dashboard.spent.change!!, 1e-6)
        assertAmount("20", dashboard.spent.average)
        assertEquals(listOf("c", "b", "a"), dashboard.spent.largest.map { it.id })
    }

    private fun everyday() = (1L..180).map { SpendingForecast.Expense(day("2025-06-01").minusDays(it), 10.0, "food") }

    private fun more(expenses: List<SpendingForecast.Expense>, history: List<SpendingForecast.Expense>) = SpendingForecast.more(
        expenses, history, day("2025-06-01"), day("2025-07-01"), day("2024-01-01"), LocalDateTime.parse("2025-06-10T15:00"),
    )

    @Test fun oneOffsArentRepeated() {
        val expenses = List(5) { SpendingForecast.Expense(day("2025-06-01"), 20.0, "food") }
        val laptop = SpendingForecast.Expense(day("2025-06-04"), 1000.0, "laptop")
        assertEquals(120 / 9.5 * 20.5, more(expenses + laptop, emptyList())!!, 1e-6)
    }

    @Test fun rentTypedInEveryMonthIsExpectedAgain() {
        val soFar = List(10) { SpendingForecast.Expense(day("2025-06-01"), 10.0, "food") }
        val rent = listOf("2025-03-26", "2025-04-26", "2025-05-26").map { SpendingForecast.Expense(day(it), 1500.0, "Rent") }
        val rate = (1890.0 / 180 * 14 + 100) / 23.5
        assertEquals(rate * 20.5 + 1500, more(soFar, everyday() + rent)!!, 1e-6)
        assertTrue(more(soFar, everyday() + rent.take(2))!! < 500)
    }

    @Test fun pastPeriodsCompareAsTheyAre() {
        val dashboard = insights(*week).dashboard(week("2025-02-02"), incomeTracking = true)
        assertNull(dashboard.spent.projection)
        assertTrue(dashboard.recurring.isEmpty())
        assertNull(dashboard.spent.change)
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
        assertEquals("$1.2K", formatter.compact(BigDecimal("1234")))
        assertEquals("$12K", formatter.compact(BigDecimal("12345")))
        assertEquals(listOf("456", "1.23K", "12.3K"), listOf("456", "1234", "12345").map { formatter.bar(BigDecimal(it)) })
        assertEquals("¥1,200", InsightsFormatter("JPY", showCents = true, us).string(BigDecimal("1200")))
        assertEquals("$3", InsightsFormatter("USD", showCents = false, us).string(BigDecimal("3.20")))
    }
}
