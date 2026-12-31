package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import java.math.BigDecimal
import java.math.MathContext
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/** Where a goal or debt is heading (iOS `InsightsPace.State`). Amounts are in its own currency. */
sealed interface PaceState {
    /** Going in fast enough to reach the target by its deadline. [monthsEarly] counts calendar months. */
    data class OnTrack(val reach: LocalDate, val perMonth: BigDecimal, val monthsEarly: Int) : PaceState
    /** Too slow for the deadline. Without a [reach], it's over 50 years away. */
    data class Behind(val reach: LocalDate?, val perMonth: BigDecimal, val monthsLate: Int) : PaceState
    /** Nothing in it and nothing going in. [needed] a month, with a deadline. */
    data class NotStarted(val needed: BigDecimal?) : PaceState
    /** Something in it, nothing going in lately; [isRecent] when money did go in lately, but more came back out. */
    data class Paused(val lastIn: LocalDate?, val isRecent: Boolean) : PaceState
    /** The deadline went by first. */
    data class Overdue(val reach: LocalDate?, val perMonth: BigDecimal?) : PaceState
    /** [monthsEarly] is below zero when it was late, and null without a deadline. */
    data class Reached(val on: LocalDate, val monthsEarly: Int?) : PaceState
    /** No deadline, adding. */
    data class Adding(val reach: LocalDate?, val perMonth: BigDecimal) : PaceState
    /** A monthly goal's month so far, and how the months before it went: [met] of the last [of]. */
    data class Month(val saved: BigDecimal, val daysLeft: Int, val met: Int, val of: Int) : PaceState
    data class MonthDone(val saved: BigDecimal, val streak: Int, val met: Int, val of: Int) : PaceState
    data class Debt(val payoff: LocalDate, val payment: BigDecimal, val interest: BigDecimal) : PaceState
    data class PaidOff(val lastPayment: LocalDate) : PaceState
}

/** A monthly goal's month in the Pace card's strip. */
data class PaceMonth(val month: YearMonth, val share: Float, val isCurrent: Boolean)

/** The Pace card: where the goal or debt Insights shows is heading, in the period in progress. */
data class InsightsPace(
    val account: Account,
    val state: PaceState,
    /** What a goal saves up to, or each month's amount; what a debt borrowed. */
    val target: BigDecimal,
    /** Still to save, or to pay off. */
    val remaining: BigDecimal,
    /** How far along it is, 0 to 1. */
    val share: Float,
    /** Where it gets to by the deadline at this pace, 0 to 1, at least [share]. */
    val projected: Float = share,
    val deadline: LocalDate? = null,
    /** A monthly goal's last six months, this one last. Empty for anything else. */
    val months: List<PaceMonth> = emptyList(),
) {
    val isDebt get() = account.kind == AccountKind.Debt
    val isDone get() = state is PaceState.Reached || state is PaceState.MonthDone || state is PaceState.PaidOff
}

/**
 * Null when there's nothing to plan with: a goal without an amount, or a debt without what was borrowed, without a monthly
 * payment, or with one that doesn't cover the interest.
 */
internal fun insightsPace(account: Account, all: List<Transaction>, mainConverter: CurrencyConverter, now: Instant, zone: ZoneId): InsightsPace? {
    if (account.kind == AccountKind.Everyday || account.targetAmount.signum() <= 0) return null
    val converter = account.ledgerConverter(mainConverter)
    val entries = all.filter { it.accountId == account.id && it.date <= now }.sortedBy { it.date }
        .map { PaceEntry(it, it.date.atZone(zone).toLocalDate(), converter.total(listOf(it.money), signed = true).value) }
    val progress = savingsProgress(account, all, converter, now, zone)
    val today = now.atZone(zone).toLocalDate()
    return when {
        account.kind == AccountKind.Debt -> debtPace(account, progress, entries, today)
        account.repeatsMonthly -> monthlyPace(account, progress, entries, today, zone)
        else -> goalPace(account, progress, entries, converter, now, zone)
    }
}

/** A transaction of the goal or debt; what goes in is above zero. */
private class PaceEntry(val transaction: Transaction, val day: LocalDate, val value: BigDecimal)

private fun List<PaceEntry>.nets(): Map<YearMonth, BigDecimal> =
    groupBy { YearMonth.from(it.day) }.mapValues { (_, entries) -> entries.fold(BigDecimal.ZERO) { sum, it -> sum + it.value } }

private fun debtPace(account: Account, progress: SavingsProgress, entries: List<PaceEntry>, today: LocalDate): InsightsPace? {
    val state = if (progress.reached) {
        PaceState.PaidOff((entries.lastOrNull { it.transaction.income } ?: return null).day)
    } else {
        val projection = progress.projection.takeIf { account.paymentAmount.signum() > 0 } ?: return null
        PaceState.Debt(projection.payoffDate(today), account.paymentAmount, projection.interest)
    }
    return InsightsPace(account, state, account.targetAmount.max(progress.remaining), progress.remaining, progress.share)
}

private fun goalPace(account: Account, progress: SavingsProgress, entries: List<PaceEntry>, converter: CurrencyConverter, now: Instant, zone: ZoneId): InsightsPace? {
    val today = now.atZone(zone).toLocalDate()
    val target = account.targetAmount
    val deadline = account.targetDate?.atZone(zone)?.toLocalDate()
    fun result(state: PaceState, projected: Float = progress.share) =
        InsightsPace(account, state, target, progress.remaining, progress.share, maxOf(projected, progress.share), deadline)

    if (progress.reached) {
        // The last time it went from short of the target to the target.
        var running = account.startingBalance
        var reachedOn: LocalDate? = null
        for (entry in entries) {
            val wasShort = running < target - HALF_A_CENT
            running += entry.value
            if (running < target - HALF_A_CENT) reachedOn = null else if (wasShort) reachedOn = entry.day
        }
        val on = reachedOn ?: account.createdAt.atZone(zone).toLocalDate()
        return result(PaceState.Reached(on, deadline?.let { if (on <= it) monthsBetween(on, it) else -maxOf(1, monthsBetween(it, on)) }))
    }

    val schedule = schedule(entries, converter, now, zone)
    val projection = schedule?.project(progress.remaining, deadline, today)
    if (progress.overdue) return result(PaceState.Overdue(projection?.reach, schedule?.monthly))

    if (schedule == null || projection == null) {
        if (progress.balance.value < HALF_A_CENT) {
            // What each month from this one to the deadline would take, going in at its end.
            val months = deadline?.let { monthsBetween(today, it) + if (it == YearMonth.from(it).atEndOfMonth()) 1 else 0 } ?: 0
            return result(PaceState.NotStarted(if (months > 0) progress.remaining.divide(BigDecimal(months), MathContext.DECIMAL64) else null))
        }
        // When money last went in, and whether that was in the months the pace looks at.
        val lastIn = entries.lastOrNull { it.value > HALF_A_CENT }?.day
        return result(PaceState.Paused(lastIn, isRecent = lastIn != null && lastIn >= today.withDayOfMonth(1).minusMonths(3)))
    }

    if (deadline == null) return result(PaceState.Adding(projection.reach, schedule.monthly))
    val projected = (progress.balance.value + projection.byDeadline).divide(target, MathContext.DECIMAL64).toFloat().coerceIn(0f, 1f)
    val reach = projection.reach
    if (reach != null && reach <= deadline) return result(PaceState.OnTrack(reach, schedule.monthly, monthsBetween(reach, deadline)), projected)
    return result(PaceState.Behind(reach, schedule.monthly, reach?.let { maxOf(1, monthsBetween(deadline, it)) } ?: 0), projected)
}

private fun monthlyPace(account: Account, progress: SavingsProgress, entries: List<PaceEntry>, today: LocalDate, zone: ZoneId): InsightsPace {
    val target = account.targetAmount
    val nets = entries.nets()
    val thisMonth = YearMonth.from(today)
    val first = YearMonth.from(listOfNotNull(entries.firstOrNull()?.day, account.createdAt.atZone(zone).toLocalDate(), today).min())
    fun met(month: YearMonth) = (nets[month] ?: BigDecimal.ZERO) >= target - HALF_A_CENT

    // Up to six months, this one last, from the first month anything went in.
    val months = generateSequence(maxOf(first, thisMonth.minusMonths(5))) { it.plusMonths(1) }.takeWhile { it <= thisMonth }.toList()
    val before = months.dropLast(1)
    val metBefore = before.count(::met)
    val state = if (progress.reached) {
        // Months in a row, this one included, as far back as anything went in.
        val streak = 1 + generateSequence(thisMonth.minusMonths(1)) { it.minusMonths(1) }.takeWhile { it >= first && met(it) }.count()
        PaceState.MonthDone(progress.amount, streak, metBefore, before.size)
    } else {
        val daysLeft = ChronoUnit.DAYS.between(today, thisMonth.plusMonths(1).atDay(1)).toInt()
        PaceState.Month(progress.amount.max(BigDecimal.ZERO), maxOf(1, daysLeft), metBefore, before.size)
    }
    val strip = months.map { month ->
        val saved = nets[month] ?: BigDecimal.ZERO
        PaceMonth(month, saved.divide(target, MathContext.DECIMAL64).toFloat().coerceIn(0f, 1f), month == thisMonth)
    }
    return InsightsPace(account, state, target, progress.remaining, progress.share, months = strip)
}

/** What goes in from here on: [amount] on [first] and each [next] day after it, [monthly] on average. */
private class Schedule(val first: LocalDate, val amount: BigDecimal, val monthly: BigDecimal, val next: (LocalDate) -> LocalDate) {
    /** When the last of what's needed goes in, or null when that's over 50 years away, and what goes in by the deadline. */
    class Projection(val reach: LocalDate?, val byDeadline: BigDecimal)

    fun project(remaining: BigDecimal, deadline: LocalDate?, today: LocalDate): Projection {
        val limit = today.plusYears(50)
        var total = BigDecimal.ZERO
        var byDeadline = BigDecimal.ZERO
        var reach: LocalDate? = null
        var date = first
        while (date < limit) {
            total += amount
            if (deadline != null && date <= deadline) byDeadline = total
            if (reach == null && total >= remaining - HALF_A_CENT) reach = date
            if (reach != null && (deadline == null || date > deadline)) break
            date = next(date)
        }
        return Projection(reach, byDeadline)
    }
}

/**
 * The goal's own repeating transfer in if it has one, else what went in less what came out over the last three months, and
 * this one if anything has gone in yet, at the end of each month. Null when that's nothing.
 */
private fun schedule(entries: List<PaceEntry>, converter: CurrencyConverter, now: Instant, zone: ZoneId): Schedule? {
    entries.lastOrNull { it.transaction.income && it.transaction.isTransfer && it.transaction.repeat != null }?.let { entry ->
        val charge = recurringCharge(entry.transaction, converter, now, zone)
        val amount = charge.amount
        if (amount != null && amount > HALF_A_CENT && charge.monthly > HALF_A_CENT) {
            return Schedule(charge.next, amount, charge.monthly) { Recurrence.next(it, entry.transaction.repeat!!) ?: LocalDate.MAX }
        }
    }

    val firstMonth = YearMonth.from((entries.firstOrNull() ?: return null).day)
    val nets = entries.nets()
    val thisMonth = YearMonth.from(now.atZone(zone))
    val countsThisMonth = (nets[thisMonth] ?: BigDecimal.ZERO) > HALF_A_CENT
    val from = maxOf(thisMonth.minusMonths(3), firstMonth)
    val last = if (countsThisMonth) thisMonth else thisMonth.minusMonths(1)
    val months = ChronoUnit.MONTHS.between(from, last) + 1
    if (months <= 0) return null
    val total = nets.filterKeys { it in from..last }.values.fold(BigDecimal.ZERO, BigDecimal::add)
    val monthly = total.divide(BigDecimal(months), MathContext.DECIMAL64)
    if (monthly <= HALF_A_CENT) return null
    // The end of this month if nothing's gone in yet, else of the next.
    return Schedule(last.plusMonths(1).atEndOfMonth(), monthly, monthly) { YearMonth.from(it).plusMonths(1).atEndOfMonth() }
}

/** Calendar months between the two days' months. */
private fun monthsBetween(from: LocalDate, to: LocalDate): Int = ChronoUnit.MONTHS.between(YearMonth.from(from), YearMonth.from(to)).toInt()
