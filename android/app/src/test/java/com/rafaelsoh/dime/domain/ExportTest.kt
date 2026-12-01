package com.rafaelsoh.dime.domain

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.YearMonth

class ExportTest {
    private val jan24 = YearMonth.of(2024, 1)
    private val dec24 = YearMonth.of(2024, 12)
    private val feb25 = YearMonth.of(2025, 2)
    private val catalog = ExportCatalog(listOf(feb25, jan24, feb25, dec24, jan24, jan24))

    @Test fun periodsHoldTheirMonths() {
        assertTrue(jan24 in ExportPeriod.All)
        assertTrue(dec24 in ExportPeriod.Year(2024))
        assertFalse(feb25 in ExportPeriod.Year(2024))
        assertTrue(feb25 in ExportPeriod.Month(feb25))
        assertFalse(YearMonth.of(2025, 3) in ExportPeriod.Month(feb25))
        assertEquals(2025, ExportPeriod.Month(feb25).year)
        assertNull(ExportPeriod.All.year)
    }

    @Test fun filesAreNamedAfterThePeriod() {
        assertEquals("dime-export.csv", ExportPeriod.All.fileName)
        assertEquals("dime-export-2024.csv", ExportPeriod.Year(2024).fileName)
        assertEquals("dime-export-2025-02.csv", ExportPeriod.Month(feb25).fileName)
    }

    @Test fun catalogCountsEachMonth() {
        assertEquals(listOf(2025, 2024), catalog.years)
        assertEquals(3, catalog.count(jan24))
        assertEquals(0, catalog.count(YearMonth.of(2024, 6)))
        assertEquals(6, catalog.count(ExportPeriod.All))
        assertEquals(4, catalog.count(ExportPeriod.Year(2024)))
        assertEquals(2, catalog.count(ExportPeriod.Month(feb25)))
        assertFalse(catalog.isEmpty)
        assertTrue(ExportCatalog(emptyList()).isEmpty)
    }

    @Test fun spanIsTheFirstAndLastMonthWithTransactions() {
        assertEquals(jan24 to feb25, catalog.span(ExportPeriod.All))
        assertEquals(jan24 to dec24, catalog.span(ExportPeriod.Year(2024)))
        assertEquals(feb25 to feb25, catalog.span(ExportPeriod.Month(feb25)))
        assertNull(catalog.span(ExportPeriod.Year(2023)))
    }
}
