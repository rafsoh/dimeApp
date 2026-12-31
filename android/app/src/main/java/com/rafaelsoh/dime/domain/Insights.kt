package com.rafaelsoh.dime.domain

import android.icu.text.CompactDecimalFormat
import android.icu.text.DisplayContext
import android.icu.text.RelativeDateTimeFormatter
import android.icu.text.RelativeDateTimeFormatter.AbsoluteUnit
import android.icu.text.RelativeDateTimeFormatter.Direction
import android.icu.text.RelativeDateTimeFormatter.RelativeUnit
import android.icu.util.ULocale
import com.rafaelsoh.dime.data.db.Account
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

// The Insights tab's maths (iOS InsightsView.swift and InsightsStyle.swift). Its periods are in InsightsPeriod.kt, balances and
// goals in InsightsOverview.kt, and the Pace card in InsightsPace.kt.

/** One category's transactions, or those without a category (iOS `CategorySlice`). */
data class CategorySlice(val categoryId: String?, val income: Boolean)

val Transaction.slice get() = CategorySlice(categoryId, income)

data class CategoryTotal(val slice: CategorySlice, val amount: BigDecimal, val share: Double) {
    val percent get() = (share * 100).roundToInt()
}

/**
 * One account's share of a period's spending or income. Accounts have no colour of their own, so its [rank] by amount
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
            RepeatUnit.Day -> if (every == 1) t("Daily") else t("Every %lld days", every)
            RepeatUnit.Week -> if (every == 1) t("Weekly") else t("Every %lld weeks", every)
            else -> when (every) {
                12 -> t("Yearly")
                1 -> t("Monthly")
                else -> t("Every %lld months", every)
            }
        }

    /** The due day and how often: "Tomorrow · Monthly". */
    fun subtitle(today: LocalDate) = due(today) + " · " + cadence

    /** What's still to be charged in [start, end); occurrences already logged are in the period's transactions. */
    fun total(start: LocalDate, end: LocalDate): BigDecimal {
        val repeat = transaction.repeat ?: return BigDecimal.ZERO
        return (sequenceOf(next) + Recurrence.after(next, repeat))
            .takeWhile { it.isBefore(end) }
            .filter { !it.isBefore(start) }
            .fold(BigDecimal.ZERO) { total, _ -> total + (amount ?: BigDecimal.ZERO) }
    }

    private companion object {
        val DAYS_PER_MONTH = BigDecimal("30.4375")
    }
}

/** What Insights' top row has picked, kept between launches: spending, income, or one account's transfers. */
enum class InsightsSide(val raw: String) {
    Spent("spent"), Income("income"), Transfers("transfers");

    companion object {
        fun fromRaw(raw: String) = entries.firstOrNull { it.raw == raw } ?: Spent
    }
}

/** What the chart and cards show for one side of a period: its spending or its income (iOS `InsightsDashboardData.Side`). */
data class InsightsFigures(
    val total: MoneyTotal,
    val bars: List<InsightsBucket>,
    /** Per bar. */
    val average: BigDecimal,
    /** Against the last period, or null when either is nothing. */
    val change: Double?,
    /** What the whole period is heading for, while spending's is in progress. */
    val projection: BigDecimal?,
    val categories: List<CategoryTotal>,
    val largest: List<Transaction>,
    /** Each account's share, when the dashboard shows every account. */
    val accounts: List<AccountTotal>,
)

/** Everything the Insights dashboard shows for a period. */
data class InsightsDashboard(
    val period: InsightsPeriod,
    val spent: InsightsFigures,
    /** Null without income tracking. */
    val income: InsightsFigures?,
    /** The account it shows, or null for every account. */
    val account: Account?,
    /** One account's balance and transfers, or the net worth across every account. */
    val overview: InsightsOverview,
    /** What went into goals and debts, across every account. */
    val setAside: InsightsSetAside?,
    /** Where the goal or debt it shows is heading, in the period in progress. */
    val pace: InsightsPace?,
    val recurring: List<RecurringCharge>,
    val isCurrent: Boolean,
) {
    val net get() = (income?.total?.value ?: BigDecimal.ZERO) - spent.total.value

    /**
     * What a saved choice shows. Income needs income tracking, and transfers one account that has some; anything else
     * shows spending.
     */
    fun side(saved: InsightsSide) = when {
        saved == InsightsSide.Income && income != null -> saved
        saved == InsightsSide.Transfers && overview.transfers.isNotEmpty() -> saved
        else -> InsightsSide.Spent
    }
}

/** An average of one or two scattered days is noise, so the line needs data in a quarter of the elapsed bars. */
fun showsAverage(buckets: List<InsightsBucket>, average: BigDecimal): Boolean {
    val withData = buckets.count { it.value.signum() > 0 }
    val elapsed = buckets.count { !it.isFuture }
    return average.signum() > 0 && withData > 1 && withData >= elapsed * 0.25
}

/** A bar against the period's average (iOS `bucketContent`). */
data class BucketDetail(val total: MoneyTotal, val ratio: Double, val transactions: List<Transaction>)

/** A category's or account's share of its kind, its change since the last period, and its own bars. */
data class SliceDetail(
    val total: MoneyTotal,
    val percent: Int,
    val change: Int?,
    val bars: List<InsightsBucket>,
    /** Per bar. */
    val average: BigDecimal,
    val transactions: List<Transaction>,
)

/** Below this, an amount shows as nothing. */
internal val HALF_A_CENT = BigDecimal("0.005")

internal fun BigDecimal.isNothing() = abs() < HALF_A_CENT

/**
 * Insights over [transactions] at [now], in [accountId]'s account or every account when it's null. Transfers are neither
 * spending nor income. One account with a currency of its own is shown in that currency throughout; everything else is
 * in [mainConverter]'s.
 */
class Insights(
    private val transactions: List<Transaction>,
    mainConverter: CurrencyConverter,
    private val now: Instant,
    private val zone: ZoneId,
    private val settings: PeriodSettings = PeriodSettings(),
    val accountId: String? = null,
    private val accounts: List<Account> = emptyList(),
) {
    val account = accounts.firstOrNull { it.id == accountId }
    val converter = account?.ledgerConverter(mainConverter) ?: mainConverter
    val today: LocalDate = now.atZone(zone).toLocalDate()

    private val counted = transactions.filter { !it.isTransfer && (accountId == null || it.accountId == accountId) }.sortedByDescending { it.date }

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
    private fun transactions(from: Instant, to: Instant, income: Boolean?, matching: (Transaction) -> Boolean = { true }): List<Transaction> =
        counted.filter { it.date >= from && it.date < to && (income == null || it.income == income) && matching(it) }

    private fun transactions(period: InsightsPeriod, income: Boolean?) = transactions(period.start.instant(), queryEnd(period), income)

    /** The last period's, up to the same point as this one has reached. */
    private fun previousTransactions(period: InsightsPeriod, income: Boolean, matching: (Transaction) -> Boolean = { true }): List<Transaction> {
        if (!period.comparesWithPrevious) return emptyList()
        return transactions(period.shifted(-1).start.instant(), previousCutoff(period), income, matching)
    }

    private fun previousCutoff(period: InsightsPeriod) = period.previousComparisonEnd(now.atZone(zone).toLocalDateTime()).atZone(zone).toInstant()

    fun total(transactions: List<Transaction>): MoneyTotal = converter.total(transactions.map { it.money })

    /** The period's income, newest first. */
    fun income(period: InsightsPeriod) = transactions(period, income = true)

    /** The period's expenses, newest first. */
    fun expenses(period: InsightsPeriod) = transactions(period, income = false)

    fun dashboard(period: InsightsPeriod, incomeTracking: Boolean, breaksDownByAccount: Boolean = false): InsightsDashboard {
        val recurring = if (isCurrent(period)) recurring() else emptyList()
        return InsightsDashboard(
            period = period,
            spent = figures(period, income = false, breaksDownByAccount, recurring),
            income = if (incomeTracking) figures(period, income = true, breaksDownByAccount, recurring) else null,
            account = account,
            overview = insightsOverview(transactions, accounts, account, converter, period, now, zone, previousCutoff(period)),
            // Across every account only: what moved into goals and debts isn't one account's.
            setAside = if (accountId == null) insightsSetAside(transactions, accounts, converter, period.start.instant(), queryEnd(period), now, zone) else null,
            pace = account?.takeIf { isCurrent(period) }?.let { insightsPace(it, transactions, converter, now, zone) },
            recurring = recurring,
            isCurrent = isCurrent(period),
        )
    }

    private fun figures(period: InsightsPeriod, income: Boolean, breaksDownByAccount: Boolean, recurring: List<RecurringCharge>): InsightsFigures {
        val items = transactions(period, income)
        val total = total(items)
        val projection = if (income) null else projection(period, items, recurring)
        // A period in progress compares with the last one up to the same point: a salary not paid yet isn't a drop. A
        // forecast is of the whole period, so it compares with the whole of the last one.
        val previous = if (projection == null) previousTransactions(period, income) else transactions(period.shifted(-1), income)
        return InsightsFigures(
            total = total,
            bars = bars(period, items),
            average = barAverage(period, total.value),
            change = change(projection ?: total.value, total(previous).value).takeUnless { total.value.isNothing() },
            projection = projection,
            categories = categoryTotals(items),
            largest = largestFirst(items).take(3),
            accounts = if (breaksDownByAccount) accountTotals(items) else emptyList(),
        )
    }

    /** Largest first in the main currency; amounts without a rate sort last. */
    fun largestFirst(transactions: List<Transaction>): List<Transaction> =
        transactions.sortedByDescending { converter.convert(it.amount, it.currency, it.date) ?: MINUS_INFINITY }

    /** The period's largest expenses or income, for their sheet. */
    fun largest(period: InsightsPeriod, income: Boolean, limit: Int = 25) = largestFirst(transactions(period, income)).take(limit)

    /** What [transactions] come to on each of the period's days or months ([InsightsPeriod.dataDates]). */
    fun values(period: InsightsPeriod, transactions: List<Transaction>): List<BigDecimal> {
        val dates = period.dataDates
        val byDate = transactions.groupBy { tx -> dates.indexAt(tx.day) }
        return dates.indices.map { index -> byDate[index]?.let { total(it).value } ?: BigDecimal.ZERO }
    }

    /** The period's bars, totalling [transactions]. */
    fun bars(period: InsightsPeriod, transactions: List<Transaction>): List<InsightsBucket> = period.bars(values(period, transactions), today)

    private fun barAverage(period: InsightsPeriod, total: BigDecimal) = period.barAverage(total.divide(BigDecimal(averageSpan(period)), MathContext.DECIMAL64))

    /** An average's divisor: the data's days or months up to today, leaving out time before anything was logged. */
    fun averageSpan(period: InsightsPeriod): Int {
        val last = minOf(period.end.minusDays(1), today)
        if (period.countsMonths) {
            val first = transactions(period, income = null).lastOrNull()?.day ?: period.start
            val dates = period.dataDates
            return maxOf(1, dates.indexAt(last) - dates.indexAt(first) + 1)
        }
        val start = maxOf(period.start, firstDay ?: period.start)
        return maxOf(1, ChronoUnit.DAYS.between(start, last).toInt() + 1)
    }

    /** Largest first. */
    fun categoryTotals(transactions: List<Transaction>): List<CategoryTotal> {
        val totals = transactions.groupBy { it.slice }.mapValues { total(it.value).value }
        val sum = totals.values.fold(BigDecimal.ZERO, BigDecimal::add)
        return totals
            .map { (slice, amount) -> CategoryTotal(slice, amount, share(amount, sum)) }
            .sortedByDescending { it.amount }
    }

    /** Each account's share of [transactions], largest first; accounts with nothing are left out. */
    fun accountTotals(transactions: List<Transaction>): List<AccountTotal> {
        val totals = transactions.groupBy { it.accountId }.mapValues { total(it.value).value }.filterValues { it.signum() > 0 }
        val sum = totals.values.fold(BigDecimal.ZERO, BigDecimal::add)
        return totals.entries
            .sortedWith(compareByDescending<Map.Entry<String, BigDecimal>> { it.value }.thenBy { it.key })
            .mapIndexed { rank, (id, amount) -> AccountTotal(id, amount, share(amount, sum), rank, totals.size) }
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
            .map { recurringCharge(it, converter, now, zone) }
            .sortedWith(compareBy<RecurringCharge> { it.next }.thenByDescending { it.amount ?: MINUS_INFINITY })

    /** What a period in progress is heading for. A custom range ends today at the latest, so there's nothing left of it to forecast. */
    private fun projection(period: InsightsPeriod, expenses: List<Transaction>, recurring: List<RecurringCharge>): BigDecimal? {
        if (!isCurrent(period) || period.timeFrame == InsightsTimeFrame.Custom || expenses.isEmpty()) return null
        fun everyday(transactions: List<Transaction>) = transactions.filter { it.repeat == null && !it.fromRepeat }.map {
            // Without a note it goes by its category.
            SpendingForecast.Expense(it.day, total(listOf(it)).value.toDouble(), it.note.trim().ifEmpty { it.categoryId.orEmpty() })
        }
        val more = SpendingForecast.more(
            expenses = everyday(expenses),
            history = everyday(transactions(SpendingForecast.historyStart(period.start).instant(), period.start.instant(), income = false)),
            start = period.start,
            end = period.end,
            firstDay = firstDay,
            now = now.atZone(zone).toLocalDateTime(),
        ) ?: return null
        val scheduled = recurring.fold(BigDecimal.ZERO) { sum, charge -> sum + charge.total(period.start, period.end) }
        return total(expenses).value + BigDecimal(more).round(MathContext.DECIMAL64) + scheduled
    }

    /**
     * The bar starting on [bar], of all spending or [income], or of a [slice]. A bar of several days or months compares
     * what each of them came to with the average.
     */
    fun bucketDetail(period: InsightsPeriod, bar: LocalDate, income: Boolean = false, slice: CategorySlice? = null): BucketDetail {
        val matches = { tx: Transaction -> slice == null || tx.slice == slice }
        val all = transactions(period, slice?.income ?: income).filter(matches)
        val end = period.barEnd(bar)
        val items = all.filter { it.day >= bar && it.day < end }
        val total = total(items)
        val average = total(all).value.divide(BigDecimal(averageSpan(period)), MathContext.DECIMAL64)
        val each = if (period.barsAreGroups) total.value.divide(BigDecimal(period.elapsed(bar, today)), MathContext.DECIMAL64) else total.value
        return BucketDetail(total, share(each, average), items)
    }

    fun categoryDetail(period: InsightsPeriod, slice: CategorySlice) = sliceDetail(period, slice.income) { it.slice == slice }

    /** One account's spending in [period], laid out like a category's (iOS `accountContent`). */
    fun accountDetail(period: InsightsPeriod, accountId: String) = sliceDetail(period, income = false) { it.accountId == accountId }

    private fun sliceDetail(period: InsightsPeriod, income: Boolean, matching: (Transaction) -> Boolean): SliceDetail {
        val all = transactions(period, income)
        val items = all.filter(matching)
        val total = total(items)
        // A period in progress is measured against the same stretch of the previous one, not all of it.
        val change = if (total.value.signum() > 0) change(total.value, total(previousTransactions(period, income, matching)).value) else null
        return SliceDetail(
            total = total,
            percent = (share(total.value, total(all).value) * 100).roundToInt(),
            change = change?.let { (it * 100).roundToInt() }?.takeIf { it != 0 },
            bars = bars(period, items),
            average = barAverage(period, total.value),
            transactions = items,
        )
    }

    private companion object {
        val MINUS_INFINITY = BigDecimal(-Double.MAX_VALUE)

        /** [amount] as a share of [whole], or 0 of nothing. */
        fun share(amount: BigDecimal, whole: BigDecimal) = if (whole.signum() > 0) amount.divide(whole, MathContext.DECIMAL64).toDouble() else 0.0

        /** How much [amount] is up on [previous], or null when that was nothing. */
        fun change(amount: BigDecimal, previous: BigDecimal) = if (previous < HALF_A_CENT) null else share(amount - previous, previous)
    }
}

/** Which of these ascending dates [day] falls in: the last that isn't after it, or -1 before the first. */
internal fun List<LocalDate>.indexAt(day: LocalDate): Int = binarySearch(day).let { if (it >= 0) it else -it - 2 }

/** [transaction] at its next occurrence after [now], converted at the latest rate. */
internal fun recurringCharge(transaction: Transaction, converter: CurrencyConverter, now: Instant, zone: ZoneId): RecurringCharge {
    val day = transaction.date.atZone(zone).toLocalDate()
    val next = if (transaction.date > now) day else Recurrence.next(day, transaction.repeat!!) ?: day
    return RecurringCharge(transaction, next, converter.convert(transaction.amount, transaction.currency, next.atStartOfDay(zone).toInstant()))
}

/**
 * iOS `InsightsFormatter`: amounts with [currency]'s symbol, without cents from 10,000 up so they fit.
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

    fun rounded(amount: BigDecimal): String = layout.string(whole(amount))

    /** Short enough for a chart label, "$42" or "$1.2K", in the locale's own compact form. */
    fun compact(amount: BigDecimal): String {
        val magnitude = amount.abs()
        val number = if (magnitude < THOUSAND) whole(magnitude) else compactForm { maximumFractionDigits = if (magnitude < TEN_THOUSAND) 1 else 0 }.format(magnitude)
        return (if (amount.signum() < 0) "-" else "") + layout.string(number)
    }

    /** A bar's amount: no currency symbol and three digits at most, "456", "1.23K", "12.3K". */
    fun bar(amount: BigDecimal): String {
        val magnitude = amount.abs().setScale(0, RoundingMode.HALF_UP)
        val number = if (magnitude < THOUSAND) whole(magnitude) else compactForm { maximumSignificantDigits = 3 }.format(magnitude)
        return (if (amount.signum() < 0) "-" else "") + number
    }

    private fun whole(amount: BigDecimal): String = NumberFormat.getIntegerInstance(locale).format(amount.setScale(0, RoundingMode.HALF_UP))

    private fun compactForm(digits: CompactDecimalFormat.() -> Unit) =
        CompactDecimalFormat.getInstance(locale, CompactDecimalFormat.CompactStyle.SHORT).apply(digits)

    private companion object {
        val THOUSAND = BigDecimal(1000)
        val TEN_THOUSAND = BigDecimal(10_000)
    }
}
