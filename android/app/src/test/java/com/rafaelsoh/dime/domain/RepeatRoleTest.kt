package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import com.rafaelsoh.dime.data.db.Transaction
import org.junit.Assert.assertEquals
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId

class RepeatRoleTest {
    private val zone = ZoneId.of("Asia/Singapore")
    private val now = LocalDate.parse("2025-03-10").atStartOfDay(zone).toInstant()

    private fun payment(day: String, repeat: Repeat? = null, note: String = "Loan", fromRepeat: Boolean = true) = Transaction(
        amount = BigDecimal("100"), currency = "SGD", income = false, date = LocalDate.parse(day).atStartOfDay(zone).toInstant(),
        note = note, repeat = repeat, fromRepeat = fromRepeat,
    )

    private val monthly = Repeat(RepeatUnit.Month, 1)

    @Test fun aPastPaymentSaysWhenTheRepeatGoesOn() {
        val carrier = payment("2025-03-05", monthly)
        assertEquals(RepeatRole.Past(LocalDate.parse("2025-04-05")), payment("2025-01-05").repeatRole(listOf(carrier), now, zone))
        // One added ahead of time is the next payment itself.
        val ahead = payment("2025-04-05", monthly)
        assertEquals(RepeatRole.Past(LocalDate.parse("2025-04-05")), payment("2025-01-05").repeatRole(listOf(ahead), now, zone))
        // Of something else, or ended: it doesn't say it goes on.
        assertEquals(RepeatRole.Past(null), payment("2025-01-05").repeatRole(listOf(payment("2025-03-05", monthly, note = "Rent")), now, zone))
        assertEquals(RepeatRole.Past(null), payment("2025-01-05").repeatRole(emptyList(), now, zone))
    }

    @Test fun aPastPaymentIsFoundAcrossAShortMonth() {
        val carrier = payment("2025-03-31", monthly.copy(monthDay = 31))
        val later = LocalDate.parse("2025-04-02").atStartOfDay(zone).toInstant()
        assertEquals(RepeatRole.Past(LocalDate.parse("2025-04-30")), payment("2025-02-28").copy().repeatRole(listOf(carrier), later, zone))
    }

    @Test fun theLastPaymentHasNoneAfterIt() {
        val ends = monthly.copy(until = LocalDate.parse("2025-04-05"))
        val carrier = payment("2025-03-05", ends)
        assertEquals(RepeatRole.Repeating, carrier.repeatRole(emptyList(), now, zone))
        assertEquals(RepeatRole.Last, carrier.repeatRole(emptyList(), now, zone, upcoming = true))
        assertEquals(1, carrier.paymentsLeft(now, zone))
        assertEquals(RepeatRole.None, payment("2025-03-05", fromRepeat = false).repeatRole(emptyList(), now, zone))
    }

    @Test fun everyRoleSaysWhatHappensToTheOthers() {
        assertEquals("It repeats. Past payments stay as they are.", RepeatNote.deleting(RepeatRole.Repeating, transfer = false))
        assertEquals("Only this payment is deleted.", RepeatNote.deleting(RepeatRole.Past(null), transfer = false))
        assertEquals("This action cannot be undone.", RepeatNote.deleting(RepeatRole.None, transfer = false))
        assertEquals("Only this payment changes.", RepeatNote.editing(RepeatRole.Past(null), repeats = false, asksOnSave = true))
        assertEquals(null, RepeatNote.editing(RepeatRole.Repeating, repeats = true, asksOnSave = true))
        assertEquals("Later payments stop. Past payments stay as they are.", RepeatNote.editing(RepeatRole.Repeating, repeats = false, asksOnSave = false))
    }
}
