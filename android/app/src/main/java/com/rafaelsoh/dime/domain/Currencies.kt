package com.rafaelsoh.dime.domain

import java.util.Currency
import java.util.Locale

/** A currency as Settings lists it: its ISO 4217 code and its name in the person's language. */
data class CurrencyOption(val code: String, val name: String)

/** The currencies to choose from (iOS `Currency.allCurrencies`). */
object Currencies {
    /** iOS `Currency.currencyCodes`, in its order. */
    val codes = listOf(
        "AED", "AFN", "ALL", "AMD", "ANG", "AOA", "ARS", "AUD", "AWG", "AZN", "BAM", "BBD", "BDT", "BGN", "BHD", "BIF",
        "BMD", "BND", "BOB", "BOV", "BRL", "BSD", "BTN", "BWP", "BYN", "BZD", "CAD", "CDF", "CHE", "CHF", "CHW", "CLF",
        "CLP", "CNY", "COP", "COU", "CRC", "CUC", "CUP", "CVE", "CZK", "DJF", "DKK", "DOP", "DZD", "EGP", "ERN", "ETB",
        "EUR", "FJD", "FKP", "GBP", "GEL", "GHS", "GIP", "GMD", "GNF", "GTQ", "GYD", "HKD", "HNL", "HRK", "HTG", "HUF",
        "IDR", "ILS", "INR", "IQD", "IRR", "ISK", "JMD", "JOD", "JPY", "KES", "KGS", "KHR", "KMF", "KPW", "KRW", "KWD",
        "KYD", "KZT", "LAK", "LBP", "LKR", "LRD", "LSL", "LTL", "LVL", "LYD", "MAD", "MDL", "MGA", "MKD", "MMK", "MNT",
        "MOP", "MRU", "MUR", "MVR", "MWK", "MXN", "MXV", "MYR", "MZN", "NAD", "NGN", "NIO", "NOK", "NPR", "NZD", "OMR",
        "PAB", "PEN", "PGK", "PHP", "PKR", "PLN", "PYG", "QAR", "RON", "RSD", "RUB", "RWF", "SAR", "SBD", "SCR", "SDG",
        "SEK", "SGD", "SHP", "SLL", "SOS", "SRD", "SSP", "STD", "SYP", "SZL", "THB", "TJS", "TMT", "TND", "TOP", "TRY",
        "TTD", "TWD", "TZS", "UAH", "UGX", "USD", "UYU", "UZS", "VES", "VND", "VUV", "WST", "XAF", "XAG", "XAU", "XBA",
        "XBB", "XCD", "XDR", "XFU", "XOF", "XPD", "XPF", "XPT", "YER", "ZAR", "ZMW",
    )

    /**
     * Every currency, alphabetically by code. [current] is listed even when it's newer than iOS's list (STN, say),
     * which the device's region can give as the default.
     */
    fun all(current: String, locale: Locale = Locale.getDefault()): List<CurrencyOption> =
        (codes + current.uppercase()).distinct().sorted().map { CurrencyOption(it, name(it, locale)) }

    /** Those whose code or name contains [query], ignoring case; all of them for a blank query. */
    fun search(currencies: List<CurrencyOption>, query: String, locale: Locale = Locale.getDefault()): List<CurrencyOption> {
        val needle = query.trim().lowercase(locale)
        if (needle.isEmpty()) return currencies
        return currencies.filter { needle in it.code.lowercase(locale) || needle in it.name.lowercase(locale) }
    }

    /** iOS `CurrencyPreferences`: the last currencies used, newest first, stored as one text. */
    fun recent(stored: String): List<String> = stored.split(',').filter { it.isNotBlank() }

    fun recording(code: String, stored: String): String = (listOf(code.uppercase()) + recent(stored)).distinct().take(5).joinToString(",")

    /** What a new entry starts in: its account's own currency, otherwise the last one used, otherwise the main one. */
    fun forNewEntry(accountCurrency: String, mainCurrency: String, recent: String): String =
        if (!accountCurrency.equals(mainCurrency, ignoreCase = true)) accountCurrency.uppercase()
        else recent(recent).firstOrNull() ?: mainCurrency.uppercase()

    private fun name(code: String, locale: Locale) =
        runCatching { Currency.getInstance(code).getDisplayName(locale) }.getOrNull()?.takeUnless { it == code }.orEmpty()
}
