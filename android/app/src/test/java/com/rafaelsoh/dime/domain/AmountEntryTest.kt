package com.rafaelsoh.dime.domain

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal

class AmountEntryTest {
    private fun AmountEntry.typing(vararg keys: Any): AmountEntry = keys.fold(this) { entry, key ->
        when (key) {
            is Int -> entry.type(key)
            "." -> entry.point()
            "⌫" -> entry.delete()
            else -> error("Unknown key $key")
        }
    }

    private val till = AmountEntry(fractionDigits = 2, decimalPoint = false)
    private val decimal = AmountEntry(fractionDigits = 2, decimalPoint = true)

    @Test fun tillShiftsDigitsInFromTheRight() {
        val entry = till.typing(1, 2, 3)
        assertEquals("1.23", entry.text)
        assertEquals(0, BigDecimal("1.23").compareTo(entry.amount))
        assertEquals("0.12", entry.typing("⌫").text)
        assertEquals("0.00", till.text)
    }

    @Test fun decimalPointTypesWholeUnitsThenCents() {
        assertEquals("12", decimal.typing(1, 2).text)
        assertEquals("12.", decimal.typing(1, 2, ".").text)
        assertEquals("12.5", decimal.typing(1, 2, ".", 5).text)
        // The currency's digits are the most there can be.
        assertEquals("12.50", decimal.typing(1, 2, ".", 5, 0, 9).text)
    }

    @Test fun decimalPointDeletesBackThroughThePoint() {
        val typed = decimal.typing(1, 2, ".", 5, 0)
        assertEquals("12.5", typed.typing("⌫").text)
        assertEquals("12.", typed.typing("⌫", "⌫").text)
        assertEquals("12", typed.typing("⌫", "⌫", "⌫").text)
        assertEquals("1", typed.typing("⌫", "⌫", "⌫", "⌫").text)
        assertTrue(typed.typing("⌫", "⌫", "⌫", "⌫", "⌫").isEmpty)
    }

    // iOS CurrencyPreferencesTests.testEntryFollowsTheCurrencysDigits
    @Test fun entryFollowsTheCurrencysDigits() {
        val yen = AmountEntry(0, false).typing(1, 2, 3, 4)
        assertEquals("1234", yen.text)
        assertEquals("123", yen.delete().text)

        val dinar = AmountEntry(3, false).typing(1, 2, 3, 4)
        assertEquals("1.234", dinar.text)
        assertEquals("0.123", dinar.delete().text)

        val decimalDinar = AmountEntry(3, true).typing(5, ".", 1, 2, 3, 4)
        assertEquals(3, decimalDinar.decimals)
        assertEquals("5.123", decimalDinar.text)

        val decimalYen = AmountEntry(0, true).typing(5, ".", 1)
        assertFalse(decimalYen.acceptsPoint)
        assertEquals("51", decimalYen.text)
    }

    @Test fun stopsTakingDigitsAtTheMaximum() {
        val full = decimal.typing(1, 0, 0, 0, 0, 0, 0, 0, 0)
        assertTrue(full.isFull)
        assertEquals(full, full.type(5))
    }

    @Test fun resumesFromASavedAmount() {
        assertEquals("12.50", AmountEntry.of(BigDecimal("12.5"), 2, decimalPoint = true).text)
        assertEquals("12.5", AmountEntry.of(BigDecimal("12.5"), 2, decimalPoint = true).delete().text)
        assertEquals("40", AmountEntry.of(BigDecimal("40.00"), 2, decimalPoint = true).text)
        assertEquals("405", AmountEntry.of(BigDecimal("40"), 2, decimalPoint = true).type(5).text)
        assertEquals("40.00", AmountEntry.of(BigDecimal("40"), 2, decimalPoint = false).text)
        assertEquals("1200", AmountEntry.of(BigDecimal("1200"), 0, decimalPoint = true).text)
    }
}
