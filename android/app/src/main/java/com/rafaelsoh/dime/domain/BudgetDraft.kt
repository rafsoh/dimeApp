package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Budget
import com.rafaelsoh.dime.data.db.BudgetPeriod
import com.rafaelsoh.dime.data.db.newId
import com.rafaelsoh.dime.data.db.normalized
import com.rafaelsoh.dime.t
import java.math.BigDecimal
import java.math.MathContext
import java.text.NumberFormat
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.format.TextStyle
import java.util.Currency
import java.util.Locale

/** A budget being made or edited (iOS `BrandNewBudgetView`'s state), read as a sentence. */
data class BudgetDraft(
    val entry: AmountEntry,
    /** The overall budget rather than a category's. */
    val overall: Boolean = false,
    val categoryId: String? = null,
    val period: BudgetPeriod = BudgetPeriod.Month,
    /** A weekly budget's first day, as iOS numbers them: 1 Sunday … 7 Saturday. */
    val weekday: Int = 1,
    /** A monthly budget's first day, 1…28, or [LAST_DAY_OF_MONTH]. */
    val monthDay: Int = 1,
    /** A yearly budget's first day. */
    val yearStart: LocalDate,
    val rollover: Boolean = false,
    /** The accounts it counts, as [Budget.accountScope]; null for every account. */
    val accounts: Set<String>? = null,
) {
    val missingAmount get() = entry.amount.signum() == 0
    val missingCategory get() = !overall && categoryId == null

    /** The start of the period [today] is in, with these settings. */
    fun start(today: LocalDate): LocalDate = when (period) {
        BudgetPeriod.Day -> today
        BudgetPeriod.Week -> today.minusDays(((today.dayOfWeek.iosWeekday - weekday + 7) % 7).toLong())
        BudgetPeriod.Month -> if (monthDay == LAST_DAY_OF_MONTH) {
            val month = YearMonth.from(today)
            val current = if (month.atEndOfMonth() == today) month else month.minusMonths(1)
            // 28 February could be the 28th too, so the period before it stands in: 31 January can only be the last day.
            (if (current.lengthOfMonth() > 28) current else current.minusMonths(1)).atEndOfMonth()
        } else today.withDayOfMonth(monthDay).let { if (it > today) it.minusMonths(1) else it }
        BudgetPeriod.Year -> yearStart
    }

    /** The accounts after a tap on [id]'s tile. The last one picked stays: a budget counts at least one. */
    fun toggling(id: String): BudgetDraft {
        val picked = accounts.orEmpty()
        return copy(accounts = if (id !in picked) picked + id else if (picked.size > 1) picked - id else picked)
    }

    /**
     * The accounts to save, given the ones it can count: every one of them picked is saved as all, so accounts added
     * later count too.
     */
    fun savedAccounts(choices: Collection<String>): Set<String>? =
        accounts?.filterTo(LinkedHashSet()) { it in choices }?.takeIf { it.isNotEmpty() && it.size < choices.distinct().size }

    /** How saving changes [original]'s rollover, where [today] is. [choices] are the accounts it can count. */
    fun rolloverChange(original: Budget?, today: LocalDate, zone: ZoneId, choices: Collection<String>? = null): RolloverChange {
        original ?: return if (rollover) RolloverChange.Start else RolloverChange.Unchanged
        return RolloverChange.of(
            wasEnabled = original.rolloverEnabled,
            isEnabled = rollover,
            isNew = false,
            typeChanged = original.period != period,
            // Counting other accounts changes what was spent before, as another category would.
            categoryChanged = (original.categoryId != null && original.categoryId != categoryId) || accountsChanged(original, choices),
            amountChanged = original.amount.compareTo(entry.amount) != 0,
            startChanged = original.currentStart(today, zone) != period.startOfPeriod(start(today), today),
        )
    }

    /** Whether saving changes which accounts count. */
    fun accountsChanged(original: Budget, choices: Collection<String>?): Boolean =
        choices != null && original.scope(choices.toSet()) != savedAccounts(choices)

    /** What to save: [original] edited, or a new budget. [carry] is what rolled into [original]'s current period. */
    fun toBudget(original: Budget?, today: LocalDate, zone: ZoneId, carry: BigDecimal, choices: Collection<String>? = null): Budget {
        val start = start(today)
        val base = original ?: Budget(id = if (overall) Budget.OVERALL_ID else newId(), amount = entry.amount, period = period, start = start.atStartOfDay(zone).toInstant())
        val edited = base.copy(
            categoryId = if (overall) null else categoryId,
            amount = entry.amount.normalized(),
            period = period,
            start = start.atStartOfDay(zone).toInstant(),
            accountScope = if (choices == null) base.accountScope else savedAccounts(choices),
        )
        val currentStart = period.startOfPeriod(start, today).atStartOfDay(zone).toInstant()
        val change = rolloverChange(original, today, zone, choices)
        return change.applied(edited, currentStart, if (change == RolloverChange.LockIn) carry else BigDecimal.ZERO)
    }

    /** "≈ $15 a day", for budgets longer than a day. */
    fun perDayHint(currency: String, locale: Locale = Locale.getDefault()): String? {
        val days = when (period) {
            BudgetPeriod.Day -> return null
            BudgetPeriod.Week -> 7
            BudgetPeriod.Month -> 30
            BudgetPeriod.Year -> 365
        }
        if (missingAmount) return null
        val average = entry.amount.divide(BigDecimal(days), MathContext.DECIMAL64)
        val formatter = NumberFormat.getCurrencyInstance(locale).apply {
            runCatching { this.currency = Currency.getInstance(currency) }
            minimumFractionDigits = 0
            maximumFractionDigits = if (average < BigDecimal.TEN) 2 else 0
        }
        return t("≈ %@ a day", formatter.format(average))
    }

    /** The sentence's amount: as typed while [typing] or while it's zero, else "$460" or "$12.50". */
    fun amountText(currency: String, typing: Boolean, locale: Locale = Locale.getDefault()): String {
        if (typing || missingAmount) return Money.layout(currency, locale).string(entry.text.replace('.', java.text.DecimalFormatSymbols.getInstance(locale).decimalSeparator))
        val cents = entry.amount.stripTrailingZeros().scale() > 0
        return NumberFormat.getCurrencyInstance(locale).apply {
            runCatching { this.currency = Currency.getInstance(currency) }
            minimumFractionDigits = if (cents) 2 else 0
            maximumFractionDigits = if (cents) 2 else 0
        }.format(entry.amount)
    }

    /** "day", "week" … after "every" (iOS's "weekNewBudget" and so on). */
    val periodText: String
        get() = when (period) {
            BudgetPeriod.Day -> t("day")
            BudgetPeriod.Week -> t("weekNewBudget")
            BudgetPeriod.Month -> t("monthNewBudget")
            BudgetPeriod.Year -> t("yearNewBudget")
        }

    /** After "starting": a weekday, "the 1st", or a date. Empty for daily budgets, which have no start. */
    fun startText(locale: Locale = Locale.getDefault()): String = when (period) {
        BudgetPeriod.Day -> ""
        BudgetPeriod.Week -> weekdayName(weekday, locale)
        BudgetPeriod.Month -> monthDayText(monthDay)
        BudgetPeriod.Year -> yearStart.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale))
    }

    companion object {
        private fun defaultMonthDay(periods: PeriodSettings) =
            if (periods.firstDayOfMonth == LAST_DAY_OF_MONTH) LAST_DAY_OF_MONTH else periods.firstDayOfMonth.coerceIn(1, 28)

        fun new(currency: String, decimalPoint: Boolean, today: LocalDate, periods: PeriodSettings) = BudgetDraft(
            entry = AmountEntry(Money.fractionDigits(currency), decimalPoint),
            weekday = periods.firstWeekday.coerceIn(1, 7),
            monthDay = defaultMonthDay(periods),
            yearStart = today,
        )

        fun of(budget: Budget, currency: String, decimalPoint: Boolean, today: LocalDate, zone: ZoneId, periods: PeriodSettings): BudgetDraft {
            val start = budget.anchored(periods, zone).start.atZone(zone).toLocalDate()
            return new(currency, decimalPoint, today, periods).copy(
                entry = AmountEntry.of(budget.amount, Money.fractionDigits(currency), decimalPoint),
                overall = budget.isOverall,
                categoryId = budget.categoryId,
                period = budget.period,
                weekday = if (budget.period == BudgetPeriod.Week) start.dayOfWeek.iosWeekday else periods.firstWeekday.coerceIn(1, 7),
                monthDay = when {
                    budget.period != BudgetPeriod.Month -> defaultMonthDay(periods)
                    start.startsOnLastDay -> LAST_DAY_OF_MONTH
                    else -> start.dayOfMonth.coerceAtMost(28)
                },
                yearStart = if (budget.period == BudgetPeriod.Year) start else today,
                rollover = budget.rolloverEnabled,
                accounts = budget.accountScope,
            )
        }
    }
}

/** The start of the period [today] is in. */
fun Budget.currentStart(today: LocalDate, zone: ZoneId): LocalDate = period.startOfPeriod(start.atZone(zone).toLocalDate(), today)

/** iOS numbers weekdays 1 Sunday … 7 Saturday. */
val DayOfWeek.iosWeekday get() = value % 7 + 1

fun weekdayName(iosWeekday: Int, locale: Locale = Locale.getDefault()): String =
    DayOfWeek.SUNDAY.plus(iosWeekday - 1L).getDisplayName(TextStyle.FULL, locale)

/** A monthly budget's start in its sentence: "the 1st", or "last day of month". */
fun monthDayText(day: Int): String =
    if (day == LAST_DAY_OF_MONTH) t("Last day of month").replaceFirstChar { it.lowercase() } else "the ${ordinal(day)}"

/** "1st", "22nd", "13th". English, as the strings around it are for now. */
fun ordinal(day: Int): String = day.toString() + when {
    day % 100 in 11..13 -> "th"
    day % 10 == 1 -> "st"
    day % 10 == 2 -> "nd"
    day % 10 == 3 -> "rd"
    else -> "th"
}

/** The period menu's "Daily", "Weekly", "Monthly" or "Yearly" (iOS `BudgetTimeFrame`). */
val BudgetPeriod.adjective: String
    get() = when (this) {
        BudgetPeriod.Day -> t("Daily")
        BudgetPeriod.Week -> t("Weekly")
        BudgetPeriod.Month -> t("Monthly")
        BudgetPeriod.Year -> t("Yearly")
    }

/** The alert before saving an edit that starts, stops or changes rollover (iOS `RolloverNotice`). */
data class RolloverNotice(val title: String, val message: String, val confirm: String, val destructive: Boolean)

/**
 * What to tell the person before saving [draft] over [original]; null when there's nothing to say, as for a new
 * budget, or when no carry would be lost or moved. [carry] is what rolled into [original]'s current period.
 */
fun rolloverNotice(draft: BudgetDraft, original: Budget?, carry: BigDecimal, today: LocalDate, zone: ZoneId, money: BudgetMoney, choices: Collection<String>? = null): RolloverNotice? {
    original ?: return null
    val hasCarry = carry.abs() >= BigDecimal("0.005")
    val carryPhrase = if (carry.signum() < 0) t("%@ overspend", money.money(carry)) else t("%@ left over", money.money(carry))
    val currentStart = original.currentStart(today, zone).atStartOfDay(zone).toInstant()
    // Rollover that began this period has nothing earlier to keep or lose.
    val startedThisPeriod = original.rolloverAnchor?.let { it >= currentStart } ?: false
    val typeChanged = original.period != draft.period
    val categoryChanged = original.categoryId != null && original.categoryId != draft.categoryId

    return when (draft.rolloverChange(original, today, zone, choices)) {
        RolloverChange.Unchanged -> null
        RolloverChange.Start -> RolloverNotice(
            t("Rollover starts this period"),
            t("What's left at the end of this period, or overspent, carries into the next one. Earlier periods aren't counted."),
            t("Turn On Rollover"),
            destructive = false,
        )
        RolloverChange.Stop -> RolloverNotice(
            t("Turn off rollover?"),
            if (hasCarry) t("The %@ from earlier periods will be cleared. Turning rollover back on starts fresh.", carryPhrase)
            else t("Leftovers will stop carrying over. Turning rollover back on starts fresh."),
            t("Turn Off"),
            destructive = true,
        )
        RolloverChange.Reset -> if (!hasCarry && startedThisPeriod) null else RolloverNotice(
            t("Reset rollover?"),
            when {
                hasCarry && typeChanged -> t("Changing how often this budget repeats clears the %@ from earlier periods. Rollover starts again from this period.", carryPhrase)
                hasCarry && !categoryChanged -> t("Changing which accounts count clears the %@ from earlier periods. Rollover starts again from this period.", carryPhrase)
                hasCarry -> t("Changing the category clears the %@ from earlier periods. Rollover starts again from this period.", carryPhrase)
                typeChanged -> t("Changing how often this budget repeats restarts rollover from this period.")
                !categoryChanged -> t("Changing which accounts count restarts rollover from this period.")
                else -> t("Changing the category restarts rollover from this period.")
            },
            t("Save"),
            destructive = true,
        )
        RolloverChange.LockIn -> if (!hasCarry && startedThisPeriod) null else {
            val amountChanged = original.amount.compareTo(draft.entry.amount) != 0
            val startChanged = original.currentStart(today, zone) != draft.period.startOfPeriod(draft.start(today), today)
            val first = when {
                amountChanged && startChanged -> t("Your changes apply from this period on, and earlier periods keep their old settings.")
                amountChanged -> t("The new amount applies from this period on, and earlier periods keep the old one.")
                else -> t("The new reset day applies from this period on, and earlier periods keep the old one.")
            }
            RolloverNotice(
                t("Apply from this period?"),
                first + if (hasCarry) " " + t("The %@ from earlier periods is kept.", carryPhrase) else "",
                t("Save"),
                destructive = false,
            )
        }
    }
}
