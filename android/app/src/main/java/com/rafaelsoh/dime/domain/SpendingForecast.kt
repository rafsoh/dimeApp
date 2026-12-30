package com.rafaelsoh.dime.domain

import java.time.LocalDate
import java.time.LocalDateTime
import java.time.temporal.ChronoUnit
import kotlin.math.pow

/**
 * What a period in progress will still cost, as on iOS: everyday spending over the time left, and bills still to come.
 *
 * Everyday spending goes by the months before as well as by this period, which takes over as it goes on, so the first
 * days don't decide it. A one-off isn't repeated for the days left: past a limit set by what the others cost, an expense
 * doesn't raise the rate. Something large typed in by hand every month, such as rent, is expected again a month after
 * the last one.
 */
object SpendingForecast {
    /** An expense a repeating one didn't log, in the currency shown. */
    data class Expense(val day: LocalDate, val amount: Double, val name: String)

    /** How far back the months before go. */
    private const val HISTORY_LENGTH = 180L

    /** How many days of this period the months before weigh as much as. */
    private const val HISTORY_WEIGHT = 14.0

    fun historyStart(start: LocalDate): LocalDate = start.minusDays(HISTORY_LENGTH)

    /** On top of what's spent and what's scheduled, or null with fewer than three expenses or three days to go by. */
    fun more(expenses: List<Expense>, history: List<Expense>, start: LocalDate, end: LocalDate, firstDay: LocalDate?, now: LocalDateTime): Double? {
        fun days(from: LocalDate, to: LocalDate) = maxOf(0L, ChronoUnit.DAYS.between(from, to)).toDouble()
        val today = now.toLocalDate()
        val first = firstDay ?: start
        val known = if (history.isEmpty()) 0.0 else days(maxOf(historyStart(start), first), start)
        val finished = days(maxOf(start, first), today)
        if (expenses.size + history.size < 3 || known + finished < 2) return null

        // Today counts for the part of it that's over, going by the hours people are up.
        val gone = ((now.hour + now.minute / 60.0 - 7) / 16).coerceIn(0.0, 1.0)
        val limit = limit((history + expenses).map { it.amount })
        fun everyday(expenses: List<Expense>) = expenses.sumOf { minOf(it.amount, limit) }

        val weight = minOf(HISTORY_WEIGHT, known / 2)
        val before = if (known > 0) everyday(history) / known else 0.0
        val rate = (before * weight + everyday(expenses)) / maxOf(weight + finished + gone, 1.0)
        return rate * (days(today.plusDays(1), end) + 1 - gone) + bills(history + expenses, limit, today, end)
    }

    /**
     * The most an expense adds to the everyday rate: how far the middle half of them spread, by ratio, one and a half
     * times over again, and at least three times what most cost.
     */
    fun limit(amounts: List<Double>): Double {
        val sorted = amounts.sorted()
        if (sorted.size <= 2) return Double.POSITIVE_INFINITY
        if (sorted.size < 8) return sorted[sorted.size - 2]
        fun quantile(share: Double): Double {
            val place = share * (sorted.size - 1)
            val below = place.toInt()
            return sorted[below] + (sorted[minOf(below + 1, sorted.size - 1)] - sorted[below]) * (place - below)
        }
        val low = maxOf(quantile(0.25), 0.01)
        val high = quantile(0.75)
        return maxOf(high * (high / low).pow(1.5), high * 3)
    }

    /** Large expenses of the same name and much the same amount, about a month apart: what's still to come of them. */
    private fun bills(expenses: List<Expense>, limit: Double, today: LocalDate, end: LocalDate): Double =
        expenses.filter { it.amount > limit }.groupBy { it.name.lowercase() }.values.sumOf { same ->
            val recent = same.sortedBy { it.day }.takeLast(3)
            val last = recent.last()
            val monthly = recent.size > 1 && recent.zipWithNext().all { (one, next) -> ChronoUnit.DAYS.between(one.day, next.day) in 26L..35L }
            val alike = recent.maxOf { it.amount } <= recent.minOf { it.amount } * 1.25
            // One that's a few days late is still expected. After that it has stopped.
            if (!monthly || !alike || last.day.plusMonths(1) < today.minusDays(5)) return@sumOf 0.0
            last.amount * generateSequence(1L) { it + 1 }.takeWhile { last.day.plusMonths(it) < end }.count()
        }
}
