package com.rafaelsoh.dime.domain

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.util.Locale

class MoneyTest {
    private val us = Locale.US

    @Test fun usesEachCurrencysDigits() {
        assertEquals("$5.99", Money.format(BigDecimal("5.99"), "USD", locale = us))
        assertEquals("¥1,200", Money.format(BigDecimal("1200"), "JPY", locale = us))
        assertEquals("KWD1.250", Money.format(BigDecimal("1.25"), "KWD", locale = us))
    }

    @Test fun showCentsOffRoundsToWholeUnits() {
        assertEquals("$6", Money.format(BigDecimal("5.99"), "USD", showCents = false, locale = us))
        // Half-even, like NumberFormatter.
        assertEquals("$2", Money.format(BigDecimal("2.5"), "USD", showCents = false, locale = us))
    }

    @Test fun symbols() {
        assertEquals("$", Money.symbol("usd", us))
        assertEquals("XYZ", Money.symbol("XYZ", us))
        assertEquals(2, Money.fractionDigits("XYZ"))
    }

    @Test fun symbolPlacementFollowsTheLocaleNotTheCurrency() {
        assertEquals("€12", Money.layout("EUR", us).string("12"))
        assertEquals("$12", Money.layout("USD", us).string("12"))

        val germany = Money.layout("EUR", Locale.GERMANY)
        assertFalse(germany.symbolLeads)
        assertEquals("€", germany.symbol)
        assertTrue(germany.string("12").startsWith("12"))
        assertTrue(germany.string("12").endsWith("€"))

        assertFalse(Money.layout("EUR", Locale.FRANCE).symbolLeads)
        assertTrue(Money.layout("EUR", Locale.forLanguageTag("nl-NL")).symbolLeads)
    }

    @Test fun signGoesInFrontOfEverything() {
        assertEquals("-$12", CurrencyLayout("$", "").string("12", sign = "-"))
        assertEquals("+12\u00A0€", CurrencyLayout("", "\u00A0€").string("12", sign = "+"))
    }

    @Test fun parsingASample() {
        assertEquals(CurrencyLayout("", "\u00A0€"), CurrencyLayout.parse("1\u00A0€", "1", "€"))
        // Right-to-left locales put invisible direction marks before the number, which aren't a leading symbol.
        val rtl = CurrencyLayout.parse("\u200F1\u00A0₪", "1", "₪")
        assertFalse(rtl.symbolLeads)
        assertEquals("₪", rtl.symbol)
        // Anything unexpected keeps the old symbol-first layout.
        assertEquals(CurrencyLayout("$", ""), CurrencyLayout.parse(null, "1", "$"))
        assertEquals(CurrencyLayout("$", ""), CurrencyLayout.parse("¤x", "1", "$"))
    }
}
