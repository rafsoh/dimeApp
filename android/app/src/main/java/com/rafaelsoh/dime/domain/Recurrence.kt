package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import java.time.LocalDate

object Recurrence {
    /** The occurrence after [day] (iOS `Transaction.recurrenceDate(after:)`). Month ends clamp, as on iOS. */
    fun next(day: LocalDate, repeat: Repeat): LocalDate = when (repeat.unit) {
        RepeatUnit.Day -> day.plusDays(repeat.every.toLong())
        RepeatUnit.Week -> day.plusWeeks(repeat.every.toLong())
        RepeatUnit.Month -> day.plusMonths(repeat.every.toLong())
    }

    /** The occurrences after [lastDay] that are due by [today], oldest first. */
    fun due(lastDay: LocalDate, repeat: Repeat, today: LocalDate): List<LocalDate> =
        generateSequence(next(lastDay, repeat)) { next(it, repeat) }
            .takeWhile { !it.isAfter(today) }
            .toList()
}
