package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Budget
import com.rafaelsoh.dime.data.db.BudgetPeriod
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.currency.MoneyTotal
import com.rafaelsoh.dime.t
import java.math.BigDecimal
import java.math.MathContext
import java.math.RoundingMode
import java.text.NumberFormat
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlin.math.ceil

// The Budget tab's logic (iOS BudgetModel.swift, and BudgetRollover in Helper.swift): periods, spending, what's
// left, rollover, and how they read. iOS rolls a budget's start forward and saves it; here the current period is
// worked out from the first one, and nothing is written.

/**
 * Whether a monthly budget whose first period starts on [this] starts on the last day of every month (iOS
 * `monthlyBudgetStartsOnLastDay`). The days it can otherwise start on stop at the 28th, so a later last day is one. A
 * budget is never saved starting on 28 February for its last day; see [BudgetDraft.start].
 */
val LocalDate.startsOnLastDay: Boolean get() = dayOfMonth > 28 && dayOfMonth == lengthOfMonth()

/**
 * The start of the period [count] periods after the one starting on [day]. With [lastDay], months keep to their last
 * day: 28 Feb, 31 Mar, 30 Apr.
 */
fun BudgetPeriod.after(day: LocalDate, count: Long, lastDay: Boolean = day.startsOnLastDay): LocalDate = when (this) {
    BudgetPeriod.Day -> day.plusDays(count)
    BudgetPeriod.Week -> day.plusWeeks(count)
    BudgetPeriod.Month -> if (lastDay) YearMonth.from(day).plusMonths(count).atEndOfMonth() else day.plusMonths(count)
    BudgetPeriod.Year -> day.plusYears(count)
}

/** Whole periods from one starting on [from] until [to]; null when [to] is before [from]. */
fun BudgetPeriod.periodsBetween(from: LocalDate, to: LocalDate, lastDay: Boolean = from.startsOnLastDay): Long? {
    if (to < from) return null
    val unit = when (this) {
        BudgetPeriod.Day -> ChronoUnit.DAYS
        BudgetPeriod.Week -> ChronoUnit.WEEKS
        BudgetPeriod.Month -> ChronoUnit.MONTHS
        BudgetPeriod.Year -> ChronoUnit.YEARS
    }
    var count = unit.between(from, to)
    while (after(from, count + 1, lastDay) <= to) count++
    while (count > 0 && after(from, count, lastDay) > to) count--
    return count
}

/** The start of the period [today] is in, of periods starting on [first]; [first] when [today] is earlier. */
fun BudgetPeriod.startOfPeriod(first: LocalDate, today: LocalDate): LocalDate = after(first, periodsBetween(first, today) ?: 0)

/**
 * A budget kept from iOS can start on 28 February meaning the month's last day, which iOS tells by the start-of-month
 * setting. It's moved to the period before, 31 January, which says so on its own.
 */
fun Budget.anchored(settings: PeriodSettings, zone: ZoneId): Budget {
    if (period != BudgetPeriod.Month || settings.firstDayOfMonth != LAST_DAY_OF_MONTH) return this
    val day = start.atZone(zone).toLocalDate()
    if (day.dayOfMonth != 28 || day.lengthOfMonth() != 28) return this
    return copy(start = day.withDayOfMonth(1).minusDays(1).atStartOfDay(zone).toInstant())
}

/** One of a budget's periods (iOS `BudgetPeriod`), from [start] up to [end], seen at [now] in [zone]. */
data class BudgetSpan(
    val frame: BudgetPeriod,
    val start: LocalDate,
    val now: Instant,
    val zone: ZoneId,
    /** The budget starts on the last day of each month. */
    val lastDay: Boolean = start.startsOnLastDay,
) {
    val end: LocalDate = frame.after(start, 1, lastDay)
    val startTime: Instant get() = start.atStartOfDay(zone).toInstant()
    val endTime: Instant get() = end.atStartOfDay(zone).toInstant()
    private val today get() = now.atZone(zone).toLocalDate()

    val isCurrent get() = endTime > now

    /** How much of the period has gone, 0 to 1. */
    val elapsed: Double
        get() {
            if (!isCurrent) return 1.0
            val length = Duration.between(startTime, endTime).toMillis().coerceAtLeast(1)
            return (Duration.between(startTime, now).toMillis().toDouble() / length).coerceIn(0.0, 1.0)
        }

    val daysLeft: Int get() = ChronoUnit.DAYS.between(today, end).toInt().coerceAtLeast(1)
    val hoursLeft: Int get() = ceil(Duration.between(now, endTime).seconds / 3600.0).toInt().coerceAtLeast(1)

    /** "1 Nov – 30 Nov", "4 Feb 2025" for a day, or "1 Jan 25 – 31 Dec 25" for a year. */
    fun rangeTitle(locale: Locale = Locale.getDefault()): String {
        val lastDay = end.minusDays(1)
        return when (frame) {
            BudgetPeriod.Day -> start.format("d MMM yyyy", locale)
            BudgetPeriod.Year -> start.format("d MMM yy", locale) + " – " + lastDay.format("d MMM yy", locale)
            else -> start.format("d MMM", locale) + " – " + lastDay.format("d MMM", locale)
        }
    }

    /** How a finished period is named: "October", "2024", or its range. */
    fun name(locale: Locale = Locale.getDefault()): String = when {
        frame == BudgetPeriod.Day -> start.format("d MMM", locale)
        frame == BudgetPeriod.Month && start.dayOfMonth == 1 -> start.format(if (start.year == today.year) "MMMM" else "MMMM yyyy", locale)
        frame == BudgetPeriod.Year && start.dayOfYear == 1 -> start.format("yyyy", locale)
        else -> rangeTitle(locale)
    }

    /** When the next period starts: "tomorrow", a weekday within a week, else a date. */
    fun resetText(locale: Locale = Locale.getDefault()): String = when {
        end == today.plusDays(1) -> t("tomorrow")
        Duration.between(now, endTime) < Duration.ofDays(7) -> end.format("EEEE", locale)
        else -> end.format("d MMM", locale)
    }

    val toGo: String
        get() = when {
            frame == BudgetPeriod.Day -> if (hoursLeft == 1) t("1 hour to go") else t("%lld hours to go", hoursLeft)
            daysLeft == 1 -> t("1 day to go")
            else -> t("%lld days to go", daysLeft)
        }
}

private fun LocalDate.format(pattern: String, locale: Locale) = DateTimeFormatter.ofPattern(pattern, locale).format(this)

/** The budget's period [offset] periods before the one [now] is in. Before its first period, that's the first. */
fun Budget.span(now: Instant, zone: ZoneId, offset: Long = 0): BudgetSpan {
    val first = start.atZone(zone).toLocalDate()
    val lastDay = first.startsOnLastDay
    val current = period.startOfPeriod(first, now.atZone(zone).toLocalDate())
    return BudgetSpan(period, period.after(current, -offset, lastDay), now, zone, lastDay)
}

/**
 * Whether the detail view can show the period [offset] back: the current one, or a past one while the period after
 * it starts after [earliest], the day of the first transaction it could count.
 */
fun Budget.reaches(offset: Long, earliest: LocalDate?, now: Instant, zone: ZoneId): Boolean = when {
    offset == 0L -> true
    offset < 0 -> false
    else -> span(now, zone, offset - 1).start > (earliest ?: now.atZone(zone).toLocalDate())
}

enum class BudgetStatus { OnTrack, AbovePace, NearLimit, Over, Ended, Fresh }

/** A budget's figures for a period (iOS `BudgetSnapshot`). */
data class BudgetSnapshot(
    /** The budget's own amount. */
    val base: BigDecimal,
    val spent: BigDecimal,
    val span: BudgetSpan,
    /** What rolled in from earlier periods; null when the budget doesn't roll over into this one. */
    val carryIn: BigDecimal? = null,
) {
    /** What can be spent this period: the budget and anything rolled over. */
    val amount: BigDecimal = base + (carryIn ?: BigDecimal.ZERO)
    val isOver get() = spent > amount
    val difference: BigDecimal get() = (amount - spent).abs()

    /** How full the bar is. An overspend carried in can leave nothing, or less, which reads as full. */
    val share: Double
        get() = when {
            amount.signum() > 0 -> minOf(spent.divide(amount, MathContext.DECIMAL64).toDouble(), 1.0)
            spent.signum() > 0 || amount.signum() < 0 -> 1.0
            else -> 0.0
        }

    /** Spending at this pace by the period's end. */
    val projected: BigDecimal
        get() = if (span.isCurrent && spent.signum() > 0 && span.elapsed > 0.02) spent.divide(BigDecimal.valueOf(span.elapsed), MathContext.DECIMAL64) else spent

    val perDay: BigDecimal get() = (amount - spent).max(BigDecimal.ZERO).divide(BigDecimal(span.daysLeft), MathContext.DECIMAL64)

    val status: BudgetStatus
        get() = when {
            !span.isCurrent -> BudgetStatus.Ended
            isOver -> BudgetStatus.Over
            spent.signum() <= 0 -> BudgetStatus.Fresh
            share >= 0.8 && (span.frame == BudgetPeriod.Day || share > span.elapsed) -> BudgetStatus.NearLimit
            share > span.elapsed && projected > amount -> BudgetStatus.AbovePace
            else -> BudgetStatus.OnTrack
        }

    /** The pace marker, for periods longer than a day that aren't over or ended. */
    val showsTick get() = span.frame != BudgetPeriod.Day && status != BudgetStatus.Over && status != BudgetStatus.Ended
}

/**
 * Budget amounts (iOS `BudgetFormatter`): the amount without a sign, the symbol placed as the locale writes it. Amounts under 100 keep their
 * cents when [showCents]; [whole] drops a trailing ".00".
 */
class BudgetMoney(currency: String, private val showCents: Boolean, private val locale: Locale = Locale.getDefault()) {
    val layout = Money.layout(currency, locale)
    private val digits = Money.fractionDigits(currency)

    fun number(value: BigDecimal, trimWhole: Boolean = false): String {
        val amount = value.abs()
        val cents = showCents && amount < HUNDRED && !(trimWhole && amount.stripTrailingZeros().scale() <= 0)
        return NumberFormat.getNumberInstance(locale).apply {
            minimumFractionDigits = if (cents) digits else 0
            maximumFractionDigits = if (cents) digits else 0
        }.format(amount)
    }

    fun money(value: BigDecimal) = layout.string(number(value))
    fun whole(value: BigDecimal) = layout.string(number(value, trimWhole = true))
    /** Estimates read as whole amounts from 10 up. */
    fun approx(value: BigDecimal) = if (value.abs() < BigDecimal.TEN) money(value) else whole(value.setScale(0, RoundingMode.HALF_UP))

    private companion object {
        val HUNDRED = BigDecimal(100)
    }
}

/** A line of budget text: [strong] is set apart (semibold, in the primary colour), then [text]. */
data class BudgetLine(val strong: String = "", val text: String = "")

// How budgets read, worded as on iOS.

private fun BudgetSnapshot.perDayPhrase(f: BudgetMoney) =
    if (span.daysLeft == 1) t("%@ left today", f.whole(perDay)) else t("%@ a day for %lld days", f.whole(perDay), span.daysLeft)

private val BudgetSnapshot.running get() = status != BudgetStatus.Over && status != BudgetStatus.Ended

/** "left", "over" or "under", after the overall card's amount. */
val BudgetSnapshot.resultWord: String
    get() = when {
        status == BudgetStatus.Ended -> if (isOver) t("over") else t("under")
        isOver -> t("over")
        else -> t("left")
    }

fun BudgetSnapshot.overallAmountWord(f: BudgetMoney) = if (running) t("left of %@", f.whole(amount)) else resultWord

val BudgetSnapshot.overallTrailing get() = if (status == BudgetStatus.Ended) "${span.name()} · ended" else span.toGo

private val BudgetSpan.leftFor
    get() = when {
        frame == BudgetPeriod.Day -> if (hoursLeft == 1) t("left for 1 hour") else t("left for %lld hours", hoursLeft)
        daysLeft == 1 -> t("left for 1 day")
        else -> t("left for %lld days", daysLeft)
    }

/** Under a tile's amount: "left for 5 days", set apart when it's close to the limit, or "over · resets Monday" (iOS `tileSubtitle`). */
val BudgetSnapshot.tileSubtitle: BudgetLine
    get() = when (status) {
        BudgetStatus.OnTrack, BudgetStatus.AbovePace, BudgetStatus.Fresh -> BudgetLine(text = span.leftFor)
        BudgetStatus.NearLimit -> BudgetLine(strong = span.leftFor)
        BudgetStatus.Over -> BudgetLine(text = t("over · resets %@", span.resetText()))
        BudgetStatus.Ended -> BudgetLine(text = if (isOver) t("over in %@", span.name()) else t("under in %@", span.name()))
    }

fun BudgetSnapshot.overallLine(f: BudgetMoney): BudgetLine {
    val day = span.frame == BudgetPeriod.Day
    return when (status) {
        BudgetStatus.OnTrack, BudgetStatus.AbovePace, BudgetStatus.Fresh -> BudgetLine(text = if (day) span.toGo else perDayPhrase(f))
        BudgetStatus.NearLimit -> BudgetLine(t("Close to limit"), if (day) "" else " · " + t("%@ a day", f.whole(perDay)))
        BudgetStatus.Ended -> BudgetLine(text = "Spent ${f.money(spent)} of ${f.whole(amount)} in ${span.name()}")
        BudgetStatus.Over -> BudgetLine(text = "Spent ${f.money(spent)} of ${f.whole(amount)} · resets ${span.resetText()}")
    }
}

/** Over the detail's bars: what's left to spend a day, or when an overspent budget resets. Null once it's ended. */
fun BudgetSnapshot.chartLabel(f: BudgetMoney): String? = when (status) {
    BudgetStatus.Over -> t("Resets %@", span.resetText())
    BudgetStatus.Ended -> null
    else -> perDayPhrase(f)
}

private val HALF_CENT = BigDecimal("0.005")

/** "+$42 rolled over", or "Leftover rolls over Monday"; null when the budget doesn't roll over into this period. */
fun BudgetSnapshot.rolloverText(f: BudgetMoney): String? {
    val carry = carryIn ?: return null
    return when {
        carry >= HALF_CENT -> t("+%@ rolled over", f.money(carry))
        carry <= HALF_CENT.negate() -> t("−%@ rolled over", f.money(carry))
        span.isCurrent -> t("Leftover rolls over %@", span.resetText())
        else -> t("Nothing rolled over")
    }
}

/** "$460 budget + $293 = $753", when something rolled in. */
fun BudgetSnapshot.rolloverSummary(f: BudgetMoney): String? {
    val carry = carryIn?.takeIf { it.abs() >= HALF_CENT } ?: return null
    val total = (if (amount.signum() < 0) "−" else "") + f.money(amount)
    return t("%@ budget %@ %@ = %@", f.whole(base), if (carry.signum() < 0) "−" else "+", f.money(carry), total)
}

// Rollover

/**
 * Carries what's left, or overspent, in each period into the next (iOS `BudgetRollover`). Nothing is stored per
 * period: from [anchor] on, each period adds [amount] and each expense takes from it, so what carries into a
 * period is `balance + periods since anchor × amount − spent since anchor`. Edits that change the budget's shape
 * lock the carry so far into [balance] and move [anchor] to the then current period (see [RolloverChange]).
 */
data class BudgetRollover(val frame: BudgetPeriod, val amount: BigDecimal, val anchor: LocalDate, val balance: BigDecimal, val lastDay: Boolean = anchor.startsOnLastDay) {
    /** What carries into the period starting on [start]; null when that's before the anchor. */
    fun carryIn(start: LocalDate, spentSinceAnchor: BigDecimal): BigDecimal? =
        frame.periodsBetween(anchor, start, lastDay)?.let { balance + amount * BigDecimal(it) - spentSinceAnchor }
}

fun Budget.rollover(zone: ZoneId): BudgetRollover? {
    val anchor = rolloverAnchor?.takeIf { rolloverEnabled } ?: return null
    return BudgetRollover(period, amount, anchor.atZone(zone).toLocalDate(), rolloverBalance, start.atZone(zone).toLocalDate().startsOnLastDay)
}

/** How saving an edited budget changes its rollover (iOS `RolloverChange`). */
enum class RolloverChange {
    Unchanged,
    /** A new budget, or one turning rollover on: it starts with the current period. */
    Start,
    /** Rollover is turned off and the carry is cleared. */
    Stop,
    /** The period, category or accounts changed: the carry is cleared and rollover starts again now. */
    Reset,
    /** The amount or start day changed: the carry so far is kept, and the new settings apply from now. */
    LockIn;

    companion object {
        fun of(wasEnabled: Boolean, isEnabled: Boolean, isNew: Boolean, typeChanged: Boolean, categoryChanged: Boolean, amountChanged: Boolean, startChanged: Boolean) = when {
            !wasEnabled -> if (isEnabled) Start else Unchanged
            !isEnabled -> Stop
            isNew -> Start
            typeChanged || categoryChanged -> Reset
            amountChanged || startChanged -> LockIn
            else -> Unchanged
        }
    }
}

/** [budget] with [change] applied; [currentStart] is the current period's start, [carry] what rolled into it before. */
fun RolloverChange.applied(budget: Budget, currentStart: Instant, carry: BigDecimal): Budget = when (this) {
    RolloverChange.Unchanged -> budget
    RolloverChange.Start, RolloverChange.Reset -> budget.copy(rolloverEnabled = true, rolloverAnchor = currentStart, rolloverBalance = BigDecimal.ZERO)
    RolloverChange.Stop -> budget.copy(rolloverEnabled = false, rolloverAnchor = null, rolloverBalance = BigDecimal.ZERO)
    RolloverChange.LockIn -> budget.copy(rolloverEnabled = true, rolloverAnchor = currentStart, rolloverBalance = carry)
}

// Spending

/** The budget's accounts that still exist; null, every account, when it counts all of them or none are left. */
fun Budget.scope(accountIds: Set<String>): Set<String>? =
    accountScope?.filterTo(HashSet()) { it == Account.MAIN_ID || it in accountIds }?.takeIf { it.isNotEmpty() }

/** Spending the budget counts: expenses, not transfers, in its category (any, for the overall budget) and [scope]. */
private fun Budget.counts(transaction: Transaction, scope: Set<String>?) =
    !transaction.income && !transaction.isTransfer &&
        (categoryId == null || transaction.categoryId == categoryId) &&
        (scope == null || transaction.accountId in scope)

/** A budget in one period: its figures, the spending's conversion report, and the expenses it counts. */
data class BudgetFigures(val snapshot: BudgetSnapshot, val spending: MoneyTotal, val transactions: List<Transaction>)

/**
 * The budget's figures in [span]: expenses up to now, converted to the main currency, and what rolled in. [accountIds]
 * are the accounts that exist.
 */
fun budgetFigures(budget: Budget, transactions: List<Transaction>, span: BudgetSpan, accountIds: Set<String>, converter: CurrencyConverter): BudgetFigures {
    val scope = budget.scope(accountIds)
    val counted = transactions.filter { it.date <= span.now && budget.counts(it, scope) }
    val inSpan = counted.filter { it.date >= span.startTime && it.date < span.endTime }
    val spending = converter.total(inSpan.map { it.money })
    val carry = budget.rollover(span.zone)?.let { rollover ->
        val anchor = rollover.anchor.atStartOfDay(span.zone).toInstant()
        val spent = converter.total(counted.filter { it.date >= anchor && it.date < span.startTime }.map { it.money }).value
        rollover.carryIn(span.start, spent)
    }
    return BudgetFigures(BudgetSnapshot(budget.amount, spending.value, span, carry), spending, inSpan)
}

/** Part of a budget's bar or ring: a share of it, in a category's "#RRGGBB" [colour], or null for the rest. */
data class BudgetSegment(val id: String, val share: Double, val colour: String?)

/**
 * The overall budget's bar: budgeted categories in their own colour, largest first, then everything else as one
 * grey segment, as shares of [denominator].
 */
fun budgetSegments(transactions: List<Transaction>, budgeted: Map<String, Category>, denominator: BigDecimal, converter: CurrencyConverter): List<BudgetSegment> {
    if (denominator.signum() <= 0) return emptyList()
    val byCategory = LinkedHashMap<Category, BigDecimal>()
    var rest = BigDecimal.ZERO
    for (transaction in transactions) {
        val amount = converter.convert(transaction.amount, transaction.currency, transaction.date) ?: continue
        val category = transaction.categoryId?.let { budgeted[it] }
        if (category != null) byCategory.merge(category, amount, BigDecimal::add) else rest += amount
    }
    fun share(amount: BigDecimal) = amount.divide(denominator, MathContext.DECIMAL64).toDouble()
    return byCategory.entries.sortedByDescending { it.value }.map { BudgetSegment(it.key.id, share(it.value), it.key.colour) } +
        BudgetSegment("rest", share(rest), null)
}
