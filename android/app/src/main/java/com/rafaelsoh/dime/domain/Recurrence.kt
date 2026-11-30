package com.rafaelsoh.dime.domain

import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime

/** How a transaction repeats (Transaction.recurringType). */
enum class RecurringType(val raw: Int) {
    None(0), Daily(1), Weekly(2), Monthly(3);

    companion object {
        fun fromRaw(raw: Int) = entries.firstOrNull { it.raw == raw } ?: None
    }
}

object Recurrence {
    /**
     * The occurrence after [date] (iOS `Transaction.recurrenceDate(after:)`). Records from older app
     * versions can have a coefficient of 0, which would never advance, so it's at least 1.
     */
    fun next(after: ZonedDateTime, type: RecurringType, coefficient: Int): ZonedDateTime? {
        val interval = maxOf(1, coefficient).toLong()
        return when (type) {
            RecurringType.Daily -> after.plusDays(interval)
            RecurringType.Weekly -> after.plusDays(interval * 7)
            RecurringType.Monthly -> after.plusMonths(interval)
            RecurringType.None -> null
        }
    }

    /**
     * The occurrences due by the end of [today], starting from the one after [lastDay]
     * (iOS `DataController.updateRecurringTransaction`). The last one carries the recurrence on.
     */
    fun dueOccurrences(
        lastDay: ZonedDateTime,
        type: RecurringType,
        coefficient: Int,
        today: LocalDate,
        zone: ZoneId,
    ): List<ZonedDateTime> {
        val startOfTomorrow = today.plusDays(1).atStartOfDay(zone)
        val result = mutableListOf<ZonedDateTime>()
        var occurrence = next(lastDay, type, coefficient) ?: return result
        while (occurrence.isBefore(startOfTomorrow)) {
            result += occurrence
            occurrence = next(occurrence, type, coefficient) ?: break
        }
        return result
    }
}
