package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.BudgetPeriod
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import java.math.BigDecimal
import java.math.MathContext
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

/** The bars under a budget's ring: its spending by day, or by month for a yearly one. */
data class BudgetChart(val bars: List<InsightsBucket>, val average: BigDecimal)

/** Null for a daily budget, and while there's no spending (iOS `BudgetDetailSheet.spendingChart`). */
fun BudgetFigures.chart(converter: CurrencyConverter, locale: Locale = Locale.getDefault()): BudgetChart? {
    val span = snapshot.span
    if (span.frame == BudgetPeriod.Day || snapshot.spent.signum() <= 0) return null
    val yearly = span.frame == BudgetPeriod.Year
    // From the start each time: adding months one by one would lose the 31st.
    val starts = generateSequence(0L) { it + 1 }
        .map { if (yearly) span.start.plusMonths(it) else span.start.plusDays(it) }
        .takeWhile { it < span.end }
        .toList()
    val label = DateTimeFormatter.ofPattern(if (yearly) "LLLLL" else if (span.frame == BudgetPeriod.Week) "EEEEE" else "d", locale)
    val spoken = DateTimeFormatter.ofPattern(if (yearly) "LLLL" else "EEEE, d MMMM", locale)
    val today = span.now.atZone(span.zone).toLocalDate()
    val byBar = transactions.groupBy { transaction ->
        val day: LocalDate = transaction.date.atZone(span.zone).toLocalDate()
        starts.indexOfLast { it <= day }
    }
    val bars = starts.mapIndexed { index, start ->
        InsightsBucket(
            start = start,
            value = byBar[index]?.let { converter.total(it.map { entry -> entry.money }).value } ?: BigDecimal.ZERO,
            isCurrent = today >= start && today < (starts.getOrNull(index + 1) ?: span.end),
            isFuture = start > today,
            label = label.format(start),
            spoken = spoken.format(start),
        )
    }
    val counted = if (span.isCurrent) starts.count { it <= today }.coerceAtLeast(1) else starts.size
    return BudgetChart(bars, snapshot.spent.divide(BigDecimal(counted), MathContext.DECIMAL64))
}

/** What the period's spending went on, largest first (iOS `InsightsCategoryTotal.make`). */
fun BudgetFigures.categoryTotals(converter: CurrencyConverter): List<CategoryTotal> {
    val totals = transactions.groupBy { it.slice }.mapValues { (_, of) -> converter.total(of.map { it.money }).value }
    val sum = totals.values.fold(BigDecimal.ZERO, BigDecimal::add)
    return totals.map { (slice, amount) ->
        CategoryTotal(slice, amount, if (sum.signum() > 0) amount.divide(sum, MathContext.DECIMAL64).toDouble() else 0.0)
    }.sortedByDescending { it.amount }
}
