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

    @Test fun monthsCanStartOnTheirLastDay() {
        val lastDay = PeriodSettings(firstDayOfMonth = LAST_DAY_OF_MONTH)
        assertEquals(Period(day("2025-01-31"), day("2025-02-28")), Periods.containing(day("2025-02-10"), TimeFrame.Month, lastDay))
        assertEquals(Period(day("2025-02-28"), day("2025-03-31")), Periods.containing(day("2025-02-28"), TimeFrame.Month, lastDay))
        assertEquals(Period(day("2024-02-29"), day("2024-03-31")), Periods.containing(day("2024-03-15"), TimeFrame.Month, lastDay))
        assertEquals(Period(day("2025-03-31"), day("2025-04-30")), Periods.containing(day("2025-04-29"), TimeFrame.Month, lastDay))
    }

    @Test fun shiftingKeepsTheLastDay() {
        val lastDay = PeriodSettings(firstDayOfMonth = LAST_DAY_OF_MONTH)
        val february = Periods.containing(day("2025-03-10"), TimeFrame.Month, lastDay)
        assertEquals(Period(day("2025-02-28"), day("2025-03-31")), february)
        assertEquals(Period(day("2025-03-31"), day("2025-04-30")), Periods.shifted(february, TimeFrame.Month, 1))
        assertEquals(Period(day("2025-01-31"), day("2025-02-28")), Periods.shifted(february, TimeFrame.Month, -1))
        assertEquals(Period(day("2024-02-29"), day("2024-03-31")), Periods.shifted(february, TimeFrame.Month, -12))

        // On the 28th, a period starting on 28 February stays on the 28th.
        val the28th = Periods.containing(day("2025-03-10"), TimeFrame.Month, PeriodSettings(firstDayOfMonth = 28))
        assertEquals(Period(day("2025-03-28"), day("2025-04-28")), Periods.shifted(the28th, TimeFrame.Month, 1))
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
