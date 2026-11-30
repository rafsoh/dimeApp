package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDate

class RecurrenceTest {
    private fun day(text: String) = LocalDate.parse(text)

    @Test
    fun advancesByTheInterval() {
        assertEquals(day("2025-01-02"), Recurrence.next(day("2025-01-01"), Repeat(RepeatUnit.Day, 1)))
        assertEquals(day("2025-01-15"), Recurrence.next(day("2025-01-01"), Repeat(RepeatUnit.Week, 2)))
        // Month ends clamp, as Calendar.date(byAdding: .month) does.
        assertEquals(day("2025-02-28"), Recurrence.next(day("2025-01-31"), Repeat(RepeatUnit.Month, 1)))
    }

    @Test(expected = IllegalArgumentException::class)
    fun aRepeatThatNeverAdvancesIsRefused() {
        Repeat(RepeatUnit.Day, 0)
    }

    @Test
    fun everyOccurrenceDueByTodayIsLogged() {
        val due = Recurrence.due(day("2025-01-01"), Repeat(RepeatUnit.Day, 1), today = day("2025-01-04"))
        assertEquals(listOf(day("2025-01-02"), day("2025-01-03"), day("2025-01-04")), due)
    }

    @Test
    fun nothingIsDueBeforeTheNextOccurrence() {
        assertEquals(emptyList<LocalDate>(), Recurrence.due(day("2025-01-01"), Repeat(RepeatUnit.Month, 1), day("2025-01-31")))
    }
}
