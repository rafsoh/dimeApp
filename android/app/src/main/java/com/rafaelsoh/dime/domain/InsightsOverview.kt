package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.t
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

// Balances over a period, and what went into goals and debts in it (iOS `InsightsOverview` and `InsightsSetAside`).

/** One transfer in or out of the account Insights shows, with the account on its other side. A positive [amount] came in. */
data class InsightsTransfer(val id: String, val otherId: String?, val day: LocalDate, val amount: BigDecimal)

/**
 * One account in a period: its balance from start to end, and its transfers. Every transaction, transfers included,
 * counts towards the balance. Across every account: the net worth from start to end, without transfers.
 */
data class InsightsOverview(
    val startBalance: BigDecimal,
    val endBalance: BigDecimal,
    /** The balance at the start of the period, then at the end of each of its days or months up to now. */
    val line: List<BigDecimal>,
    /** The same across the whole of the last period; empty for a custom range, which has none. */
    val previousLine: List<BigDecimal>,
    /** Newest first; a balance adjustment moves the balance but isn't one. */
    val transfers: List<InsightsTransfer>,
    /** Transfers in and out, as the chart's bars. */
    val transfersIn: List<InsightsBucket>,
    val transfersOut: List<InsightsBucket>,
    /** What transfers moved in, less out, in the last period up to the same point; null when there were none. */
    val previousTransfersNet: BigDecimal?,
) {
    val transfersNet: BigDecimal get() = transfers.fold(BigDecimal.ZERO) { sum, it -> sum + it.amount }
}

/** The overview of [account], or of every one of [accounts] when it's null, in [converter]'s currency. */
internal fun insightsOverview(
    transactions: List<Transaction>,
    accounts: List<Account>,
    account: Account?,
    converter: CurrencyConverter,
    period: InsightsPeriod,
    now: Instant,
    zone: ZoneId,
    previousCutoff: Instant,
): InsightsOverview {
    val byId = accounts.associateBy { it.id }
    val today = now.atZone(zone).toLocalDate()
    val dates = period.dataDates
    val previous = if (period.comparesWithPrevious) period.shifted(-1) else null
    val previousDates = previous?.dataDates.orEmpty()

    // An account with a currency of its own counts at the latest rate, as the Log's net worth does.
    fun held(transaction: Transaction): BigDecimal {
        val currency = byId[transaction.accountId]?.currency(converter.mainCurrency) ?: converter.mainCurrency
        val amount = converter.heldAmount(transaction.money, currency, now) ?: BigDecimal.ZERO
        return if (transaction.income) amount else -amount
    }

    // Accounts start from what goals held and debts owed when they were added.
    val opening = (account?.let(::listOf) ?: accounts).fold(BigDecimal.ZERO) { sum, it ->
        sum + (converter.convert(it.startingBalance, it.currency(converter.mainCurrency), now) ?: BigDecimal.ZERO)
    }

    var beforePrevious = opening
    val movedBefore = MutableList(previousDates.size) { BigDecimal.ZERO }
    val moved = MutableList(dates.size) { BigDecimal.ZERO }
    val incoming = MutableList(dates.size) { BigDecimal.ZERO }
    val outgoing = MutableList(dates.size) { BigDecimal.ZERO }
    val transfers = mutableListOf<InsightsTransfer>()
    var previousTransfersNet: BigDecimal? = null
    val routes by lazy { transferRoutes(transactions) }

    for (transaction in transactions) {
        if (account != null && transaction.accountId != account.id) continue
        if (transaction.date >= now) continue
        val day = transaction.date.atZone(zone).toLocalDate()
        if (day >= period.end) continue
        val amount = held(transaction)
        // Across every account a transfer's two sides cancel out, so only one account lists them.
        val isTransfer = account != null && transaction.isTransferBetweenAccounts
        if (day >= period.start) {
            val index = dates.indexAt(day)
            moved[index] += amount
            if (!isTransfer) continue
            val route = routes[transaction.transferId]
            transfers += InsightsTransfer(transaction.id, if (transaction.income) route?.from else route?.to, day, amount)
            if (amount.signum() > 0) incoming[index] += amount else outgoing[index] -= amount
        } else if (previous != null && day >= previous.start) {
            movedBefore[previousDates.indexAt(day)] += amount
            if (isTransfer && transaction.date < previousCutoff) previousTransfersNet = (previousTransfersNet ?: BigDecimal.ZERO) + amount
        } else {
            beforePrevious += amount
        }
    }

    val previousLine = movedBefore.runningFold(beforePrevious, BigDecimal::add)
    val line = moved.take(dates.count { it <= today }).runningFold(previousLine.last(), BigDecimal::add)
    val order = transactions.associate { it.id to it.date }
    return InsightsOverview(
        startBalance = line.first(),
        endBalance = line.last(),
        line = line,
        previousLine = if (previous == null) emptyList() else previousLine,
        transfers = transfers.sortedByDescending { order[it.id] },
        transfersIn = period.bars(incoming, today),
        transfersOut = period.bars(outgoing, today),
        previousTransfersNet = previousTransfersNet,
    )
}

/** A goal or debt that moved forward in a period: what went in, in the main currency, and where it stood at the end. */
data class SetAsideItem(val account: Account, val amount: BigDecimal, val progress: SavingsProgress, val month: YearMonth?) {
    val done get() = progress.reached

    /**
     * The words under its name, with amounts in its own currency: "40% of $3,000", "Paid off". A monthly goal's say which
     * [month] the period ended in, unless it's this one.
     */
    fun status(formatter: InsightsFormatter, locale: Locale = Locale.getDefault()): String {
        val target = formatter.rounded(account.targetAmount)
        val percent = percentDone(progress.share)
        val monthName = month?.let { DateTimeFormatter.ofPattern("MMMM", locale).format(it) }
        return when {
            account.kind == AccountKind.Debt -> when {
                done -> t("Paid off")
                account.targetAmount.signum() > 0 -> t("%lld%% paid off", percent)
                else -> t("%@ left", formatter.rounded(progress.remaining))
            }
            account.targetAmount.signum() <= 0 -> t("%@ saved", formatter.rounded(progress.balance.value.max(BigDecimal.ZERO)))
            account.repeatsMonthly && done -> if (monthName == null) t("Done this month") else t("Done for %@", monthName)
            account.repeatsMonthly -> {
                val saved = formatter.rounded(progress.amount.max(BigDecimal.ZERO))
                if (monthName == null) t("%@ of %@ this month", saved, target) else t("%@ of %@ in %@", saved, target, monthName)
            }
            done -> t("Reached %@", target)
            else -> t("%lld%% of %@", percent, target)
        }
    }
}

/** Rounded down, so it doesn't say 100% before it's done. */
internal fun percentDone(share: Float): Int = (share.coerceIn(0f, 1f) * 100 + 0.0001f).toInt()

/**
 * What went into goals and debts in a period from everyday accounts: saved into a goal, or paid towards a debt. Transfers
 * only, so spending from a goal isn't counted here, and only the ones that moved forward are kept, largest first.
 */
data class InsightsSetAside(val items: List<SetAsideItem>) {
    val total: BigDecimal get() = items.fold(BigDecimal.ZERO) { sum, it -> sum + it.amount }

    /** "Goals", "Debts", or both, by what's in the card. */
    val title: String
        get() = when {
            items.all { it.account.kind == AccountKind.Goal } -> t("Goals")
            items.all { it.account.kind == AccountKind.Debt } -> t("Debts")
            else -> t("Goals & debts")
        }
}

/** Null when nothing went into a goal or a debt from [start] up to [end]: there's no card then. */
internal fun insightsSetAside(
    transactions: List<Transaction>,
    accounts: List<Account>,
    converter: CurrencyConverter,
    start: Instant,
    end: Instant,
    now: Instant,
    zone: ZoneId,
): InsightsSetAside? {
    val savings = accounts.filter { it.kind != AccountKind.Everyday }.associateBy { it.id }
    if (savings.isEmpty()) return null
    val legs = transactions.filter { it.accountId in savings && it.isTransferBetweenAccounts && it.date >= start && it.date < end }
    // Money moved from one goal or debt to another wasn't set aside from everyday accounts.
    val fromEveryday = legs.groupBy { it.transferId }.values.mapNotNull { it.singleOrNull() }
    // As it stood when the period ended, or now for the one in progress.
    val asOf = minOf(end.minusMillis(1), now)
    val month = YearMonth.from(asOf.atZone(zone)).takeIf { it != YearMonth.from(now.atZone(zone)) }
    val items = fromEveryday.groupBy { it.accountId }
        .mapValues { (_, items) -> converter.total(items.map { it.money }, signed = true).value }
        .filterValues { it >= HALF_A_CENT }
        .map { (id, amount) ->
            val account = savings.getValue(id)
            SetAsideItem(account, amount, savingsProgress(account, transactions, account.ledgerConverter(converter), asOf, zone), month)
        }
        .sortedByDescending { it.amount }
    return if (items.isEmpty()) null else InsightsSetAside(items)
}
