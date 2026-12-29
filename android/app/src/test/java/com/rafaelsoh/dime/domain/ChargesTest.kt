package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import com.rafaelsoh.dime.data.db.Transaction
import org.junit.Assert.assertEquals
import org.junit.Test
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId

class ChargesTest {
    private val zone = ZoneId.of("Asia/Singapore")
    private fun entry(date: String, repeat: Repeat? = Repeat(RepeatUnit.Month, 1), income: Boolean = false, transferId: String? = null) = Transaction(
        amount = BigDecimal.TEN, currency = "SGD", income = income, repeat = repeat, transferId = transferId,
        date = LocalDate.parse(date).atTime(9, 0).atZone(zone).toInstant(),
    )
    private fun count(entry: Transaction, today: String, lead: Int) = chargesToAnnounce(listOf(entry), LocalDate.parse(today), lead, zone).size

    @Test fun announcesTheNextOccurrence() {
        val rent = entry("2026-01-10")
        assertEquals(1, count(rent, "2026-02-09", 1))
        assertEquals(0, count(rent, "2026-02-10", 1))
        assertEquals(1, count(rent, "2026-02-10", 0))
        assertEquals(1, count(rent, "2026-02-03", 7))
    }

    @Test fun announcesOneThatHasntHappenedYet() = assertEquals(1, count(entry("2026-01-10"), "2026-01-09", 1))

    @Test fun keepsGoingWhenDimeHasntBeenOpened() = assertEquals(1, count(entry("2026-01-10"), "2026-05-09", 1))

    @Test fun leavesOutWhatIsntACharge() {
        assertEquals(0, count(entry("2026-01-10", repeat = null), "2026-02-09", 1))
        assertEquals(0, count(entry("2026-01-10", income = true), "2026-02-09", 1))
        assertEquals(0, count(entry("2026-01-10", transferId = "T"), "2026-02-09", 1))
    }
}
