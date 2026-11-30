package com.rafaelsoh.dime.domain

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.LocalDate
import java.time.ZoneId

class RecurrenceTest {
    private val zone = ZoneId.of("Asia/Singapore")
    private fun day(text: String) = LocalDate.parse(text).atStartOfDay(zone)

    @Test
    fun aCoefficientOfZeroStillAdvances() {
        assertEquals(day("2025-01-02"), Recurrence.next(day("2025-01-01"), RecurringType.Daily, 0))
    }

    @Test
    fun weeklyAndMonthlyIntervals() {
        assertEquals(day("2025-01-15"), Recurrence.next(day("2025-01-01"), RecurringType.Weekly, 2))
        // Month ends clamp, as Calendar.date(byAdding: .month) does.
        assertEquals(day("2025-02-28"), Recurrence.next(day("2025-01-31"), RecurringType.Monthly, 1))
        assertNull(Recurrence.next(day("2025-01-01"), RecurringType.None, 1))
    }

    @Test
    fun logsEveryOccurrenceDueByToday() {
        val due = Recurrence.dueOccurrences(day("2025-01-01"), RecurringType.Daily, 1, LocalDate.parse("2025-01-04"), zone)
        assertEquals(listOf(day("2025-01-02"), day("2025-01-03"), day("2025-01-04")), due)
    }

    @Test
    fun nothingIsDueBeforeTheNextOccurrence() {
        val due = Recurrence.dueOccurrences(day("2025-01-01"), RecurringType.Monthly, 1, LocalDate.parse("2025-01-20"), zone)
        assertEquals(emptyList<Any>(), due)
    }
}
