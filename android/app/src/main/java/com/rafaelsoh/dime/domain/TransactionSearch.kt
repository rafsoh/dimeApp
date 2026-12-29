package com.rafaelsoh.dime.domain

import java.math.BigDecimal
import java.text.DecimalFormatSymbols
import java.text.Normalizer
import java.time.DateTimeException
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.Month
import java.time.chrono.IsoChronology
import java.time.format.DateTimeFormatterBuilder
import java.time.format.FormatStyle
import java.time.format.TextStyle
import java.time.temporal.ChronoUnit
import java.util.Locale

/** What a search's words mean as a date (iOS `TransactionSearchQuery.Result`). */
data class SearchDates(
    /** The days it names, or null when nothing in it is a date. */
    val period: Period?,
    /** Words that weren't part of the date, so "coffee last week" is coffee inside that week. */
    val remainder: String = "",
)

/**
 * Reads the dates in a log search (iOS `TransactionSearchQuery`), in English, French, Russian and [locale]'s own
 * month and weekday names. Weeks and "this month" follow Settings; a named month is the calendar's.
 */
class TransactionSearch(private val today: LocalDate, private val settings: PeriodSettings, private val locale: Locale = Locale.getDefault()) {
    private class Hit(val extent: IntRange, val groups: List<String>)
    private class Span(val period: Period, val extent: IntRange)

    private val months: Map<String, Int> = buildMap {
        fun add(raw: String, month: Int) = name(raw).let { if (it.length >= 3) putIfAbsent(it, month) }
        for (language in languages()) for (month in Month.entries) for (style in MONTH_STYLES) add(month.getDisplayName(style, language), month.value)
        add("sept", 9)
    }
    private val weekdays: Map<String, DayOfWeek> = buildMap {
        ENGLISH_WEEKDAYS.forEach { (day, names) -> names.forEach { if (it !in months) putIfAbsent(it, day) } }
        for (language in languages()) for (day in DayOfWeek.entries) {
            name(day.getDisplayName(TextStyle.FULL_STANDALONE, language)).let { if (it.length >= 3 && it !in months) putIfAbsent(it, day) }
        }
    }
    private val month = "(${alternation(months.keys)})"
    private val weekday = "(${alternation(weekdays.keys)})"
    private val monthFirst = DateTimeFormatterBuilder.getLocalizedDateTimePattern(FormatStyle.SHORT, null, IsoChronology.INSTANCE, locale)
        .let { it.indexOfFirst { c -> c == 'M' || c == 'L' } < it.indexOf('d') }

    fun parse(raw: String): SearchDates {
        val text = searchFold(raw).replace(", ", " ").replace(SPACES, " ").trim()
        if (text.isEmpty()) return SearchDates(null)
        joined(text)?.let { return it }
        for (match in attempts) {
            val span = match(text) ?: continue
            return SearchDates(span.period, withoutFillers(text.replaceRange(span.extent, " ")))
        }
        return SearchDates(null)
    }

    private val attempts: List<(String) -> Span?> = listOf(
        // 2024-03-05
        { text -> span(text, """$B(\d{4})-(\d{1,2})-(\d{1,2})$E""") { (y, m, d) -> day(y.toIntOrNull(), m.toIntOrNull(), d.toIntOrNull()) } },
        // 5/3/24, in the locale's order
        { text ->
            span(text, """$B(\d{1,2})[/.](\d{1,2})[/.](\d{2,4})$E""") { (first, second, y) ->
                val year = y.toInt().let { if (it >= 100) it else if (it >= 70) 1900 + it else 2000 + it }
                if (monthFirst) day(year, first.toInt(), second.toInt()) else day(year, second.toInt(), first.toInt())
            }
        },
        { text -> span(text, """$B(\d{1,2})$ORDINAL\s+(?:of\s+)?$month\s+(\d{4})$E""") { (d, m, y) -> day(y.toIntOrNull(), months[m], d.toInt()) } },
        { text -> span(text, """$B$month\s+(\d{1,2})$ORDINAL\s+(\d{4})$E""") { (m, d, y) -> day(y.toIntOrNull(), months[m], d.toInt()) } },
        { text -> span(text, """$B(?:(?:in|during|for|from|of)\s+)?$month\s+(?:of\s+)?(\d{4})$E""") { (m, y) -> month(y.toIntOrNull(), months[m]) } },
        { text -> span(text, """$B(\d{4})\s+$month$E""") { (y, m) -> month(y.toIntOrNull(), months[m]) } },
        { text ->
            span(text, """$B(\d{4})[/.](\d{1,2})$E(?![/.]\d)""") { (y, m) -> month(y.toIntOrNull(), m.toInt()) }
                ?: span(text, """$B(\d{1,2})[/.](\d{4})$E""") { (m, y) -> month(y.toIntOrNull(), m.toInt()) }
        },
        { text -> span(text, """$B(\d{1,2})$ORDINAL\s+(?:of\s+)?$month$E""") { (d, m) -> latestDay(months[m], d.toInt()) } },
        { text -> span(text, """$B$month\s+(\d{1,2})$ORDINAL$E""") { (m, d) -> latestDay(months[m], d.toInt()) } },
        ::relative,
        { text ->
            val hit = first(text, """$B(?:(?:in|during|for|year)\s+)?((?:19|20)\d{2})$E""")
            // 2024.50 is an amount.
            hit?.takeUnless { text.getOrNull(it.extent.first - 1) == '.' || text.getOrNull(it.extent.last + 1) == '.' }
                ?.let { found -> year(found.groups[0].toIntOrNull())?.let { Span(it, found.extent) } }
        },
        { text ->
            span(text, """$B(?:(?:in|during|for|from|of)\s+)?(?:(last|past|previous|this|next)\s+)?$month$E""") { (which, name) ->
                val value = months.getValue(name)
                month(
                    today.year + when (which) {
                        "last", "past", "previous" -> if (value < today.monthValue) 0 else -1
                        "next" -> if (value > today.monthValue) 0 else 1
                        "this" -> 0
                        else -> if (value > today.monthValue) -1 else 0
                    },
                    value,
                )
            }
        },
        { text ->
            span(text, """$B(?:(?:on|the)\s+)?(?:(this|last|past|previous|next)\s+)?$weekday$E""") { (which, name) ->
                val day = weekdays.getValue(name)
                val thisWeek = dayIn(week(0), day)
                when (which) {
                    "last", "past", "previous" -> dayIn(week(-1), day)
                    "next" -> if (thisWeek > today) thisWeek else dayIn(week(1), day)
                    // A bare weekday is that day in this week, even one still ahead.
                    else -> thisWeek
                }.let(::day)
            }
        },
    )

    /** "March to May" and "last week - this week" cover every day from the earlier start through the later end. */
    private fun joined(text: String): SearchDates? {
        val (at, separator) = JOINS.mapNotNull { join -> text.indexOf(join).takeIf { it >= 0 }?.let { it to join } }.minByOrNull { it.first } ?: return null
        val start = parse(text.substring(0, at))
        val end = parse(text.substring(at + separator.length))
        if (start.period == null || end.period == null || start.remainder.isNotEmpty() || end.remainder.isNotEmpty()) return null
        return SearchDates(Period(minOf(start.period.start, end.period.start), maxOf(start.period.end, end.period.end)))
    }

    private fun relative(text: String): Span? {
        fun counted(pattern: String, allowed: IntRange, period: (Int) -> Period?) =
            span(text, B + pattern + E) { groups -> (if (groups.isEmpty()) 1 else groups[0].toIntOrNull())?.takeIf { it in allowed }?.let(period) }
        fun ago(unit: String, allowed: IntRange, period: (Int) -> Period?) =
            counted("""(\d+)\s+${unit}s?\s+ago""", allowed, period) ?: counted("""(?:a|an)\s+$unit\s+ago""", allowed, period)
        return counted("""(?:last|past|previous)\s+(\d+)\s+days?""", 1..3660) { Period(today.minusDays(it - 1L), today.plusDays(1)) }
            ?: ago("day", 0..3660) { day(today.minusDays(it.toLong())) }
            ?: ago("week", 1..520) { week(-it) }
            ?: ago("month", 1..240) { customMonth(-it) }
            ?: ago("year", 1..200) { year(today.year - it) }
            ?: span(text, """$B(?:(?:the|on|in|for|during)\s+)?(${alternation(PHRASES.keys)})$E""") { (phrase) -> phrase(PHRASES.getValue(phrase)) }
    }

    private fun phrase(phrase: Phrase): Period? {
        val by = phrase.offset
        return when (phrase.unit) {
            ChronoUnit.DAYS -> day(today.plusDays(by.toLong()))
            ChronoUnit.WEEKS -> week(by)
            ChronoUnit.MONTHS -> customMonth(by)
            ChronoUnit.YEARS -> year(today.year + by)
            // A weekend.
            else -> dayIn(week(by), DayOfWeek.SATURDAY).let { Period(it, it.plusDays(2)) }
        }
    }

    private fun day(date: LocalDate) = Period(date, date.plusDays(1))

    private fun day(year: Int?, month: Int?, day: Int?): Period? =
        if (year == null || month == null || day == null || year !in YEARS) null
        else try { day(LocalDate.of(year, month, day)) } catch (_: DateTimeException) { null }

    private fun month(year: Int?, month: Int?): Period? =
        if (year == null || month == null || year !in YEARS || month !in 1..12) null
        else LocalDate.of(year, month, 1).let { Period(it, it.plusMonths(1)) }

    private fun year(year: Int?): Period? = year?.takeIf { it in YEARS }?.let { Period(LocalDate.of(it, 1, 1), LocalDate.of(it + 1, 1, 1)) }

    /** The day this year, or last year's when this year's is still to come. */
    private fun latestDay(month: Int?, day: Int): Period? {
        val thisYear = day(today.year, month, day) ?: return null
        return if (thisYear.start > today) day(today.year - 1, month, day) else thisYear
    }

    private fun week(by: Int) = Periods.shifted(Periods.containing(today, TimeFrame.Week, settings), TimeFrame.Week, by.toLong())
    private fun customMonth(by: Int) = Periods.shifted(Periods.containing(today, TimeFrame.Month, settings), TimeFrame.Month, by.toLong())
    private fun dayIn(week: Period, day: DayOfWeek) = week.start.plusDays(((day.value - week.start.dayOfWeek.value + 7) % 7).toLong())

    private fun first(text: String, pattern: String): Hit? =
        Regex(pattern).find(text)?.let { Hit(it.range, it.groupValues.drop(1)) }

    private fun span(text: String, pattern: String, period: (List<String>) -> Period?): Span? =
        first(text, pattern)?.let { hit -> period(hit.groups)?.let { Span(it, hit.extent) } }

    private fun withoutFillers(text: String): String =
        text.split(SPACES).filter { it.isNotEmpty() }.dropWhile { it in FILLERS }.dropLastWhile { it in FILLERS }.joinToString(" ")

    private fun languages() = listOf(locale, Locale.US, Locale.FRANCE, Locale.forLanguageTag("ru-RU"))
    private fun name(raw: String) = searchFold(raw).replace(".", "").trim()

    private data class Phrase(val unit: ChronoUnit, val offset: Int)

    private companion object {
        // Word boundaries that know letters outside ASCII.
        const val B = """(?<![\p{L}\p{N}_])"""
        const val E = """(?![\p{L}\p{N}_])"""
        const val ORDINAL = "(?:st|nd|rd|th)?"
        val SPACES = Regex("""[\s\u00A0\u202F]+""")
        val YEARS = 1970..2100
        val JOINS = listOf(" through ", " until ", " to ", " - ", " – ", " — ")
        val MONTH_STYLES = listOf(TextStyle.FULL, TextStyle.SHORT, TextStyle.FULL_STANDALONE, TextStyle.SHORT_STANDALONE)
        val FILLERS = setOf(
            "to", "through", "until", "in", "during", "on", "the", "for", "from", "of", "a", "an", "at", "and",
            "le", "la", "les", "de", "du", "des", "au",
        )
        val ENGLISH_WEEKDAYS = mapOf(
            DayOfWeek.SUNDAY to listOf("sunday", "sun"),
            DayOfWeek.MONDAY to listOf("monday", "mon"),
            DayOfWeek.TUESDAY to listOf("tuesday", "tue", "tues"),
            DayOfWeek.WEDNESDAY to listOf("wednesday", "wed"),
            DayOfWeek.THURSDAY to listOf("thursday", "thu", "thur", "thurs"),
            DayOfWeek.FRIDAY to listOf("friday", "fri"),
            DayOfWeek.SATURDAY to listOf("saturday", "sat"),
        )

        val PHRASES: Map<String, Phrase> = buildMap {
            fun add(unit: ChronoUnit, offset: Int, vararg phrases: String) = phrases.forEach { put(searchFold(it), Phrase(unit, offset)) }
            add(ChronoUnit.DAYS, 0, "today", "aujourd'hui", "сегодня")
            add(ChronoUnit.DAYS, -1, "yesterday", "hier", "вчера")
            add(ChronoUnit.DAYS, 1, "tomorrow", "demain", "завтра")
            add(ChronoUnit.WEEKS, 0, "this week", "current week", "cette semaine", "на этой неделе")
            add(ChronoUnit.WEEKS, -1, "last week", "past week", "previous week", "la semaine dernière", "semaine dernière", "на прошлой неделе")
            add(ChronoUnit.WEEKS, 1, "next week", "la semaine prochaine", "semaine prochaine", "на следующей неделе")
            add(ChronoUnit.MONTHS, 0, "this month", "current month", "ce mois", "ce mois-ci", "ce mois ci", "в этом месяце")
            add(ChronoUnit.MONTHS, -1, "last month", "past month", "previous month", "le mois dernier", "mois dernier", "в прошлом месяце")
            add(ChronoUnit.MONTHS, 1, "next month", "le mois prochain", "mois prochain", "в следующем месяце")
            add(ChronoUnit.YEARS, 0, "this year", "current year", "cette année", "в этом году")
            add(ChronoUnit.YEARS, -1, "last year", "past year", "previous year", "l'année dernière", "année dernière", "в прошлом году")
            add(ChronoUnit.YEARS, 1, "next year", "l'année prochaine", "année prochaine", "в следующем году")
            // HALF_DAYS stands for weekends, which have no unit.
            add(ChronoUnit.HALF_DAYS, 0, "this weekend")
            add(ChronoUnit.HALF_DAYS, -1, "last weekend", "past weekend", "previous weekend")
            add(ChronoUnit.HALF_DAYS, 1, "next weekend")
        }

        /** Longest first, so "last weekend" isn't read as "last week". */
        fun alternation(names: Collection<String>) = names.sortedByDescending { it.length }.joinToString("|", transform = Regex::escape)
    }
}

/** [text] for comparing while searching: without case or accents, and with one kind of apostrophe. */
fun searchFold(text: String): String =
    Normalizer.normalize(text.lowercase(), Normalizer.Form.NFD).replace(MARKS, "").replace(APOSTROPHES, "'")

private val MARKS = Regex("""\p{Mn}+""")
private val APOSTROPHES = Regex("[’‘`´]")

/**
 * A search read as an amount the way the log shows it, so "$1,250.50", "-16.80" and "SGD 100" all match (iOS
 * `TransactionAmountSearch`). Amounts are stored without a sign, so a leading one is dropped.
 */
fun searchedAmount(query: String, currency: String, locale: Locale = Locale.getDefault()): BigDecimal? {
    var text = query.trim()
    // Longest first, so "S$" goes before a bare "$" could leave the "S" behind.
    for (name in setOf(Money.symbol(currency, locale), currency).filter { it.isNotBlank() }.sortedByDescending { it.length }) {
        text = text.replace(name, "", ignoreCase = true)
    }
    val symbols = DecimalFormatSymbols.getInstance(locale)
    if (symbols.groupingSeparator != symbols.decimalSeparator) text = text.replace(symbols.groupingSeparator.toString(), "")
    text = text.filterNot { it.isWhitespace() || Character.isSpaceChar(it) || Character.getType(it) == Character.CURRENCY_SYMBOL.toInt() }
    if (text.firstOrNull() in setOf('-', '+', '−')) text = text.drop(1)
    text = text.replace(symbols.decimalSeparator, '.')
    return if (AMOUNT.matches(text)) text.toBigDecimalOrNull() else null
}

private val AMOUNT = Regex("""\d+(\.\d*)?|\.\d+""")
