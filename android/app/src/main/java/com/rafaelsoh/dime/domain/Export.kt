package com.rafaelsoh.dime.domain

import java.time.YearMonth
import java.util.Locale

/** The span of history Export Data covers (iOS `ExportPeriod`). */
sealed interface ExportPeriod {
    /** The year it's in; null for all time. */
    val year: Int?

    data object All : ExportPeriod {
        override val year: Int? get() = null
    }

    data class Year(override val year: Int) : ExportPeriod

    data class Month(val month: YearMonth) : ExportPeriod {
        override val year get() = month.year
    }

    operator fun contains(month: YearMonth) = when (this) {
        All -> true
        is Year -> month.year == year
        is Month -> month == this.month
    }

    /** iOS names the file after the period: dime-export, dime-export-2025 or dime-export-2025-02. */
    val fileName: String get() = when (this) {
        All -> "dime-export.csv"
        is Year -> "dime-export-$year.csv"
        is Month -> "dime-export-%d-%02d.csv".format(Locale.ROOT, month.year, month.monthValue)
    }
}

/** How many transactions fall in each month (iOS `ExportCatalog`). */
class ExportCatalog(months: List<YearMonth>) {
    private val counts: Map<YearMonth, Int> = months.groupingBy { it }.eachCount()

    val isEmpty get() = counts.isEmpty()

    /** Newest first. */
    val years: List<Int> = counts.keys.map { it.year }.distinct().sortedDescending()

    fun count(month: YearMonth) = counts[month] ?: 0

    fun count(period: ExportPeriod) = counts.filterKeys { it in period }.values.sum()

    /** The earliest and latest months in [period] that have transactions. */
    fun span(period: ExportPeriod): Pair<YearMonth, YearMonth>? =
        counts.keys.filter { it in period }.takeIf { it.isNotEmpty() }?.let { it.min() to it.max() }
}
