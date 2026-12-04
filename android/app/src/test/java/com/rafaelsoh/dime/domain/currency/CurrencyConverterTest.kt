package com.rafaelsoh.dime.domain.currency

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant
import java.util.UUID

class CurrencyConverterTest {
    private val date = Instant.parse("2023-03-08T12:00:00Z")

    private fun rates(vararg unitsPerDollar: Pair<String, Double>) =
        ExchangeRates { currency, _ -> unitsPerDollar.toMap()[currency] }

    private fun entry(amount: String, currency: String, income: Boolean = false, id: String? = UUID.randomUUID().toString()) =
        MoneyEntry(id, BigDecimal(amount), currency, date, income)

    private fun assertAmount(expected: String, actual: BigDecimal?) =
        assertEquals(BigDecimal(expected).stripTrailingZeros(), actual?.stripTrailingZeros())

    @Test
    fun amountsInTheMainCurrencyAreUntouched() {
        val converter = CurrencyConverter("SGD", rates("SGD" to 1.35))

        for (amount in listOf("0.30", "0.0000001", "99999999.99", "-4.5", "0")) {
            val value = BigDecimal(amount)
            assertSame(value, converter.convert(value, "SGD", date))
            assertSame(value, converter.convert(value, "sgd", date))
        }

        val total = converter.total(listOf(entry("0.1", "SGD"), entry("0.20", "sgd")))
        assertEquals(BigDecimal("0.30"), total.value)
        assertEquals(ConversionReport(), total.report)
    }

    @Test
    fun signedTotalsSubtractExpenses() {
        val converter = CurrencyConverter("EUR", null)
        val entries = listOf(entry("10.50", "EUR", income = true), entry("3.25", "EUR"), entry("0.1", "EUR"))

        assertEquals(BigDecimal("13.85"), converter.total(entries).value)
        assertEquals(BigDecimal("7.15"), converter.total(entries, signed = true).value)
        assertTrue(converter.total(entries).report.isComplete)
        assertFalse(converter.total(entries).report.isApproximate)
    }

    @Test
    fun foreignAmountsWithoutARateAreExcludedAndCounted() {
        val converter = CurrencyConverter("USD", null)
        val missing = UUID.randomUUID().toString()
        val entries = listOf(entry("10", "USD"), entry("5", "usd"), entry("1000", "JPY", id = missing), entry("3", "eur", id = null))

        val total = converter.total(entries)

        assertAmount("15", total.value)
        assertEquals(2, total.report.excludedCount)
        assertEquals(listOf(missing), total.report.excludedIds)
        assertEquals(setOf("JPY", "EUR"), total.report.excludedCurrencies)
        assertFalse(total.report.isComplete)
        assertFalse(total.report.isApproximate)
    }

    @Test
    fun crossRatesGoThroughTheDollar() {
        val converter = CurrencyConverter("gbp", rates("EUR" to 0.9, "GBP" to 0.75, "JPY" to 150.0))

        assertAmount("75", converter.convert(BigDecimal("90"), "EUR", date))
        assertAmount("7.5", converter.convert(BigDecimal("10"), "USD", date))
        assertAmount("7.5", converter.convert(BigDecimal("1500"), "jpy", date))

        val total = converter.total(listOf(entry("90", "EUR"), entry("2", "GBP")))
        assertAmount("77", total.value)
        assertEquals(1, total.report.convertedCount)
        assertTrue(total.report.isApproximate)
        assertTrue(total.report.isComplete)
    }

    @Test
    fun unusableRatesAreNeverTreatedAsOneToOne() {
        val codes = listOf("AAA", "BBB", "CCC", "DDD", "EEE")
        val converter = CurrencyConverter(
            "USD",
            rates("AAA" to 0.0, "BBB" to -2.0, "CCC" to Double.NaN, "DDD" to Double.POSITIVE_INFINITY),
        )

        for (code in codes) assertNull(code, converter.convert(BigDecimal.TEN, code, date))
        assertEquals(5, converter.total(codes.map { entry("10", it) }).report.excludedCount)
    }

    @Test
    fun mainCurrencyWithoutARateExcludesOtherCurrencies() {
        val converter = CurrencyConverter("XAU", rates("EUR" to 0.9))
        val total = converter.total(listOf(entry("10", "EUR"), entry("2", "XAU")))

        assertAmount("2", total.value)
        assertEquals(1, total.report.excludedCount)
    }

    @Test
    fun reportsAddUp() {
        val converter = CurrencyConverter("USD", rates("EUR" to 0.8))
        val report = converter.total(listOf(entry("1", "EUR"), entry("1", "JPY"))).report +
            converter.total(listOf(entry("1", "EUR"), entry("1", "KRW"))).report

        assertEquals(2, report.convertedCount)
        assertEquals(2, report.excludedCount)
        assertEquals(setOf("JPY", "KRW"), report.excludedCurrencies)
    }
}
