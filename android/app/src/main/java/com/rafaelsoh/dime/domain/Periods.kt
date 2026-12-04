package com.rafaelsoh.dime.domain

import java.time.DayOfWeek
import java.time.LocalDate
import java.time.temporal.TemporalAdjusters

enum class TimeFrame { Day, Week, Month, Year }

/** Days from [start] up to, not including, [end]. */
data class Period(val start: LocalDate, val end: LocalDate) {
    operator fun contains(day: LocalDate) = !day.isBefore(start) && day.isBefore(end)
}

/** The user's Settings > Week & Month Start. */
data class PeriodSettings(
    /** iOS `firstWeekday`: 1 Sunday … 7 Saturday. */
    val firstWeekday: Int = 1,
    /** iOS `firstDayOfMonth`: 1…28, the day each "month" starts on. */
    val firstDayOfMonth: Int = 1,
) {
    val weekStart: DayOfWeek get() = DayOfWeek.SUNDAY.plus((firstWeekday - 1).toLong().coerceIn(0, 6))
}

object Periods {
    /** The day, week, month or year that contains [day]. */
    fun containing(day: LocalDate, frame: TimeFrame, settings: PeriodSettings = PeriodSettings()): Period = when (frame) {
        TimeFrame.Day -> Period(day, day.plusDays(1))
        TimeFrame.Week -> day.with(TemporalAdjusters.previousOrSame(settings.weekStart)).let { Period(it, it.plusWeeks(1)) }
        TimeFrame.Month -> {
            val startDay = settings.firstDayOfMonth.coerceIn(1, 28)
            val thisMonth = day.withDayOfMonth(startDay)
            val start = if (day.dayOfMonth >= startDay) thisMonth else thisMonth.minusMonths(1)
            Period(start, start.plusMonths(1))
        }
        TimeFrame.Year -> day.withDayOfYear(1).let { Period(it, it.plusYears(1)) }
    }

    /** The period [count] periods after [period] (before, when negative). */
    fun shifted(period: Period, frame: TimeFrame, count: Long): Period = when (frame) {
        TimeFrame.Day -> Period(period.start.plusDays(count), period.end.plusDays(count))
        TimeFrame.Week -> Period(period.start.plusWeeks(count), period.end.plusWeeks(count))
        TimeFrame.Month -> Period(period.start.plusMonths(count), period.end.plusMonths(count))
        TimeFrame.Year -> Period(period.start.plusYears(count), period.end.plusYears(count))
    }
}
