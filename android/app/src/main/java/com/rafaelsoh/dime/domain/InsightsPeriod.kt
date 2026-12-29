package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.t
import java.math.BigDecimal
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.YearMonth
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.time.temporal.WeekFields
import java.util.Locale

// The periods Insights shows and the bars its charts split them into (iOS `InsightsPeriod`).

/**
 * iOS `chartTimeFrame`, in the menu's order. [frame] is the shared time frame, which quarters and custom ranges don't
 * have. Custom isn't saved: Insights opens on the time frame picked before it.
 */
enum class InsightsTimeFrame(val raw: Int, val frame: TimeFrame?, val title: String) {
    Week(1, TimeFrame.Week, "week"),
    Month(2, TimeFrame.Month, "month"),
    Quarter(4, null, "quarter"),
    Year(3, TimeFrame.Year, "year"),
    Custom(5, null, "custom");

    companion object {
        fun fromRaw(raw: Int) = entries.firstOrNull { it.raw == raw && it != Custom } ?: Week
    }
}

/** What a bar of the chart is. */
enum class BarUnit { Day, Week, Month, Year }

/**
 * The week, month, quarter, year or custom range Insights shows: days from [start] up to, not including, [end].
 * [monthStartDay] is the day the user's months start on, which a year's bars follow.
 */
data class InsightsPeriod(val timeFrame: InsightsTimeFrame, val start: LocalDate, val end: LocalDate, val monthStartDay: Int = 1) {
    /** Quarters and custom ranges fold a short last week into the one before, and name their bars by month. */
    private val isFlexible get() = timeFrame == InsightsTimeFrame.Quarter || timeFrame == InsightsTimeFrame.Custom

    /** A custom range has no last one of its own, so it isn't compared with anything. */
    val comparesWithPrevious get() = timeFrame != InsightsTimeFrame.Custom

    val dayCount get() = maxOf(1, ChronoUnit.DAYS.between(start, end).toInt())

    operator fun contains(day: LocalDate) = !day.isBefore(start) && day.isBefore(end)

    /** The period [count] periods later, or earlier when negative. A custom range moves by its own length. */
    fun shifted(count: Int): InsightsPeriod = when (timeFrame) {
        InsightsTimeFrame.Quarter -> copy(start = start.plusMonths(3L * count), end = end.plusMonths(3L * count))
        InsightsTimeFrame.Custom -> copy(start = start.plusDays(dayCount.toLong() * count), end = end.plusDays(dayCount.toLong() * count))
        else -> Periods.shifted(Period(start, end), timeFrame.frame!!, count.toLong()).let { copy(start = it.start, end = it.end) }
    }

    /** Where the last period is compared up to: as far in as [now] is into this one, and never past its end. */
    fun previousComparisonEnd(now: LocalDateTime): LocalDateTime {
        val limit = start.atStartOfDay()
        if (now.toLocalDate() !in this) return limit
        val days = ChronoUnit.DAYS.between(start, now.toLocalDate())
        return minOf(limit, shifted(-1).start.plusDays(days).atTime(now.toLocalTime()))
    }

    // Names

    fun title(locale: Locale = Locale.getDefault()): String = when (timeFrame) {
        // "Oct – Dec 2026"
        InsightsTimeFrame.Quarter -> t("%@ – %@", pattern("MMM", locale).format(start), pattern("MMM yyyy", locale).format(end.minusDays(1)))
        InsightsTimeFrame.Custom -> {
            val last = end.minusDays(1)
            val endText = pattern("d MMM yyyy", locale).format(last)
            if (start == last) endText
            else t("%@ – %@", pattern(if (start.year == last.year) "d MMM" else "d MMM yyyy", locale).format(start), endText)
        }
        else -> Period(start, end).title(timeFrame.frame!!, locale)
    }

    /** The shortest name: "W48", "Nov", "Q4", "2025". A month that starts late is named after the month most of it falls in. */
    fun name(locale: Locale = Locale.getDefault()): String = when (timeFrame) {
        // Weeks are numbered as on iOS: the first has at least four days of the year.
        InsightsTimeFrame.Week -> t("W%lld", start.get(WeekFields.of(start.dayOfWeek, 4).weekOfWeekBasedYear()))
        InsightsTimeFrame.Month -> pattern("MMM", locale).format(if (start.dayOfMonth >= LATE_START) start.withDayOfMonth(1).plusMonths(1) else start)
        InsightsTimeFrame.Quarter -> pattern("QQQ", locale).format(start)
        InsightsTimeFrame.Year -> start.year.toString()
        InsightsTimeFrame.Custom -> title(locale)
    }

    // Bars

    /**
     * A week has a bar a day; a month and a quarter, a bar a week; a year, a bar a month. A custom range up to a month
     * has a bar a day; up to 26 weeks, a bar a week; up to two years, a bar a month; past that, a bar a year.
     */
    val barUnit: BarUnit
        get() = when (timeFrame) {
            InsightsTimeFrame.Week -> BarUnit.Day
            InsightsTimeFrame.Month, InsightsTimeFrame.Quarter -> BarUnit.Week
            InsightsTimeFrame.Year -> BarUnit.Month
            InsightsTimeFrame.Custom -> when {
                dayCount <= 31 -> BarUnit.Day
                dayCount <= 26 * 7 -> BarUnit.Week
                ChronoUnit.MONTHS.between(YearMonth.from(start), YearMonth.from(end.minusDays(1))) < 24 -> BarUnit.Month
                else -> BarUnit.Year
            }
        }

    /** Whether the chart's data comes in months rather than days: a year's, and a long custom range's. */
    val countsMonths get() = barUnit == BarUnit.Month || barUnit == BarUnit.Year

    /** Each bar adds up several of the data's days or months: a week's days, or a year's months. */
    val barsAreGroups get() = barUnit == BarUnit.Week || barUnit == BarUnit.Year

    /** Amounts in the bars, only where there are few enough for them to fit: a month's weeks, or a custom range of about six. */
    val showsBarValues
        get() = timeFrame == InsightsTimeFrame.Month || (timeFrame == InsightsTimeFrame.Custom && barUnit == BarUnit.Week && dayCount <= 6 * 7 + 3)

    /**
     * The start of each day or month the bars are made from. A year's are the user's months, each named after its
     * calendar month: under the last-day setting 1–30 Jan, 31 Jan – 27 Feb and so on, so the year keeps its own days.
     * A custom range counted in months starts part of the way into its first.
     */
    val dataDates: List<LocalDate>
        get() = when {
            timeFrame == InsightsTimeFrame.Year -> List(12) { index ->
                if (index == 0) return@List start
                val month = YearMonth.from(start).plusMonths(if (monthStartDay >= LATE_START) index - 1L else index.toLong())
                month.atDay(monthStartDay.coerceIn(1, month.lengthOfMonth()))
            }
            countsMonths -> generateSequence(start) { it.withDayOfMonth(1).plusMonths(1) }.takeWhile { it < end }.toList()
            else -> List(dayCount) { start.plusDays(it.toLong()) }
        }

    /** Which of the data's days or months each bar adds up. Weeks count from the period's first day. */
    fun barRanges(dates: List<LocalDate>): List<IntRange> = when (barUnit) {
        BarUnit.Day, BarUnit.Month -> dates.indices.map { it..it }
        BarUnit.Week -> {
            val weeks = dates.indices.chunked(7).map { it.first()..it.last() }
            // A last stub of three days or fewer joins the week before, so a quarter always has thirteen bars.
            if (isFlexible && weeks.size > 1 && weeks.last().count() <= 3) {
                weeks.dropLast(2) + listOf(weeks[weeks.size - 2].first..weeks.last().last)
            } else weeks
        }
        BarUnit.Year -> dates.indices.groupBy { dates[it].year }.values.map { it.first()..it.last() }
    }

    /** Where the bar starting on [bar] ends: the next bar's start, or the period's end. */
    fun barEnd(bar: LocalDate): LocalDate {
        val dates = dataDates
        return barRanges(dates).map { dates[it.first] }.firstOrNull { it > bar } ?: end
    }

    /** How many of a bar's days have gone by, or months for a bar of months, for comparing it with an average. */
    fun elapsed(bar: LocalDate, today: LocalDate): Int {
        val end = minOf(barEnd(bar), today.plusDays(1))
        return dataDates.count { it >= bar && it < end }.coerceAtLeast(1)
    }

    /** An average per day or month, as one per bar. */
    fun barAverage(average: BigDecimal): BigDecimal = when (barUnit) {
        BarUnit.Week -> average * BigDecimal(7)
        BarUnit.Year -> average * BigDecimal(12)
        BarUnit.Day, BarUnit.Month -> average
    }

    /** The bar's name: its day, its month or year, or else its first and last days, "1 – 7 Dec". */
    fun barTitle(bar: LocalDate, locale: Locale = Locale.getDefault()): String {
        if (barUnit == BarUnit.Day) return pattern("EEE d MMM", locale).format(bar)
        val monthYear = pattern("MMMM yyyy", locale)
        if (timeFrame == InsightsTimeFrame.Year) return monthYear.format(start.plusMonths(dataDates.indexOfLast { it <= bar }.coerceAtLeast(0).toLong()))
        val next = barEnd(bar)
        val last = next.minusDays(1)
        val isWholeMonths = bar.dayOfMonth == 1 && next.dayOfMonth == 1
        val days = pattern(if (bar.year == last.year) "d MMM" else "d MMM yyyy", locale)
        return when {
            isWholeMonths && YearMonth.from(bar) == YearMonth.from(last) -> monthYear.format(bar)
            isWholeMonths && bar.dayOfYear == 1 && next == bar.plusYears(1) -> bar.year.toString()
            bar == last -> days.format(bar)
            else -> t("%@ – %@", days.format(bar), days.format(last))
        }
    }

    /**
     * The chart's bars, from an amount for each of [dataDates]. Labels under the bars are short: "M" for a weekday,
     * "1–7" for a month's week, "N" for a month; weeks of a quarter are named by the month that starts in them, so it
     * reads "Oct", "Nov", "Dec" under its thirteen.
     */
    fun bars(values: List<BigDecimal>, today: LocalDate, locale: Locale = Locale.getDefault()): List<InsightsBucket> {
        val dates = dataDates
        val ranges = barRanges(dates)
        fun firstOfMonth(range: IntRange) = range.map { dates[it] }.firstOrNull { it.dayOfMonth == 1 }

        return ranges.mapIndexed { index, range ->
            val first = dates[range.first]
            val last = dates[range.last]
            val next = dates.getOrNull(range.last + 1) ?: end
            val label: String
            val spoken: String
            when (barUnit) {
                BarUnit.Day -> {
                    // Up to ten days there's room for every day's number, then every seventh.
                    label = when {
                        timeFrame == InsightsTimeFrame.Week -> pattern("EEEEE", locale).format(first)
                        dates.size <= 10 || index % 7 == 0 -> first.dayOfMonth.toString()
                        else -> ""
                    }
                    spoken = pattern("EEEE d MMMM", locale).format(first)
                }
                BarUnit.Week -> {
                    label = if (timeFrame == InsightsTimeFrame.Month) {
                        if (first == last) first.dayOfMonth.toString() else "${first.dayOfMonth}–${last.dayOfMonth}"
                    } else {
                        // The first bar is named after its month too, unless the next bar soon names the next one.
                        val leads = index == 0 && ranges.getOrNull(1)?.let(::firstOfMonth) == null
                        (firstOfMonth(range) ?: first.takeIf { leads })?.let { pattern("MMM", locale).format(it) }.orEmpty()
                    }
                    val day = pattern("d MMMM", locale)
                    spoken = if (first == last) day.format(first) else t("%@ – %@", day.format(first), day.format(last))
                }
                BarUnit.Month -> {
                    val month = if (timeFrame == InsightsTimeFrame.Year) start.plusMonths(index.toLong()) else first
                    label = pattern("MMMMM", locale).format(month)
                    spoken = pattern(if (timeFrame == InsightsTimeFrame.Year) "MMMM" else "MMMM yyyy", locale).format(month)
                }
                BarUnit.Year -> {
                    label = first.year.toString()
                    spoken = label
                }
            }
            InsightsBucket(
                start = first,
                value = range.fold(BigDecimal.ZERO) { sum, it -> sum + values[it] },
                isCurrent = today >= first && today < next,
                isFuture = first > today,
                label = label,
                spoken = spoken,
            )
        }
    }

    companion object {
        /** Months starting on this day or later are mostly in the next calendar month. */
        private const val LATE_START = 17

        private fun pattern(pattern: String, locale: Locale) = DateTimeFormatter.ofPattern(pattern, locale)

        fun containing(day: LocalDate, timeFrame: InsightsTimeFrame, settings: PeriodSettings): InsightsPeriod {
            val startDay = settings.firstDayOfMonth.takeIf { it in 1..LAST_DAY_OF_MONTH } ?: 1
            return when (timeFrame) {
                // Calendar quarters, whatever day the user's months start on.
                InsightsTimeFrame.Quarter -> day.withDayOfMonth(1).withMonth((day.monthValue - 1) / 3 * 3 + 1).let { InsightsPeriod(timeFrame, it, it.plusMonths(3), startDay) }
                InsightsTimeFrame.Custom -> custom(null, day)
                else -> Periods.containing(day, timeFrame.frame!!, settings).let { InsightsPeriod(timeFrame, it.start, it.end, startDay) }
            }
        }

        /** A custom period of [days], none of them after [today]; the last two weeks until a range is picked. */
        fun custom(days: ClosedRange<LocalDate>?, today: LocalDate): InsightsPeriod {
            val first = minOf(days?.start ?: today.minusDays(13), today)
            val last = (days?.endInclusive ?: today).coerceIn(first, today)
            return InsightsPeriod(InsightsTimeFrame.Custom, first, last.plusDays(1))
        }
    }
}

/** One bar of the chart: a day, week, month or year, with the [label] under it and its [spoken] name. */
data class InsightsBucket(
    val start: LocalDate,
    val value: BigDecimal,
    val isCurrent: Boolean,
    val isFuture: Boolean,
    val label: String = "",
    val spoken: String = "",
)
