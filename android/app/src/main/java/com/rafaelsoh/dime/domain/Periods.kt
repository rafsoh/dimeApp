package com.rafaelsoh.dime.domain

import java.time.DayOfWeek
import java.time.LocalDate
import java.time.YearMonth
import java.time.format.DateTimeFormatter
import java.time.temporal.TemporalAdjusters
import java.util.Locale

enum class TimeFrame { Day, Week, Month, Year }

/** Days from [start] up to, not including, [end]. */
data class Period(val start: LocalDate, val end: LocalDate) {
    operator fun contains(day: LocalDate) = !day.isBefore(start) && day.isBefore(end)
}

/** The period stepper's date label. */
fun Period.title(frame: TimeFrame, locale: Locale = Locale.getDefault()): String = when (frame) {
    TimeFrame.Day -> DateTimeFormatter.ofPattern("d MMM yyyy", locale).format(start)
    TimeFrame.Week -> {
        val format = DateTimeFormatter.ofPattern("d MMM", locale)
        val last = end.minusDays(1)
        val first = if (start.month == last.month) start.dayOfMonth.toString() else format.format(start)
        "$first – ${format.format(last)}"
    }
    TimeFrame.Month -> {
        if (start.dayOfMonth == 1) DateTimeFormatter.ofPattern("MMMM yyyy", locale).format(start)
        else {
            val format = DateTimeFormatter.ofPattern("d MMM", locale)
            "${format.format(start)} – ${format.format(end.minusDays(1))}"
        }
    }
    TimeFrame.Year -> start.year.toString()
}

/** The user's Settings > Week & Month Start. */
data class PeriodSettings(
    /** iOS `firstWeekday`: 1 Sunday … 7 Saturday. */
    val firstWeekday: Int = 1,
    /** iOS `firstDayOfMonth`: 1…28, or [LAST_DAY_OF_MONTH], the day each "month" starts on. */
    val firstDayOfMonth: Int = 1,
) {
    val weekStart: DayOfWeek get() = DayOfWeek.SUNDAY.plus((firstWeekday - 1).toLong().coerceIn(0, 6))
}

/** iOS `lastDayOfMonthStartDay`: the start-of-month setting for months that start on their last day. A month too short
 * for the day a setting asks for starts on its last day, so 31 is the last day of every month. */
const val LAST_DAY_OF_MONTH = 31

object Periods {
    /** Day [startDay] of [month], or its last day when it has fewer. */
    private fun monthStart(month: YearMonth, startDay: Int): LocalDate = month.atDay(startDay.coerceIn(1, month.lengthOfMonth()))

    /** The day, week, month or year that contains [day]. */
    fun containing(day: LocalDate, frame: TimeFrame, settings: PeriodSettings = PeriodSettings()): Period = when (frame) {
        TimeFrame.Day -> Period(day, day.plusDays(1))
        TimeFrame.Week -> day.with(TemporalAdjusters.previousOrSame(settings.weekStart)).let { Period(it, it.plusWeeks(1)) }
        TimeFrame.Month -> {
            val startDay = settings.firstDayOfMonth.takeIf { it in 1..LAST_DAY_OF_MONTH } ?: 1
            val month = YearMonth.from(day)
            val thisMonth = monthStart(month, startDay)
            val start = if (day < thisMonth) monthStart(month.minusMonths(1), startDay) else thisMonth
            Period(start, monthStart(YearMonth.from(start).plusMonths(1), startDay))
        }
        TimeFrame.Year -> day.withDayOfYear(1).let { Period(it, it.plusYears(1)) }
    }

    /** The period [count] periods after [period] (before, when negative). */
    fun shifted(period: Period, frame: TimeFrame, count: Long): Period = when (frame) {
        TimeFrame.Day -> Period(period.start.plusDays(count), period.end.plusDays(count))
        TimeFrame.Week -> Period(period.start.plusWeeks(count), period.end.plusWeeks(count))
        TimeFrame.Month -> {
            // Adding months to the dates would lose a day some months don't have: under the last-day setting the
            // period after 31 Jan – 28 Feb is 28 Feb – 31 Mar, not 28 Feb – 28 Mar. A start on its month's last day
            // keeps to the end's day when that's later.
            val start = period.start
            val anchor = if (start.dayOfMonth == start.lengthOfMonth()) maxOf(start.dayOfMonth, period.end.dayOfMonth) else start.dayOfMonth
            val month = YearMonth.from(start).plusMonths(count)
            Period(monthStart(month, anchor), monthStart(month.plusMonths(1), anchor))
        }
        TimeFrame.Year -> Period(period.start.plusYears(count), period.end.plusYears(count))
    }
}
