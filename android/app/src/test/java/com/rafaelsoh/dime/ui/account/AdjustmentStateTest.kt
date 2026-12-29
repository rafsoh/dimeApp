package com.rafaelsoh.dime.ui.account

import com.rafaelsoh.dime.domain.AmountEntry
import com.rafaelsoh.dime.domain.isBalanceAdjustment
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant

class AdjustmentStateTest {
    private val now = Instant.parse("2026-12-29T09:00:00Z")
    private fun state(typed: String?, balance: String?, negative: Boolean = false, currency: String = "SGD") = AdjustmentState(
        "Main", currency, true, if (typed == null) AmountEntry(2, true) else AmountEntry.of(BigDecimal(typed), 2, true), now,
        negative = negative, hasEntry = typed != null, balance = balance?.let(::BigDecimal),
    )

    @Test fun logsTheDifference() {
        val entry = state("150", "100.25").transaction("A", now)
        assertEquals(BigDecimal("49.75"), entry.amount)
        assertTrue(entry.income)
        assertTrue(entry.isBalanceAdjustment)
        assertEquals("A", entry.accountId)
    }

    @Test fun aNegativeBalanceTakesMoneyOut() {
        val entry = state("20", "30", negative = true).transaction("A", now)
        assertEquals(0, BigDecimal("50").compareTo(entry.amount))
        assertFalse(entry.income)
    }

    @Test fun zeroIsABalanceToo() = assertEquals(0, BigDecimal("-30").compareTo(state("0", "30").difference))

    @Test fun nothingTypedOrNoBalanceYetIsNoDifference() {
        assertNull(state(null, "30").difference)
        assertNull(state("5", null).difference)
        assertEquals(0, state("30", "30").difference!!.signum())
    }

    @Test fun neverLogsAheadOfNow() =
        assertEquals(now, state("5", "1").copy(date = now.plusSeconds(9_999)).transaction("A", now).date)

    @Test fun editingTypesTheDifferenceItself() {
        val original = state("5", "1").transaction("A", now)
        val editing = state("7", null).copy(original = original)
        val saved = editing.transaction("A", now)
        assertEquals(original.id, saved.id)
        assertEquals(0, BigDecimal("7").compareTo(saved.amount))
        assertTrue(editing.hasChanges)
    }
}
