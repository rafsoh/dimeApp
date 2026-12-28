package com.rafaelsoh.dime.domain

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

class CurrenciesTest {
    private val us = Locale.US
    private val all = Currencies.all("USD", us)

    @Test fun listsIosCurrenciesByCode() {
        assertEquals(Currencies.codes, all.map { it.code })
        assertEquals("US Dollar", all.first { it.code == "USD" }.name)
        assertEquals(all.map { it.code }.sorted(), all.map { it.code })
    }

    @Test fun includesAMainCurrencyIosDoesntList() {
        val withDobra = Currencies.all("stn", us)
        assertEquals(Currencies.codes.size + 1, withDobra.size)
        assertTrue(withDobra.any { it.code == "STN" })
        assertEquals(withDobra.map { it.code }.sorted(), withDobra.map { it.code })
    }

    @Test fun listsTheOuguiyaAndBolivar() {
        // The exact names differ between Java versions ("Venezuelan Bolívar", "… Soberano").
        assertTrue(all.first { it.code == "MRU" }.name.startsWith("Mauritanian"))
        assertTrue(all.first { it.code == "VES" }.name.startsWith("Venezuelan"))
    }

    @Test fun namesFollowTheLanguage() {
        assertEquals("Japanischer Yen", Currencies.all("EUR", Locale.GERMANY).first { it.code == "JPY" }.name)
    }

    @Test fun searchesCodesAndNamesIgnoringCase() {
        assertEquals(listOf("SGD"), Currencies.search(all, " sgd ", us).map { it.code })
        val dollars = Currencies.search(all, "DOLLAR", us).map { it.code }
        assertTrue("USD" in dollars && "SGD" in dollars && "AUD" in dollars)
        assertTrue("EUR" !in dollars)
        assertEquals(all, Currencies.search(all, "  ", us))
        assertTrue(Currencies.search(all, "zzz", us).isEmpty())
    }
}
