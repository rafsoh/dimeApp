package com.rafaelsoh.dime.domain

import org.junit.Assert.assertEquals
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
}
