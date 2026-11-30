package com.rafaelsoh.dime.domain

import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDate

class PeriodsTest {
    private fun day(text: String) = LocalDate.parse(text)

    @Test fun weeksStartOnTheChosenDay() {
        // 2025-01-15 is a Wednesday.
        assertEquals(Period(day("2025-01-12"), day("2025-01-19")), Periods.containing(day("2025-01-15"), TimeFrame.Week, PeriodSettings(firstWeekday = 1)))
        assertEquals(Period(day("2025-01-13"), day("2025-01-20")), Periods.containing(day("2025-01-15"), TimeFrame.Week, PeriodSettings(firstWeekday = 2)))
        assertEquals(Period(day("2025-01-11"), day("2025-01-18")), Periods.containing(day("2025-01-15"), TimeFrame.Week, PeriodSettings(firstWeekday = 7)))
    }

    @Test fun monthsStartOnTheChosenDay() {
        val payday = PeriodSettings(firstDayOfMonth = 25)
        assertEquals(Period(day("2024-12-25"), day("2025-01-25")), Periods.containing(day("2025-01-10"), TimeFrame.Month, payday))
        assertEquals(Period(day("2025-01-25"), day("2025-02-25")), Periods.containing(day("2025-01-25"), TimeFrame.Month, payday))
        assertEquals(Period(day("2025-02-01"), day("2025-03-01")), Periods.containing(day("2025-02-28"), TimeFrame.Month))
    }

    @Test fun daysAndYears() {
        assertEquals(Period(day("2025-03-01"), day("2025-03-02")), Periods.containing(day("2025-03-01"), TimeFrame.Day))
        assertEquals(Period(day("2024-01-01"), day("2025-01-01")), Periods.containing(day("2024-07-04"), TimeFrame.Year))
    }

    @Test fun shifting() {
        val january = Periods.containing(day("2025-01-10"), TimeFrame.Month)
        assertEquals(Period(day("2024-12-01"), day("2025-01-01")), Periods.shifted(january, TimeFrame.Month, -1))
        assertEquals(true, day("2025-01-31") in january)
        assertEquals(false, day("2025-02-01") in january)
    }
}
