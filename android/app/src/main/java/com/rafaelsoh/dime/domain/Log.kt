package com.rafaelsoh.dime.domain

import java.math.BigDecimal
import com.rafaelsoh.dime.domain.currency.ConversionReport
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.currency.MoneyEntry
import com.rafaelsoh.dime.domain.currency.MoneyTotal
import com.rafaelsoh.dime.t
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

// The Log tab's logic (iOS LogView.swift): days, upcoming transactions and the header's totals.

val Transaction.isTransfer get() = transferId != null

val Transaction.money get() = MoneyEntry(id, amount, currency, date, income)

/**
 * Each transfer once, for lists that span every account: by its outgoing leg, or by its incoming leg when the
 * outgoing one isn't among these.
 */
fun List<Transaction>.oneLegPerTransfer(): List<Transaction> {
    val outgoing = mapNotNullTo(HashSet()) { it.transferId.takeIf { _ -> !it.income } }
    return filter { !it.income || it.transferId == null || it.transferId !in outgoing }
}

/**
 * The signed total of what isn't a transfer, which is neither spending nor income; null when there's nothing
 * else to total.
 */
fun signedTotal(transactions: List<Transaction>, converter: CurrencyConverter): MoneyTotal? =
    transactions.filter { !it.isTransfer }.takeIf { it.isNotEmpty() }?.let { counted ->
        converter.total(counted.map { it.money }, signed = true)
    }

/** One day of the log. */
data class LogDay(val day: LocalDate, val transactions: List<Transaction>, val total: MoneyTotal?)

/**
 * Transactions up to [now], by day, newest first, each transfer once. An account's own list [countsTransfers] in
 * its totals, since money did leave or reach it. A search [includesFuture] ones, which have no other list to be in.
 */
fun logDays(transactions: List<Transaction>, now: Instant, zone: ZoneId, converter: CurrencyConverter, countsTransfers: Boolean = false, includesFuture: Boolean = false): List<LogDay> =
    transactions
        .filter { includesFuture || it.date <= now }
        .sortedWith(compareByDescending<Transaction> { it.date }.thenBy { it.note })
        .groupBy { it.date.atZone(zone).toLocalDate() }
        .map { (day, list) ->
            val shown = list.oneLegPerTransfer()
            LogDay(day, shown, if (countsTransfers) converter.total(shown.map { it.money }, signed = true) else signedTotal(shown, converter))
        }

/** A repeating transaction at its next occurrence, or a transaction dated in the future. */
data class Upcoming(val transaction: Transaction, val day: LocalDate)

/**
 * The upcoming section, latest first: repeating transactions on their next day, and those dated after [now].
 * [soon] keeps the next two weeks only.
 */
fun upcoming(transactions: List<Transaction>, now: Instant, zone: ZoneId, soon: Boolean): List<Upcoming> {
    val cutoff = now.atZone(zone).toLocalDate().plusWeeks(2)
    return transactions
        .filter { it.repeat != null || it.date > now }
        .oneLegPerTransfer()
        .map { transaction ->
            val day = transaction.date.atZone(zone).toLocalDate()
            val repeat = transaction.repeat
            Upcoming(transaction, if (transaction.date > now || repeat == null) day else Recurrence.next(day, repeat) ?: day)
        }
        .filter { !soon || it.day < cutoff }
        .sortedWith(compareByDescending<Upcoming> { it.day }.thenByDescending { it.transaction.date })
}

/** The log header's time frame (iOS `logInsightsTimeFrame`). */
enum class LogTimeFrame(val raw: Int, val period: TimeFrame?) {
    Today(1, TimeFrame.Day), Week(2, TimeFrame.Week), Month(3, TimeFrame.Month), Year(4, TimeFrame.Year), AllTime(5, null);

    companion object {
        fun fromRaw(raw: Int) = entries.firstOrNull { it.raw == raw } ?: Week
    }
}

data class LogSummary(val net: MoneyTotal, val spent: MoneyTotal, val income: MoneyTotal)

/** The header's totals: what was logged from the start of [frame] up to [now], without transfers. */
fun logSummary(
    transactions: List<Transaction>,
    frame: LogTimeFrame,
    now: Instant,
    zone: ZoneId,
    periods: PeriodSettings,
    converter: CurrencyConverter,
): LogSummary {
    val start = frame.period?.let { Periods.containing(now.atZone(zone).toLocalDate(), it, periods).start.atStartOfDay(zone).toInstant() }
    val entries = transactions
        .filter { !it.isTransfer && it.date <= now && (start == null || it.date >= start) }
        .map { it.money }
    return LogSummary(
        net = converter.total(entries, signed = true),
        spent = converter.total(entries.filter { !it.income }),
        income = converter.total(entries.filter { it.income }),
    )
}

/** The log header's Balances: what's in each account (iOS `AccountBalancesSummary`). */
data class LogBalances(
    /** Everything together, in the main currency. */
    val netWorth: MoneyTotal,
    /** What's in Main and the everyday accounts, in the main currency; null without a goal or debt to set it apart from. */
    val cash: MoneyTotal?,
    /** Each account's own, by id, in its own currency. */
    val byAccount: Map<String, MoneyTotal>,
)

fun logBalances(accounts: List<Account>, transactions: List<Transaction>, converter: CurrencyConverter, now: Instant): LogBalances {
    val entries = transactions.groupBy { it.accountId }
    val own = accounts.associate { it.id to it.ledgerBalance(entries[it.id].orEmpty(), it.ledgerConverter(converter), now) }
    fun total(of: List<Account>) = of.map { converter.held(own.getValue(it.id), it.currency(converter.mainCurrency), now) }
        .fold(MoneyTotal(BigDecimal.ZERO, ConversionReport())) { sum, held -> MoneyTotal(sum.value + held.value, sum.report + held.report) }
    val everyday = accounts.filter { it.kind == AccountKind.Everyday }
    return LogBalances(total(accounts), if (everyday.size < accounts.size) total(everyday) else null, own)
}

/** A day's heading before it's upper-cased: "today", "yesterday", "Tue, 4 Feb", or "Tue, 4 Feb '24" in other years. */
fun dayLabel(day: LocalDate, today: LocalDate, locale: Locale = Locale.getDefault()): String = when {
    day == today -> t("today")
    day == today.minusDays(1) -> t("yesterday")
    day.year < today.year -> DateTimeFormatter.ofPattern("EEE, d MMM ''yy", locale).format(day)
    else -> DateTimeFormatter.ofPattern("EEE, d MMM", locale).format(day)
}
