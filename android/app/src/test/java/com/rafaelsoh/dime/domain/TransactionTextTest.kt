package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.currency.ConversionReport
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.currency.ExchangeRates
import com.rafaelsoh.dime.domain.currency.MoneyTotal
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant
import java.util.Locale

class TransactionTextTest {
    private val date = Instant.parse("2025-02-11T12:00:00Z")
    private lateinit var locale: Locale

    @Before fun useUsEnglish() {
        locale = Locale.getDefault()
        Locale.setDefault(Locale.US)
    }

    @After fun restoreLocale() = Locale.setDefault(locale)

    private fun tx(amount: String, income: Boolean = false, note: String = "", currency: String = "USD", transferId: String? = null, accountId: String = "main") =
        Transaction(amount = BigDecimal(amount), currency = currency, income = income, date = date, note = note, transferId = transferId, accountId = accountId)

    @Test fun titles() {
        assertEquals("Lunch", tx("1", note = "  Lunch ").displayTitle(null))
        assertEquals("Expense", tx("1").displayTitle(null))
        assertEquals("Income", tx("1", income = true).displayTitle(null))
        assertEquals("Main → Savings", tx("1", transferId = "T").displayTitle("Main → Savings"))
        assertEquals("Transfer", tx("1", transferId = "T").displayTitle(null))
    }

    @Test fun transferRoutesGoFromTheExpenseLegToTheIncomeLeg() {
        val routes = transferRoutes(listOf(tx("5", income = true, transferId = "T", accountId = "savings"), tx("5", transferId = "T"), tx("3")))
        assertEquals(mapOf("T" to TransferRoute("main", "savings")), routes)
        assertEquals("Main → Savings", routes.getValue("T").title(mapOf("main" to "Main", "savings" to "Savings")))
        assertEquals("Main → …", TransferRoute("main", null).title(mapOf("main" to "Main")))
    }

    @Test fun amountsAreSignedUnlessNeutralOrSignsAreOff() {
        assertEquals("-$5.99", tx("5.99").amountText(showCents = true, showSign = true, neutral = false))
        assertEquals("+$250.00", tx("250", income = true).amountText(showCents = true, showSign = true, neutral = false))
        assertEquals("$250", tx("250", income = true).amountText(showCents = false, showSign = false, neutral = false))
        assertEquals("$100.00", tx("100", transferId = "T").amountText(showCents = true, showSign = true, neutral = true))
        assertEquals("¥1,200", tx("1200", currency = "JPY").amountText(showCents = true, showSign = false, neutral = false))
    }

    @Test fun amountsInOtherCurrenciesShowWhatTheyComeTo() {
        val converter = CurrencyConverter("USD", ExchangeRates { currency, _ -> mapOf("EUR" to 0.5)[currency] })
        assertNull(tx("10").convertedAmountText(converter, showCents = true))
        assertEquals("≈ $20.00", tx("10", currency = "EUR").convertedAmountText(converter, showCents = true))
        assertEquals("No exchange rate yet", tx("10", currency = "JPY").convertedAmountText(converter, showCents = true))
    }

    @Test fun signedTotals() {
        assertEquals("+$0.00", MoneyTotal(BigDecimal.ZERO, ConversionReport()).signedText("USD", showCents = true))
        assertEquals("-$95.20", MoneyTotal(BigDecimal("-95.2"), ConversionReport()).signedText("USD", showCents = true))
        assertEquals("≈ +$12", MoneyTotal(BigDecimal("12"), ConversionReport(convertedCount = 1)).signedText("USD", showCents = false))
        assertEquals("≈ -$3.50 · 2 excluded", MoneyTotal(BigDecimal("-3.5"), ConversionReport(excludedCount = 2)).signedText("USD", showCents = true))
    }
}
