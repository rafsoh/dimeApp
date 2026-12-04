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

    /** Where [currency]'s symbol sits around a number in [locale]: "$12", "12 €". */
    fun layout(currency: String, locale: Locale = Locale.getDefault()): CurrencyLayout {
        val sample = NumberFormat.getCurrencyInstance(locale).apply {
            currencyOf(currency)?.let { this.currency = it }
            minimumFractionDigits = 0
            maximumFractionDigits = 0
        }.format(1L)
        val one = NumberFormat.getNumberInstance(locale).format(1L)
        return CurrencyLayout.parse(sample, one, symbol(currency, locale))
    }

    private fun currencyOf(code: String) = runCatching { Currency.getInstance(code.uppercase()) }.getOrNull()
}

/**
 * iOS `CurrencyLayout`: where a currency's symbol goes around a number, as the locale writes it: "$12" in English,
 * "12 €" in German and French, "€ 12" in Dutch. Placement belongs to the locale, not the currency.
 *
 * Anything that builds an amount from pieces (a grey symbol beside the number, a sign, a number typed so far) goes
 * through this rather than putting the symbol first.
 */
data class CurrencyLayout(val prefix: String, val suffix: String) {
    /** True when the symbol is written before the number, as in "$12". */
    val symbolLeads: Boolean get() = visible(prefix).isNotEmpty() || visible(suffix).isEmpty()

    /** The symbol on its own, without spacing or direction marks. */
    val symbol: String get() = visible(if (symbolLeads) prefix else suffix)

    /** The number with the symbol in place. A sign goes in front of everything: "-$12", "-12 €". */
    fun string(number: String, sign: String = "") = sign + prefix + number + suffix

    companion object {
        /** Splits a formatted 1, such as "1 €", around its number. Falls back to the symbol in front. */
        fun parse(sample: String?, number: String?, symbol: String): CurrencyLayout {
            val at = if (sample == null || number.isNullOrEmpty()) -1 else sample.indexOf(number)
            if (sample == null || number.isNullOrEmpty() || at < 0) return CurrencyLayout(symbol, "")
            return CurrencyLayout(sample.substring(0, at), sample.substring(at + number.length))
        }

        /** Text without spaces or the invisible direction marks right-to-left locales put around the number. */
        private fun visible(text: String) = text.filterNot { it.isWhitespace() || Character.isSpaceChar(it) || Character.getType(it) == Character.FORMAT.toInt() }
    }
}
