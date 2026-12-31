package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import java.time.LocalDate

object Recurrence {
    /**
     * The occurrence after [day], or null past the repeat's end (iOS `Transaction.recurrenceDate(after:)`). Month ends
     * clamp, as on iOS.
     */
    fun next(day: LocalDate, repeat: Repeat): LocalDate? = advance(day, repeat).takeUnless { repeat.until != null && it > repeat.until }

    private fun advance(day: LocalDate, repeat: Repeat): LocalDate = when (repeat.unit) {
        RepeatUnit.Day -> day.plusDays(repeat.every.toLong())
        RepeatUnit.Week -> day.plusWeeks(repeat.every.toLong())
        RepeatUnit.Month -> day.plusMonths(repeat.every.toLong()).let { it.withDayOfMonth(minOf(monthDay(day, repeat), it.lengthOfMonth())) }
    }

    /** The day of the month to keep to: the stored one while [day] is where it falls that month, otherwise [day]'s own. */
    private fun monthDay(day: LocalDate, repeat: Repeat): Int =
        repeat.monthDay?.takeIf { minOf(it, day.lengthOfMonth()) == day.dayOfMonth } ?: day.dayOfMonth

    /** [repeat], keeping the day of the month [day] is on when shorter months will cut it. */
    private fun anchored(day: LocalDate, repeat: Repeat): Repeat =
        if (repeat.unit != RepeatUnit.Month) repeat.copy(monthDay = null) else repeat.copy(monthDay = monthDay(day, repeat).takeIf { it > 28 })

    /** What the payment on [day] repeats with, when the one it follows was on [from]: null for the last one. */
    fun carriedTo(day: LocalDate, from: LocalDate, repeat: Repeat): Repeat? = anchored(from, repeat).takeIf { next(day, it) != null }

    /** Every occurrence after [day], without end unless the repeat has one. */
    fun after(day: LocalDate, repeat: Repeat): Sequence<LocalDate> = anchored(day, repeat).let { kept -> generateSequence(next(day, kept)) { next(it, kept) } }

    /** The occurrences after [lastDay] that are due by [today], oldest first. */
    fun due(lastDay: LocalDate, repeat: Repeat, today: LocalDate): List<LocalDate> =
        after(lastDay, repeat).takeWhile { !it.isAfter(today) }.toList()
}
