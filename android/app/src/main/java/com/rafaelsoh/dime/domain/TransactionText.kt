package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.currency.ConversionReport
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.currency.MoneyTotal
import com.rafaelsoh.dime.t
import java.math.BigDecimal

// How transactions and totals read on screen, worded as on iOS.

/** Where a transfer's money comes from and goes to, as account ids. */
data class TransferRoute(val from: String?, val to: String?)

/** Each transfer's route, by transfer id: from its expense leg's account to its income leg's. */
fun transferRoutes(transactions: List<Transaction>): Map<String, TransferRoute> =
    transactions.filter { it.isTransferBetweenAccounts }.groupBy { it.transferId!! }.mapValues { (_, legs) ->
        TransferRoute(legs.firstOrNull { !it.income }?.accountId, legs.firstOrNull { it.income }?.accountId)
    }

/** "Main → Savings"; a missing account is "…". */
fun TransferRoute.title(accountNames: Map<String, String>) =
    "${accountNames[from] ?: "…"} → ${accountNames[to] ?: "…"}"

/** Its note, or when it has none, "Balance adjustment", a transfer's [transferTitle], or "Expense" or "Income". */
fun Transaction.displayTitle(transferTitle: String?): String = note.trim().ifEmpty {
    when {
        isBalanceAdjustment -> t("Balance adjustment")
        isTransfer -> transferTitle ?: t("Transfer")
        income -> t("Income")
        else -> t("Expense")
    }
}

/** The amount in its own currency, signed unless [neutral] (a transfer, in a list of every account) or [showSign] is off. */
fun Transaction.amountText(showCents: Boolean, showSign: Boolean, neutral: Boolean): String {
    val text = Money.format(amount, currency, showCents)
    return if (neutral || !showSign) text else (if (income) "+" else "-") + text
}

/** "≈ $12.30" in the main currency, for a transaction in another currency; null for one in the main currency. */
fun Transaction.convertedAmountText(converter: CurrencyConverter, showCents: Boolean): String? {
    if (converter.isMainCurrency(currency)) return null
    val converted = converter.convert(amount, currency, date) ?: return t("No exchange rate yet")
    return "≈ " + Money.format(converted, converter.mainCurrency, showCents)
}

/** A signed total such as "+$12.00" or "-$3.50", marked when it's approximate or leaves amounts out. */
fun MoneyTotal.signedText(currency: String, showCents: Boolean): String {
    val text = Money.format(value, currency, showCents)
    return report.marking(if (value >= BigDecimal.ZERO) "+$text" else text)
}

/** "2 excluded" when a total leaves out amounts without a rate, otherwise null. */
val ConversionReport.note get() = if (excludedCount > 0) t("%lld excluded", excludedCount) else null

/** [total] with "≈ " when it's approximate, and how many amounts it leaves out. */
fun ConversionReport.marking(total: String): String {
    val prefix = if (isApproximate || !isComplete) "≈ " else ""
    return prefix + total + (note?.let { " · $it" } ?: "")
}
