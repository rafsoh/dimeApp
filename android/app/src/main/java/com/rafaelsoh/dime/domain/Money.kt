package com.rafaelsoh.dime.domain

import java.math.BigDecimal
import java.text.NumberFormat
import java.util.Currency
import java.util.Locale

/** iOS `MoneyFormatter`: an amount in its own currency's digits, such as ¥1,200 or KWD 1.250. */
object Money {
    fun format(amount: BigDecimal, currency: String, showCents: Boolean = true, locale: Locale = Locale.getDefault()): String {
        val digits = if (showCents) fractionDigits(currency) else 0
        val formatter = NumberFormat.getCurrencyInstance(locale).apply {
            currencyOf(currency)?.let { this.currency = it }
            minimumFractionDigits = digits
            maximumFractionDigits = digits
        }
        return formatter.format(amount)
    }

    /** The symbol the locale uses for [currency], such as $ or S$; the code if it has none. */
    fun symbol(currency: String, locale: Locale = Locale.getDefault()): String =
        currencyOf(currency)?.getSymbol(locale) ?: currency.uppercase()

    /** Decimal places the currency uses: 2 for most, 0 for yen, 3 for dinars. */
    fun fractionDigits(currency: String): Int = currencyOf(currency)?.defaultFractionDigits?.takeIf { it >= 0 } ?: 2

    private fun currencyOf(code: String) = runCatching { Currency.getInstance(code.uppercase()) }.getOrNull()
}
