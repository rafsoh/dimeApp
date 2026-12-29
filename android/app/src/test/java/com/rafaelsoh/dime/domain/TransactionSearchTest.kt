package com.rafaelsoh.dime.domain

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate
import java.util.Locale

class TransactionSearchTest {
    // A Tuesday, in a week that starts on Monday.
    private val today = LocalDate.of(2025, 2, 11)
    private val monday = PeriodSettings(firstWeekday = 2)

    private fun parse(text: String, settings: PeriodSettings = monday, locale: Locale = Locale.US) = TransactionSearch(today, settings, locale).parse(text)
    private fun day(year: Int, month: Int, day: Int) = LocalDate.of(year, month, day).let { Period(it, it.plusDays(1)) }
    private fun days(from: String, to: String) = Period(LocalDate.parse(from), LocalDate.parse(to))
    private fun assertDates(expected: Period?, text: String, locale: Locale = Locale.US) = assertEquals(text, SearchDates(expected), parse(text, locale = locale))

    @Test fun wholeDates() {
        for (text in listOf("2024-03-05", "3/5/2024", "3/5/24", "5 March 2024", "5th of March 2024", "Mar 5, 2024", "march 5th 2024")) assertDates(day(2024, 3, 5), text)
        assertDates(day(2024, 3, 5), "5/3/2024", Locale.UK)
        assertDates(day(2024, 3, 5), "5.3.24", Locale.GERMANY)
        assertDates(null, "1969-01-01")
        assertDates(null, "99999999999")
    }

    @Test fun daysWithoutAYearAreTheLatest() {
        assertDates(day(2025, 2, 3), "Feb 3")
        assertDates(day(2024, 3, 3), "3 march")
    }

    @Test fun monthsAndYears() {
        val march = days("2024-03-01", "2024-04-01")
        for (text in listOf("March 2024", "2024 march", "3/2024", "2024/03", "in March of 2024", "march", "last march")) assertDates(march, text)
        assertDates(days("2025-03-01", "2025-04-01"), "next march")
        assertDates(days("2025-03-01", "2025-04-01"), "this march")
        assertDates(days("2024-09-01", "2024-10-01"), "sept")
        assertDates(days("2023-01-01", "2024-01-01"), "2023")
        assertDates(null, "2023.50")
    }

    @Test fun relativeDates() {
        assertDates(day(2025, 2, 11), "Today")
        assertDates(day(2025, 2, 10), "a day ago")
        assertDates(day(2025, 2, 1), "10 days ago")
        assertDates(days("2025-02-05", "2025-02-12"), "last 7 days")
        assertDates(days("2025-02-03", "2025-02-10"), "last week")
        assertDates(days("2025-01-27", "2025-02-03"), "2 weeks ago")
        assertDates(days("2025-02-15", "2025-02-17"), "this weekend")
        assertDates(days("2025-02-08", "2025-02-10"), "last weekend")
        assertDates(days("2024-01-01", "2025-01-01"), "last year")
        assertDates(days("2025-01-01", "2025-02-01"), "last month")
    }

    @Test fun weekdays() {
        assertDates(day(2025, 2, 14), "friday")
        assertDates(day(2025, 2, 7), "last fri")
        assertDates(day(2025, 2, 14), "next friday")
        assertDates(day(2025, 2, 18), "next tuesday")
    }

    @Test fun followsTheStartOfWeekAndMonth() {
        assertEquals(days("2025-02-09", "2025-02-16"), parse("this week", PeriodSettings(firstWeekday = 1)).period)
        assertEquals(days("2025-01-25", "2025-02-25"), parse("this month", PeriodSettings(firstDayOfMonth = 25)).period)
        assertEquals(days("2024-12-31", "2025-01-31"), parse("last month", PeriodSettings(firstDayOfMonth = LAST_DAY_OF_MONTH)).period)
    }

    @Test fun otherLanguages() {
        assertDates(days("2025-02-03", "2025-02-10"), "La semaine dernière")
        assertDates(day(2025, 2, 11), "aujourd’hui")
        assertDates(day(2025, 2, 10), "вчера")
        assertDates(days("2024-08-01", "2024-09-01"), "août 2024")
        assertDates(days("2024-12-01", "2025-01-01"), "Dezember", Locale.GERMANY)
    }

    @Test fun ranges() {
        assertDates(days("2024-03-01", "2024-06-01"), "march to may")
        assertDates(days("2025-02-03", "2025-02-17"), "this week - last week")
        assertEquals(SearchDates(null), parse("coffee to go"))
    }

    @Test fun otherWordsStay() {
        assertEquals(SearchDates(days("2025-02-03", "2025-02-10"), "coffee"), parse("coffee from last week"))
        assertEquals(SearchDates(days("2024-03-01", "2024-04-01"), "rent"), parse("Rent in March"))
        // Inside a word, a month's name is no date.
        assertEquals(SearchDates(null), parse("marching decor"))
    }

    @Test fun amounts() {
        fun amount(text: String, currency: String = "USD", locale: Locale = Locale.US) = searchedAmount(text, currency, locale)
        assertEquals(BigDecimal("1250.50"), amount("$1,250.50"))
        assertEquals(BigDecimal("16.80"), amount("-16.80"))
        assertEquals(BigDecimal("100"), amount("SGD 100", "SGD"))
        assertEquals(BigDecimal("12.5"), amount("12,5 €", "EUR", Locale.GERMANY))
        assertNull(amount("coffee"))
        assertNull(amount("12 eggs"))
        assertNull(amount(""))
    }
}
