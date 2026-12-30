package com.rafaelsoh.dime.domain.currency

import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.Flow
import java.math.BigDecimal
import java.math.MathContext
import java.time.Instant

fun interface ExchangeRates {
    /** Units of [currency] (upper case) one US dollar bought on the day of [on], or null when that isn't known. */
    fun unitsPerDollar(currency: String, on: Instant): Double?

    /** Goes up each time new rates arrive. */
    val changes: Flow<Int> get() = flowOf(0)
}

data class MoneyEntry(
    val id: String?,
    val amount: BigDecimal,
    val currency: String,
    val date: Instant,
    val income: Boolean,
)

data class ConversionReport(
    val convertedCount: Int = 0,
    val excludedCount: Int = 0,
    /** Excluded entries that have an id. */
    val excludedIds: List<String> = emptyList(),
    val excludedCurrencies: Set<String> = emptySet(),
) {
    val isApproximate get() = convertedCount > 0
    val isComplete get() = excludedCount == 0

    operator fun plus(other: ConversionReport) = ConversionReport(
        convertedCount + other.convertedCount,
        excludedCount + other.excludedCount,
        excludedIds + other.excludedIds,
        excludedCurrencies + other.excludedCurrencies,
    )
}

data class MoneyTotal(val value: BigDecimal, val report: ConversionReport)

/**
 * Converts amounts to the main currency when they're read, at the rate of their own day, through the US
 * dollar. Nothing converted is ever stored, and an amount without a known rate is excluded and counted rather
 * than treated as 1:1.
 */
class CurrencyConverter(mainCurrency: String, private val rates: ExchangeRates?) {
    val mainCurrency = mainCurrency.uppercase()

    /** The same rates, converting into [currency], such as an account's, instead. */
    fun converting(currency: String) = if (isMainCurrency(currency)) this else CurrencyConverter(currency, rates)

    /**
     * What [entry] in an account kept in [accountCurrency] is worth now: in the account's currency at the rate on its own
     * day, which is when the money moved, then in the main currency at the latest rate (iOS `heldAmount`).
     */
    fun heldAmount(entry: MoneyEntry, accountCurrency: String, now: Instant): BigDecimal? {
        val inAccount = converting(accountCurrency).convert(entry.amount, entry.currency, entry.date) ?: return null
        return convert(inAccount, accountCurrency, now)
    }

    /** A [balance] in [accountCurrency] at the latest rate. Without one it's left out and reported, never taken as 1:1. */
    fun held(balance: MoneyTotal, accountCurrency: String, now: Instant): MoneyTotal {
        if (isMainCurrency(accountCurrency)) return balance
        val value = convert(balance.value, accountCurrency, now)
        val report = if (value != null) ConversionReport(convertedCount = 1)
            else ConversionReport(excludedCount = 1, excludedCurrencies = setOf(accountCurrency.uppercase()))
        return MoneyTotal(value ?: BigDecimal.ZERO, balance.report + report)
    }

    fun isMainCurrency(currency: String) = currency.equals(mainCurrency, ignoreCase = true)

    fun convert(amount: BigDecimal, from: String, on: Instant): BigDecimal? {
        if (isMainCurrency(from)) return amount
        val sourcePerDollar = unitsPerDollar(from.uppercase(), on) ?: return null
        val targetPerDollar = unitsPerDollar(mainCurrency, on) ?: return null
        return amount
            .multiply(BigDecimal.valueOf(targetPerDollar), MathContext.DECIMAL64)
            .divide(BigDecimal.valueOf(sourcePerDollar), MathContext.DECIMAL64)
    }

    /** [signed] subtracts expenses. */
    fun total(entries: Iterable<MoneyEntry>, signed: Boolean = false): MoneyTotal {
        var value = BigDecimal.ZERO
        var converted = 0
        val excluded = mutableListOf<MoneyEntry>()

        for (entry in entries) {
            val amount = convert(entry.amount, entry.currency, entry.date)
            if (amount == null) {
                excluded += entry
                continue
            }
            if (!isMainCurrency(entry.currency)) converted++
            value = if (signed && !entry.income) value - amount else value + amount
        }

        val report = ConversionReport(
            convertedCount = converted,
            excludedCount = excluded.size,
            excludedIds = excluded.mapNotNull { it.id },
            excludedCurrencies = excluded.mapTo(LinkedHashSet()) { it.currency.uppercase() },
        )
        return MoneyTotal(value, report)
    }

    private fun unitsPerDollar(currency: String, on: Instant): Double? {
        if (currency == PIVOT_CURRENCY) return 1.0
        return rates?.unitsPerDollar(currency, on)?.takeIf { it.isFinite() && it > 0 }
    }

    private companion object {
        const val PIVOT_CURRENCY = "USD"
    }
}
