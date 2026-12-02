package com.rafaelsoh.dime.domain

import android.icu.text.DisplayContext
import android.icu.text.RelativeDateTimeFormatter
import android.icu.text.RelativeDateTimeFormatter.AbsoluteUnit
import android.icu.text.RelativeDateTimeFormatter.Direction
import android.icu.text.RelativeDateTimeFormatter.RelativeUnit
import android.icu.util.ULocale
import com.rafaelsoh.dime.data.db.RepeatUnit
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.currency.ConversionReport
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.currency.MoneyTotal
import com.rafaelsoh.dime.t
import java.math.BigDecimal
import java.math.MathContext
import java.math.RoundingMode
import java.text.NumberFormat
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlin.math.roundToInt

// The Insights tab's maths (iOS InsightsView.swift and InsightsStyle.swift).

/** iOS `chartTimeFrame`. */
enum class InsightsTimeFrame(val raw: Int, val frame: TimeFrame, val title: String) {
    Week(1, TimeFrame.Week, "week"), Month(2, TimeFrame.Month, "month"), Year(3, TimeFrame.Year, "year");

    companion object {
        fun fromRaw(raw: Int) = entries.firstOrNull { it.raw == raw } ?: Week
    }
}

/** The week, month or year Insights shows (iOS `InsightsPeriod`). */
data class InsightsPeriod(val timeFrame: InsightsTimeFrame, val start: LocalDate, val end: LocalDate) {
    fun shifted(count: Int): InsightsPeriod =
        Periods.shifted(Period(start, end), timeFrame.frame, count.toLong()).let { copy(start = it.start, end = it.end) }

    operator fun contains(day: LocalDate) = !day.isBefore(start) && day.isBefore(end)

    /** A bar's length: a day, or a month in a year. */
    fun bucketEnd(bucket: LocalDate): LocalDate = if (timeFrame == InsightsTimeFrame.Year) bucket.plusMonths(1) else bucket.plusDays(1)

    /** "22 – 28 Nov", "29 Nov – 5 Dec", "November 2025", "15 Nov – 14 Dec" or "2025". */
    fun title(locale: Locale = Locale.getDefault()): String {
        val dayMonth = DateTimeFormatter.ofPattern("d MMM", locale)
        val last = end.minusDays(1)
        return when (timeFrame) {
            InsightsTimeFrame.Week ->
                (if (start.month == last.month) start.dayOfMonth.toString() else dayMonth.format(start)) + " – " + dayMonth.format(last)
            InsightsTimeFrame.Month ->
                if (start.dayOfMonth == 1) DateTimeFormatter.ofPattern("MMMM yyyy", locale).format(start)
                else dayMonth.format(start) + " – " + dayMonth.format(last)
            InsightsTimeFrame.Year -> start.year.toString()
        }
    }

    /** The cash flow chart's label: "22 Nov", or a late-starting month named after the month most of it is in. */
    fun shortLabel(locale: Locale = Locale.getDefault()): String = when (timeFrame) {
        InsightsTimeFrame.Week -> DateTimeFormatter.ofPattern("d MMM", locale).format(start)
        InsightsTimeFrame.Month -> DateTimeFormatter.ofPattern("MMM", locale).format(start.plusDays(15))
        InsightsTimeFrame.Year -> start.year.toString()
    }

    companion object {
        fun containing(day: LocalDate, timeFrame: InsightsTimeFrame, settings: PeriodSettings) =
            Periods.containing(day, timeFrame.frame, settings).let { InsightsPeriod(timeFrame, it.start, it.end) }
    }
}

/** One bar of the chart: a day, or a month of a year. */
data class InsightsBucket(val start: LocalDate, val value: BigDecimal, val isCurrent: Boolean, val isFuture: Boolean) {
    /** Under the bar: "M" for a weekday, every seventh day's number in a month, "N" for a month. */
    fun label(timeFrame: InsightsTimeFrame, index: Int, locale: Locale = Locale.getDefault()): String = when (timeFrame) {
        InsightsTimeFrame.Week -> DateTimeFormatter.ofPattern("EEEEE", locale).format(start)
        InsightsTimeFrame.Month -> if (index % 7 == 0) start.dayOfMonth.toString() else ""
        InsightsTimeFrame.Year -> DateTimeFormatter.ofPattern("MMMMM", locale).format(start)
    }
}

/** One category's transactions, or those without a category (iOS `CategorySlice`). */
data class CategorySlice(val categoryId: String?, val income: Boolean)

val Transaction.slice get() = CategorySlice(categoryId, income)

data class CategoryTotal(val slice: CategorySlice, val amount: BigDecimal, val share: Double) {
    val percent get() = (share * 100).roundToInt()
}

/** A slot of the cash flow chart: a period, or a day, week or month of one. */
/**
 * One account's share of a period's spending. Accounts have no colour of their own, so its [rank] by spending
 * picks a grey from [count] (iOS `InsightsAccountTotal`).
 */
data class AccountTotal(val accountId: String, val amount: BigDecimal, val share: Double, val rank: Int = 0, val count: Int = 1) {
    val percent get() = (share * 100).roundToInt()

    /** iOS `InsightsAccountShade`: darkest for the biggest share in light mode, lightest in dark mode. */
    fun level(dark: Boolean): Float {
        val step = if (count > 1) minOf(rank, count - 1).toFloat() / (count - 1) else 0f
        return if (dark) 0.72f - step * 0.4f else 0.42f + step * 0.4f
    }
}

/** An account's spending, its share of all spending, its change since the last period and its own bars. */
data class AccountDetail(
    val total: AccountTotal,
    val change: Int?,
    val buckets: List<InsightsBucket>,
    val average: BigDecimal,
    val transactions: List<Transaction>,
)

data class CashFlowPoint(
    val start: LocalDate,
    val end: LocalDate,
    val label: String,
    val inPeriod: Boolean,
    val income: BigDecimal = BigDecimal.ZERO,
    val spent: BigDecimal = BigDecimal.ZERO,
) {
    val hasData get() = income.signum() > 0 || spent.signum() > 0
}

/** [usesPeriods] when the slots are whole periods, the last being the one shown. */
data class CashFlow(val points: List<CashFlowPoint>, val usesPeriods: Boolean, val income: BigDecimal, val spent: BigDecimal)

/** A repeating expense at its next occurrence, with its amount in the main currency, or null without a rate. */
data class RecurringCharge(val transaction: Transaction, val next: LocalDate, val amount: BigDecimal?) {
    private val every get() = transaction.repeat?.every ?: 1

    /** A month averages 365.25 / 12 days. */
    val monthly: BigDecimal
        get() {
            val amount = amount ?: return BigDecimal.ZERO
            val perMonth = when (transaction.repeat?.unit) {
                RepeatUnit.Day -> amount * DAYS_PER_MONTH
                RepeatUnit.Week -> (amount * DAYS_PER_MONTH).divide(BigDecimal(7), MathContext.DECIMAL64)
                RepeatUnit.Month -> amount
                null -> return BigDecimal.ZERO
            }
            return perMonth.divide(BigDecimal(every), MathContext.DECIMAL64)
        }

    /** "Today", "Tomorrow" or "In 5 days" in the user's language (iOS's `RelativeDateTimeFormatter`), or "14 Jan" more than a month ahead. */
    fun due(today: LocalDate, locale: Locale = Locale.getDefault()): String {
        val days = ChronoUnit.DAYS.between(today, next)
        if (days > 30) return DateTimeFormatter.ofPattern("d MMM", locale).format(next)
        val relative = RelativeDateTimeFormatter.getInstance(
            ULocale.forLocale(locale), null, RelativeDateTimeFormatter.Style.LONG, DisplayContext.CAPITALIZATION_FOR_BEGINNING_OF_SENTENCE,
        )
        return when {
            days <= 0 -> relative.format(Direction.THIS, AbsoluteUnit.DAY)
            days == 1L -> relative.format(Direction.NEXT, AbsoluteUnit.DAY)
            else -> relative.format(days.toDouble(), Direction.NEXT, RelativeUnit.DAYS)
        }
    }

    /** iOS `cadence`: "Weekly", "Every 2 weeks", "Yearly"… */
    val cadence: String
        get() = when (transaction.repeat?.unit) {
            RepeatUnit.Day -> if (every == 1) t("Daily") else "Every $every days"
            RepeatUnit.Week -> if (every == 1) t("Weekly") else "Every $every weeks"
            else -> when (every) {
                12 -> t("Yearly")
                1 -> t("Monthly")
                else -> "Every $every months"
            }
        }

    /** The due day and how often: "Tomorrow · Monthly". */
    fun subtitle(today: LocalDate) = due(today) + " · " + cadence

    /** What's still to be charged in [start, end); occurrences already logged are in the period's transactions. */
    fun total(start: LocalDate, end: LocalDate): BigDecimal {
        val repeat = transaction.repeat ?: return BigDecimal.ZERO
        return generateSequence(next) { Recurrence.next(it, repeat) }
            .takeWhile { it.isBefore(end) }
            .filter { !it.isBefore(start) }
            .fold(BigDecimal.ZERO) { total, _ -> total + (amount ?: BigDecimal.ZERO) }
    }

    private companion object {
        val DAYS_PER_MONTH = BigDecimal("30.4375")
    }
}

/** Where spending is heading in a period still in progress, and how that compares with the last one. */
data class Projection(val amount: BigDecimal, val change: Double?)

/** Everything the Insights dashboard shows for a period. */
data class InsightsDashboard(
    val period: InsightsPeriod,
    val buckets: List<InsightsBucket>,
    val spent: MoneyTotal,
    val average: BigDecimal,
    val change: Double?,
    val projection: Projection?,
    val categories: List<CategoryTotal>,
    val largest: List<Transaction>,
    val cashFlow: CashFlow?,
    val recurring: List<RecurringCharge>,
    /** Each account's spending, once spending spreads over more than one (iOS "Spending by account"). */
    val accounts: List<AccountTotal> = emptyList(),
) {
    val income get() = cashFlow?.income ?: BigDecimal.ZERO
    val net get() = income - spent.value

    /** Without income anywhere in the chart's window, income and net would only restate spending. */
    val showsCashFlow get() = cashFlow != null && (income.signum() > 0 || spent.value.signum() > 0) && cashFlow.points.any { it.income.signum() > 0 }

    /** A period in progress compares its projection; one too young to project compares as it is. */
    val changePercent: Int?
        get() {
            val comparison = if (projection != null) projection.change else change
            return comparison?.let { (it * 100).roundToInt() }?.takeIf { it != 0 }
        }
}

/** An average of one or two scattered days is noise, so the line needs data in a quarter of the elapsed bars. */
fun showsAverage(buckets: List<InsightsBucket>, average: BigDecimal): Boolean {
    val withData = buckets.count { it.value.signum() > 0 }
    val elapsed = buckets.count { !it.isFuture }
    return average.signum() > 0 && withData > 1 && withData >= elapsed * 0.25
}

/** A bar's day or month against the period's average (iOS `bucketContent`). */
data class BucketDetail(val total: MoneyTotal, val ratio: Double, val transactions: List<Transaction>)

/** A category's share of its kind, its change since the last period, and its own bars (iOS `categoryContent`). */
data class CategoryDetail(
    val total: MoneyTotal,
    val percent: Int,
    val change: Int?,
    val buckets: List<InsightsBucket>,
    val average: BigDecimal,
    val transactions: List<Transaction>,
)

/**
 * Insights over [transactions] at [now], in the main currency, in [accountId]'s account or every account when it's
 * null. Transfers are neither spending nor income.
 */
class Insights(
    transactions: List<Transaction>,
    private val converter: CurrencyConverter,
    private val now: Instant,
    private val zone: ZoneId,
    private val settings: PeriodSettings = PeriodSettings(),
    val accountId: String? = null,
) {
    private val counted = transactions.filter { !it.isTransfer && (accountId == null || it.accountId == accountId) }.sortedByDescending { it.date }
    private val today = now.atZone(zone).toLocalDate()

    /** The first day anything was logged, transfers included. */
    val firstDay: LocalDate? = transactions.minOfOrNull { it.date }?.let { it.atZone(zone).toLocalDate() }

    private fun LocalDate.instant() = atStartOfDay(zone).toInstant()
    private val Transaction.day get() = date.atZone(zone).toLocalDate()

    /** A period's transactions stop at now. */
    private fun queryEnd(period: InsightsPeriod) = minOf(period.end.instant(), now)

    fun isCurrent(period: InsightsPeriod) = today in period

    fun currentPeriod(timeFrame: InsightsTimeFrame) = InsightsPeriod.containing(today, timeFrame, settings)

    /** The start of the first period with anything logged; Insights steps back no further. */
    fun earliestStart(timeFrame: InsightsTimeFrame): LocalDate {
        val current = currentPeriod(timeFrame).start
        return firstDay?.let { minOf(current, InsightsPeriod.containing(it, timeFrame, settings).start) } ?: current
    }

    /** Newest first. */
    fun transactions(from: Instant, to: Instant, income: Boolean?, slice: CategorySlice? = null): List<Transaction> =
        counted.filter { it.date >= from && it.date < to && (income == null || it.income == income) && (slice == null || it.slice == slice) }

    private fun transactions(period: InsightsPeriod, income: Boolean?, slice: CategorySlice? = null) =
        transactions(period.start.instant(), queryEnd(period), income, slice)

    fun total(transactions: List<Transaction>): MoneyTotal = converter.total(transactions.map { it.money })

    fun dashboard(period: InsightsPeriod, incomeTracking: Boolean, breaksDownByAccount: Boolean = false): InsightsDashboard {
        val expenses = transactions(period, income = false)
        val spent = total(expenses)
        val previous = total(transactions(period.shifted(-1), income = false)).value
        val recurring = if (isCurrent(period)) recurring() else emptyList()
        return InsightsDashboard(
            period = period,
            buckets = buckets(period, expenses),
            spent = spent,
            average = spent.value.divide(BigDecimal(averageSpan(period)), MathContext.DECIMAL64),
            change = if (previous.signum() > 0 && spent.value.signum() > 0) ratio(spent.value - previous, previous) else null,
            projection = projection(period, expenses, previous, recurring),
            categories = categoryTotals(expenses),
            largest = largestFirst(expenses).take(3),
            cashFlow = if (incomeTracking) cashFlow(period, 6) else null,
            recurring = recurring,
            accounts = if (breaksDownByAccount) accountTotals(expenses).takeIf { it.size > 1 }.orEmpty() else emptyList(),
        )
    }

    /** Largest first in the main currency; amounts without a rate sort last. */
    fun largestFirst(transactions: List<Transaction>): List<Transaction> =
        transactions.sortedByDescending { converter.convert(it.amount, it.currency, it.date) ?: MINUS_INFINITY }

    /** The period's largest expenses, for their sheet. */
    fun largest(period: InsightsPeriod, limit: Int = 25) = largestFirst(transactions(period, income = false)).take(limit)

    /** Income from [start] to [end], up to now, newest first: a cash flow slot's. */
    fun income(start: LocalDate, end: LocalDate) = transactions(start.instant(), minOf(end.instant(), now), income = true)

    /** The period's expenses, newest first. */
    fun expenses(period: InsightsPeriod) = transactions(period, income = false)

    /** Each account's share of [expenses], largest first; accounts that spent nothing are left out. */
    fun accountTotals(expenses: List<Transaction>): List<AccountTotal> {
        val totals = expenses.groupBy { it.accountId }.mapValues { total(it.value).value }
        val sum = totals.values.fold(BigDecimal.ZERO, BigDecimal::add)
        val spent = totals.filter { it.value.signum() > 0 }
        return spent.entries
            .sortedWith(compareByDescending<Map.Entry<String, BigDecimal>> { it.value }.thenBy { it.key })
            .mapIndexed { rank, (id, amount) -> AccountTotal(id, amount, if (sum.signum() > 0) ratio(amount, sum) else 0.0, rank, spent.size) }
    }

    /** One account's spending in [period], laid out like a category's (iOS `accountContent`). */
    fun accountDetail(period: InsightsPeriod, accountId: String): AccountDetail {
        val expenses = transactions(period, income = false)
        val items = expenses.filter { it.accountId == accountId }
        val summary = accountTotals(expenses).firstOrNull { it.accountId == accountId } ?: AccountTotal(accountId, BigDecimal.ZERO, 0.0)
        val previous = period.shifted(-1)
        val from = previous.start.instant()
        val cutoff = if (isCurrent(period)) from.plusMillis(now.toEpochMilli() - period.start.instant().toEpochMilli()) else period.start.instant()
        val base = total(transactions(from, cutoff, income = false).filter { it.accountId == accountId }).value
        val change = if (base.signum() > 0 && summary.amount.signum() > 0) (ratio(summary.amount - base, base) * 100).roundToInt().takeIf { it != 0 } else null
        return AccountDetail(summary, change, buckets(period, items), summary.amount.divide(BigDecimal(averageSpan(period)), MathContext.DECIMAL64), items)
    }

    /** The period's bars, totalling [transactions]. */
    fun buckets(period: InsightsPeriod, transactions: List<Transaction>): List<InsightsBucket> {
        val byBucket = transactions.groupBy { tx -> tx.day.let { if (period.timeFrame == InsightsTimeFrame.Year) it.withDayOfMonth(1) else it } }
        return generateSequence(period.start) { period.bucketEnd(it) }.takeWhile { it.isBefore(period.end) }.map { start ->
            InsightsBucket(
                start = start,
                value = byBucket[start]?.let { total(it).value } ?: BigDecimal.ZERO,
                isCurrent = !today.isBefore(start) && today.isBefore(period.bucketEnd(start)),
                isFuture = start.instant() > now,
            )
        }.toList()
    }

    /** An average's divisor: days for weeks and months, months for years, leaving out time before anything was logged. */
    fun averageSpan(period: InsightsPeriod): Int {
        val last = minOf(period.end.minusDays(1), today)
        if (period.timeFrame == InsightsTimeFrame.Year) {
            val first = transactions(period, income = null).lastOrNull()?.day ?: period.start
            return maxOf(1, ChronoUnit.MONTHS.between(first.withDayOfMonth(1), last.withDayOfMonth(1)).toInt() + 1)
        }
        val start = maxOf(period.start, firstDay ?: period.start)
        return maxOf(1, ChronoUnit.DAYS.between(start, last).toInt() + 1)
    }

    /** Largest first. */
    fun categoryTotals(transactions: List<Transaction>): List<CategoryTotal> {
        val totals = transactions.groupBy { it.slice }.mapValues { total(it.value).value }
        val sum = totals.values.fold(BigDecimal.ZERO, BigDecimal::add)
        return totals
            .map { (slice, amount) -> CategoryTotal(slice, amount, if (sum.signum() > 0) ratio(amount, sum) else 0.0) }
            .sortedByDescending { it.amount }
    }

    /** How [charges] in other currencies converted, for the recurring total's note. */
    fun report(charges: List<RecurringCharge>): ConversionReport =
        charges.filter { !converter.isMainCurrency(it.transaction.currency) }.fold(ConversionReport()) { report, charge ->
            if (charge.amount != null) report.copy(convertedCount = report.convertedCount + 1)
            else report + ConversionReport(excludedCount = 1, excludedIds = listOf(charge.transaction.id), excludedCurrencies = setOf(charge.transaction.currency.uppercase()))
        }

    /** Repeating expenses, soonest first. */
    fun recurring(): List<RecurringCharge> =
        counted
            .filter { it.repeat != null && !it.income }
            .map { tx ->
                val next = if (tx.date > now) tx.day else Recurrence.next(tx.day, tx.repeat!!)
                RecurringCharge(tx, next, converter.convert(tx.amount, tx.currency, next.instant()))
            }
            .sortedWith(compareBy<RecurringCharge> { it.next }.thenByDescending { it.amount ?: MINUS_INFINITY })

    /**
     * Spending so far, plus the day-to-day pace over the days left, plus repeating charges still to come (added
     * as scheduled rather than extrapolated, so rent paid on the 1st doesn't inflate the pace).
     */
    fun projection(period: InsightsPeriod, expenses: List<Transaction>, previous: BigDecimal, recurring: List<RecurringCharge>): Projection? {
        if (!isCurrent(period) || expenses.size < 3) return null
        val tracked = maxOf(period.start, firstDay ?: period.start)
        val elapsed = ChronoUnit.DAYS.between(tracked, today) + 1
        if (elapsed <= 2) return null
        val remaining = maxOf(0, ChronoUnit.DAYS.between(today.plusDays(1), period.end))
        val discretionary = total(expenses.filter { it.repeat == null && !it.fromRepeat }).value
        val scheduled = recurring.fold(BigDecimal.ZERO) { sum, charge -> sum + charge.total(period.start, period.end) }
        val amount = total(expenses).value +
            discretionary.divide(BigDecimal(elapsed), MathContext.DECIMAL64) * BigDecimal(remaining) +
            scheduled
        return Projection(amount, if (previous.signum() > 0) ratio(amount - previous, previous) else null)
    }

    /**
     * Income and spending in [count] slots ending with [period]. Whole periods are compared once tracking covers
     * nearly all of them; before that the slots step down to days, weeks or months.
     */
    fun cashFlow(period: InsightsPeriod, count: Int, locale: Locale = Locale.getDefault()): CashFlow {
        val tracked = firstDay ?: period.start
        val primary = (count - 1 downTo 0).map { offset ->
            val item = period.shifted(-offset)
            CashFlowPoint(item.start, item.end, item.shortLabel(locale), inPeriod = offset == 0)
        }
        val usesPeriods = primary.count { it.end.isAfter(tracked) } >= count - 1
        val slots = if (usesPeriods) primary else finerSlots(period, count, locale)

        val from = minOf(slots.firstOrNull()?.start ?: period.start, period.start)
        val all = transactions(from.instant(), queryEnd(period), income = null)
        val points = slots.map { slot ->
            val inSlot = all.filter { it.day in Period(slot.start, slot.end) }
            slot.copy(income = total(inSlot.filter { it.income }).value, spent = total(inSlot.filter { !it.income }).value)
        }
        val inPeriod = all.filter { !it.day.isBefore(period.start) }
        return CashFlow(points, usesPeriods, total(inPeriod.filter { it.income }).value, total(inPeriod.filter { !it.income }).value)
    }

    /** A week's days; a month's last weeks and a year's last months, ending at today in a current period. */
    private fun finerSlots(period: InsightsPeriod, count: Int, locale: Locale): List<CashFlowPoint> {
        val reference = if (period.timeFrame == InsightsTimeFrame.Week || !isCurrent(period)) period.end.minusDays(1) else today
        val (slots, last, step) = when (period.timeFrame) {
            InsightsTimeFrame.Week -> Triple(count / 6 * 7, reference, LocalDate::plusDays)
            InsightsTimeFrame.Month -> Triple(count, Periods.containing(reference, TimeFrame.Week, settings).start, LocalDate::plusWeeks)
            InsightsTimeFrame.Year -> Triple(count, reference.withDayOfMonth(1), LocalDate::plusMonths)
        }
        val label = DateTimeFormatter.ofPattern(
            when (period.timeFrame) {
                InsightsTimeFrame.Week -> "EEE"
                InsightsTimeFrame.Month -> "d MMM"
                InsightsTimeFrame.Year -> "MMM"
            },
            locale,
        )
        return (slots - 1 downTo 0).map { offset ->
            val start = step(last, -offset.toLong())
            val end = step(start, 1)
            CashFlowPoint(start, end, label.format(start), inPeriod = end.isAfter(period.start) && start.isBefore(period.end))
        }
    }

    /** A bar of [period], of all spending or of a [slice]. */
    fun bucketDetail(period: InsightsPeriod, bucket: LocalDate, slice: CategorySlice? = null): BucketDetail {
        val income = slice?.income ?: false
        val items = transactions(bucket.instant(), minOf(period.bucketEnd(bucket).instant(), now), income, slice)
        val total = total(items)
        val average = total(transactions(period, income, slice)).value.divide(BigDecimal(averageSpan(period)), MathContext.DECIMAL64)
        return BucketDetail(total, if (average.signum() > 0) ratio(total.value, average) else 0.0, items)
    }

    fun categoryDetail(period: InsightsPeriod, slice: CategorySlice): CategoryDetail {
        val items = transactions(period, slice.income, slice)
        val total = total(items)
        val all = total(transactions(period, slice.income)).value
        return CategoryDetail(
            total = total,
            percent = if (all.signum() > 0) (ratio(total.value, all) * 100).roundToInt() else 0,
            change = categoryChange(period, slice, total.value),
            buckets = buckets(period, items),
            average = total.value.divide(BigDecimal(averageSpan(period)), MathContext.DECIMAL64),
            transactions = items,
        )
    }

    /** A period in progress is measured against the same stretch of the previous one, not all of it. */
    fun categoryChange(period: InsightsPeriod, slice: CategorySlice, amount: BigDecimal): Int? {
        val previous = period.shifted(-1)
        val from = previous.start.instant()
        val cutoff = if (isCurrent(period)) from.plusMillis(now.toEpochMilli() - period.start.instant().toEpochMilli()) else period.start.instant()
        val base = total(transactions(from, cutoff, slice.income, slice)).value
        if (base.signum() <= 0 || amount.signum() <= 0) return null
        return (ratio(amount - base, base) * 100).roundToInt().takeIf { it != 0 }
    }

    private companion object {
        val MINUS_INFINITY = BigDecimal(-Double.MAX_VALUE)

        fun ratio(a: BigDecimal, b: BigDecimal) = a.divide(b, MathContext.DECIMAL64).toDouble()
    }
}

/**
 * iOS `InsightsFormatter`: amounts with the main currency's symbol, without cents from 10,000 up so they fit.
 * Cents follow the currency's own digits.
 */
class InsightsFormatter(currency: String, private val showCents: Boolean, private val locale: Locale = Locale.getDefault()) {
    val layout = Money.layout(currency, locale)
    private val digits = Money.fractionDigits(currency)

    fun number(amount: BigDecimal): String {
        val shown = if (showCents && amount < TEN_THOUSAND) digits else 0
        return NumberFormat.getNumberInstance(locale).apply {
            minimumFractionDigits = shown
            maximumFractionDigits = shown
        }.format(amount)
    }

    fun string(amount: BigDecimal) = layout.string(number(amount))

    fun rounded(amount: BigDecimal): String = layout.string(NumberFormat.getNumberInstance(locale).format(amount.setScale(0, RoundingMode.HALF_UP)))

    /** Short enough for a chart label: "$42" or "$1.2k". */
    fun compact(amount: BigDecimal): String {
        if (amount >= BigDecimal(1000)) {
            val thousands = amount.toDouble() / 1000
            return layout.string(String.format(locale, if (thousands >= 10) "%.0fk" else "%.1fk", thousands))
        }
        return layout.string(amount.setScale(0, RoundingMode.HALF_UP).toPlainString())
    }

    private companion object {
        val TEN_THOUSAND = BigDecimal(10_000)
    }
}
