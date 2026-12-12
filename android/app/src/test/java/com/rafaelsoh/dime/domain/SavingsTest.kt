package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant
import java.time.ZoneId

class SavingsTest {
    private val zone = ZoneId.of("Asia/Singapore")
    private val now = Instant.parse("2026-12-07T10:00:00Z")
    private val converter = CurrencyConverter("USD", null)

    @Test fun monthlyProgressUsesLocalMonthAndIgnoresStartingBalance() {
        val account = Account(name = "Travel", kind = AccountKind.Goal, targetAmount = BigDecimal(50),
            startingBalance = BigDecimal(200), repeatsMonthly = true)
        val rows = listOf(
            Transaction(amount = BigDecimal(30), currency = "USD", income = true, date = Instant.parse("2026-11-30T15:59:59Z"), accountId = account.id),
            Transaction(amount = BigDecimal(70), currency = "USD", income = true, date = Instant.parse("2026-11-30T16:00:00Z"), accountId = account.id),
            Transaction(amount = BigDecimal(20), currency = "USD", income = false, date = now, accountId = account.id),
            Transaction(amount = BigDecimal(100), currency = "USD", income = true, date = now.plusSeconds(1), accountId = account.id),
        )
        val progress = savingsProgress(account, rows, converter, now, zone)
        assertEquals(BigDecimal(50), progress.amount)
        assertEquals(BigDecimal(280), progress.balance.value)
        assertTrue(progress.reached)
        assertFalse(progress.done)
    }

    @Test fun deadlineIsOverdueAfterItsLocalDayAndMissingRatesCannotMarkADebtPaid() {
        val goal = Account(name = "Travel", kind = AccountKind.Goal, targetAmount = BigDecimal(50),
            targetDate = Instant.parse("2026-12-06T16:00:00Z"))
        assertFalse(savingsProgress(goal, emptyList(), converter, now, zone).overdue)
        assertTrue(savingsProgress(goal, emptyList(), converter, now.plusSeconds(21600), zone).overdue)

        val debt = Account(name = "Card", kind = AccountKind.Debt)
        val unknown = Transaction(amount = BigDecimal(50), currency = "EUR", income = false, date = now, accountId = debt.id)
        assertFalse(savingsProgress(debt, listOf(unknown), converter, now, zone).done)
    }

    @Test fun payoffProjectionIncludesInterestAndRejectsPaymentsThatNeverReducePrincipal() {
        assertNull(debtProjection(BigDecimal(1200), BigDecimal(12), BigDecimal(12)))
        val projected = requireNotNull(debtProjection(BigDecimal(1000), BigDecimal(12), BigDecimal(120)))
        assertEquals(9, projected.months)
        assertTrue(projected.interest > BigDecimal(40))
        assertEquals(BigDecimal("10.00"), monthlyDebtInterest(BigDecimal(1000), BigDecimal(12), "USD"))
    }
}
