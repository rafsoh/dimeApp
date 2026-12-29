package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.currency.MoneyTotal
import java.math.BigDecimal
import java.math.MathContext
import java.math.RoundingMode
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import java.time.temporal.ChronoUnit

private val zero = BigDecimal.ZERO
private val halfCent = BigDecimal("0.005")
private val monthsPerPercent = BigDecimal(1200)

/** The balance in [converter]'s currency, which should be the account's own: see [ledgerConverter]. */
fun Account.ledgerBalance(
    transactions: Iterable<Transaction>,
    converter: CurrencyConverter,
    asOf: Instant,
): MoneyTotal {
    val total = converter.total(
        transactions.asSequence().filter { it.accountId == id && it.date <= asOf }.map { it.money }.asIterable(),
        signed = true,
    )
    return total.copy(value = startingBalance + total.value)
}

/** Budgets leave out spending from goals, which was set aside when it moved into the goal. */
fun List<Transaction>.withoutGoalSpending(accounts: List<Account>): List<Transaction> {
    val goals = accounts.filter { it.kind == AccountKind.Goal }.mapTo(HashSet()) { it.id }
    return filter { it.isTransfer || it.accountId !in goals }
}

data class SavingsProgress(
    val account: Account,
    val balance: MoneyTotal,
    val amount: BigDecimal,
    val remaining: BigDecimal,
    val share: Float,
    val reached: Boolean,
    val overdue: Boolean = false,
    val perMonth: BigDecimal? = null,
    val projection: DebtProjection? = null,
    /** The goal's or debt's own currency, which every amount here is in. */
    val currency: String,
) {
    val done get() = reached && !account.repeatsMonthly
}

/** How a goal or debt is doing, in its own currency. [mainConverter] converts into the main one. */
fun savingsProgress(
    account: Account,
    transactions: List<Transaction>,
    mainConverter: CurrencyConverter,
    now: Instant,
    zone: ZoneId,
): SavingsProgress {
    val converter = account.ledgerConverter(mainConverter)
    val balance = account.ledgerBalance(transactions, converter, now)
    if (account.kind == AccountKind.Debt) {
        val owed = balance.value.negate().max(zero)
        val borrowed = account.targetAmount.max(owed)
        val paidOff = owed < halfCent && balance.report.isComplete
        return SavingsProgress(
            account, balance, owed, owed, if (paidOff) 1f else share(borrowed - owed, borrowed), paidOff,
            projection = debtProjection(owed, account.interestRate, account.paymentAmount).takeIf { balance.report.isComplete },
            currency = converter.mainCurrency,
        )
    }

    val today = now.atZone(zone).toLocalDate()
    val month = today.withDayOfMonth(1).atStartOfDay(zone).toInstant()
    val monthly = if (account.repeatsMonthly) converter.total(
        transactions.filter { it.accountId == account.id && it.date >= month && it.date <= now }.map { it.money }, signed = true,
    ) else balance
    val target = account.targetAmount
    val remaining = if (target > zero) (target - monthly.value).max(zero) else zero
    val reached = target > zero && remaining < halfCent && monthly.report.isComplete
    val deadline = account.targetDate?.atZone(zone)?.toLocalDate().takeUnless { account.repeatsMonthly }
    val overdue = deadline != null && deadline < today && !reached
    val perMonth = deadline?.takeUnless { reached }?.let { savingsPerMonth(remaining, today, it) }
    return SavingsProgress(account, balance, monthly.value, remaining, share(monthly.value, target), reached, overdue, perMonth, currency = converter.mainCurrency)
}

internal fun savingsPerMonth(remaining: BigDecimal, today: LocalDate, deadline: LocalDate): BigDecimal? {
    if (deadline < today) return null
    val months = ChronoUnit.MONTHS.between(YearMonth.from(today), YearMonth.from(deadline)).coerceAtLeast(1)
    return remaining.divide(BigDecimal.valueOf(months), MathContext.DECIMAL64)
}

data class DebtProjection(val months: Int, val interest: BigDecimal) {
    fun payoffDate(from: LocalDate): LocalDate = from.plusMonths(months.toLong())
}

fun debtProjection(owed: BigDecimal, yearlyRate: BigDecimal, payment: BigDecimal): DebtProjection? {
    if (owed < halfCent) return DebtProjection(0, zero)
    if (payment <= zero) return null
    val rate = yearlyRate.max(zero).divide(monthsPerPercent, MathContext.DECIMAL64)
    var balance = owed
    var interest = zero
    for (month in 1..1200) {
        val charge = balance.multiply(rate, MathContext.DECIMAL64)
        if (payment <= charge) return null
        interest += charge
        balance += charge - payment
        if (balance < halfCent) return DebtProjection(month, interest)
    }
    return null
}

/** [amount] of [from] in [to] at the rate on [on], rounded to what the currency has; null without a rate. */
fun CurrencyConverter.rounded(amount: BigDecimal, from: String, to: String, on: Instant): BigDecimal? =
    converting(to).convert(amount, from, on)?.setScale(Money.fractionDigits(to), RoundingMode.HALF_UP)

fun monthlyDebtInterest(owed: BigDecimal, yearlyRate: BigDecimal, currency: String): BigDecimal =
    owed.max(zero).multiply(yearlyRate.max(zero))
        .divide(monthsPerPercent, Money.fractionDigits(currency), RoundingMode.HALF_UP)

private fun share(value: BigDecimal, target: BigDecimal): Float =
    if (target <= zero) 0f else value.max(zero).min(target).divide(target, MathContext.DECIMAL64).toFloat()
