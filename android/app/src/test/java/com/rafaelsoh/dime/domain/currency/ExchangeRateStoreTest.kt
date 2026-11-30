package com.rafaelsoh.dime.domain.currency

import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset

class ExchangeRateStoreTest {
    @get:Rule val folder = TemporaryFolder()

    private val file get() = File(folder.root, "exchange_rates.json")
    private val responses = mutableMapOf<String, String>()
    private val requested = mutableListOf<String>()
    private val now = date("2025-06-10")

    private fun store() = ExchangeRateStore(file, ZoneOffset.UTC) { url ->
        requested += url.toString()
        responses[url.toString()]?.toByteArray()
    }

    private fun day(text: String) = LocalDate.parse(text)

    private fun date(day: String, hour: Int = 12): Instant = day(day).atTime(hour, 0).toInstant(ZoneOffset.UTC)

    private fun urls(day: String) = ExchangeRateStore.requests(listOf(day(day))).single().urls

    private fun currencyApi(day: String, vararg rates: Pair<String, Double>) =
        """{"date": "$day", "usd": {${rates.joinToString { "\"${it.first.lowercase()}\": ${it.second}" }}}}"""

    private fun frankfurter(day: String, vararg rates: Pair<String, Double>) =
        """{"base": "USD", "date": "$day", "rates": {${rates.joinToString { "\"${it.first}\": ${it.second}" }}}}"""

    // Days and URLs

    @Test
    fun requestUrls() {
        assertEquals(
            listOf(
                "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@2025.3.1/v1/currencies/usd.min.json",
                "https://2025-03-01.currency-api.pages.dev/v1/currencies/usd.min.json",
                "https://api.frankfurter.dev/v1/2025-03-01?base=USD",
            ),
            urls("2025-03-01"),
        )
        assertEquals(
            listOf(
                "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.min.json",
                "https://latest.currency-api.pages.dev/v1/currencies/usd.min.json",
                "https://api.frankfurter.dev/v1/latest?base=USD",
            ),
            ExchangeRateStore.LATEST_URLS,
        )
        assertEquals(listOf("https://api.frankfurter.dev/v1/2020-01-02?base=USD"), urls("2020-01-02"))
    }

    @Test
    fun recentDaysUseExchangeApiAndOlderDaysAreBatchedByYear() {
        val days = listOf("2019-11-30", "2019-05-04", "2021-02-03", "2024-03-01", "2024-03-02", "2025-06-07")

        val requests = ExchangeRateStore.requests(days.map(::day))

        assertEquals(
            listOf(listOf("2025-06-07"), listOf("2024-03-02"), listOf("2024-03-01"), listOf("2021-02-03"), listOf("2019-05-04", "2019-11-30")),
            requests.map { request -> request.days.map { it.toString() } },
        )
        assertEquals(urls("2024-03-02"), requests[1].urls)
        assertEquals(listOf("https://api.frankfurter.dev/v1/2024-03-01?base=USD"), requests[2].urls)
        assertEquals(listOf("https://api.frankfurter.dev/v1/2019-05-04..2019-11-30?base=USD"), requests[4].urls)
    }

    // Parsing

    @Test
    fun parsesBothProviders() {
        val exchange = ExchangeRateStore.parseCurrencyApi(
            """{"date": "2025-03-01", "usd": {"eur": 0.96, "jpy": 150, "bad": 0, "neg": -1, "str": "x", "nul": null}}""".toByteArray(),
        )
        assertEquals(mapOf(day("2025-03-01") to mapOf("EUR" to 0.96, "JPY" to 150.0)), exchange)

        val single = ExchangeRateStore.parseFrankfurter(
            """{"amount": 1.0, "base": "USD", "date": "2020-01-02", "rates": {"EUR": 0.89, "GBP": 0.76}}""".toByteArray(),
        )
        assertEquals(mapOf(day("2020-01-02") to mapOf("EUR" to 0.89, "GBP" to 0.76)), single)

        val range = ExchangeRateStore.parseFrankfurter(
            """{"amount": 1.0, "base": "USD", "start_date": "2020-01-02", "end_date": "2020-01-03", "rates": {"2020-01-02": {"EUR": 0.89}, "2020-01-03": {"EUR": 0.9}}}""".toByteArray(),
        )
        assertEquals(2, range?.size)
        assertEquals(0.9, range?.get(day("2020-01-03"))?.get("EUR"))

        assertNull(ExchangeRateStore.parseFrankfurter("""{"base": "EUR", "date": "2020-01-02", "rates": {"USD": 1.1}}""".toByteArray()))
        assertNull(ExchangeRateStore.parseCurrencyApi("<html>".toByteArray()))
        assertNull(ExchangeRateStore.parseCurrencyApi("""{"date": "2025-03-01", "usd": {}}""".toByteArray()))
        assertNull(ExchangeRateStore.parseCurrencyApi("""{"date": "2025-13-01", "usd": {"eur": 0.96}}""".toByteArray()))
        // Each provider's answer is unreadable as the other's.
        assertNull(ExchangeRateStore.parseCurrencyApi(frankfurter("2020-01-02", "EUR" to 0.89).toByteArray()))
        assertNull(ExchangeRateStore.parseFrankfurter(currencyApi("2025-03-01", "EUR" to 0.96).toByteArray()))
    }

    // Refreshing and looking up

    @Test
    fun refreshFetchesLatestAndMissingDaysOnce() = runTest {
        val store = store()
        responses[ExchangeRateStore.LATEST_URLS[0]] = currencyApi("2025-06-09", "EUR" to 0.9, "JPY" to 140.0)
        responses[urls("2025-03-01")[0]] = currencyApi("2025-03-01", "EUR" to 0.95)
        responses["https://api.frankfurter.dev/v1/2020-01-02..2020-01-06?base=USD"] =
            """{"base": "USD", "start_date": "2020-01-02", "end_date": "2020-01-06", "rates": {"2020-01-02": {"EUR": 0.89}, "2020-01-03": {"EUR": 0.893}, "2020-01-06": {"EUR": 0.894}}}"""

        val dates = listOf(date("2025-03-01"), date("2025-03-01", hour = 20), date("2020-01-02"), date("2020-01-04"), date("2020-01-06"), now)
        val result = store.refresh(dates, now)

        assertEquals(RefreshResult(addedDays = 5, failedRequests = 0), result)
        assertEquals(
            listOf(ExchangeRateStore.LATEST_URLS[0], urls("2025-03-01")[0], "https://api.frankfurter.dev/v1/2020-01-02..2020-01-06?base=USD"),
            requested,
        )
        assertEquals(0.95, store.unitsPerDollar("EUR", date("2025-03-01")))
        assertEquals(0.893, store.unitsPerDollar("eur", date("2020-01-03")))
        // A Saturday uses Friday's rate.
        assertEquals(0.893, store.unitsPerDollar("EUR", date("2020-01-04")))
        assertEquals(0.9, store.unitsPerDollar("EUR", now))
        assertEquals(RateSource.CurrencyApi, store.latestSource)
        assertEquals(now, store.lastUpdated)

        // Kept in the file, along with the days that had no rates.
        val reloaded = store()
        assertEquals(0.893, reloaded.unitsPerDollar("EUR", date("2020-01-04")))
        assertEquals(RateSource.CurrencyApi, reloaded.latestSource)
        assertEquals(now, reloaded.lastUpdated)

        requested.clear()
        store.refresh(dates, now.plusSeconds(3_600))
        reloaded.refresh(dates, now.plusSeconds(3_600))
        assertEquals(emptyList<String>(), requested)

        // Today's transaction becomes a past day tomorrow and is fetched then, so it's left out here.
        store.refresh(dates.dropLast(1), now.plusSeconds(86_400))
        assertEquals(listOf(ExchangeRateStore.LATEST_URLS[0]), requested)
    }

    @Test
    fun lookupFallsBackToEarlierDaysThenARecentLaterDayAndNeverGuesses() = runTest {
        val store = store()
        responses[ExchangeRateStore.LATEST_URLS[0]] = currencyApi("2025-06-09", "EUR" to 0.9, "THB" to 33.0)
        responses[urls("2025-01-01")[0]] = currencyApi("2025-01-01", "EUR" to 0.97)
        store.refresh(listOf(date("2025-01-01")), now)

        assertEquals(0.97, store.unitsPerDollar("EUR", date("2025-02-15")))
        assertEquals(0.97, store.unitsPerDollar("EUR", date("2024-12-15")))
        assertNull(store.unitsPerDollar("EUR", date("2024-06-01")))
        assertEquals(33.0, store.unitsPerDollar("THB", date("2025-05-20")))
        assertNull(store.unitsPerDollar("THB", date("2025-02-15")))
        assertNull(store.unitsPerDollar("XYZ", date("2025-02-15")))

        val converter = CurrencyConverter("EUR", store)
        assertNull(converter.convert(BigDecimal.TEN, "XYZ", now))
        assertEquals(BigDecimal("9.7"), converter.convert(BigDecimal.TEN, "USD", date("2025-01-01"))?.stripTrailingZeros())
    }

    @Test
    fun mirrorAndFrankfurterFallbacks() = runTest {
        val store = store()
        responses[ExchangeRateStore.LATEST_URLS[2]] = frankfurter("2025-06-09", "EUR" to 0.91)
        responses[urls("2025-03-01")[1]] = currencyApi("2025-03-01", "EUR" to 0.95)
        responses[urls("2025-03-02")[2]] = frankfurter("2025-02-28", "EUR" to 0.96)

        val result = store.refresh(listOf(date("2025-03-01"), date("2025-03-02")), now)

        assertEquals(0, result.failedRequests)
        assertEquals(RateSource.Frankfurter, store.latestSource)
        assertEquals(0.91, store.unitsPerDollar("EUR", now))
        assertEquals(0.95, store.unitsPerDollar("EUR", date("2025-03-01")))
        assertEquals(0.96, store.unitsPerDollar("EUR", date("2025-02-28")))
    }

    @Test
    fun failuresAreRetriedLaterAndCountedNotGuessed() = runTest {
        val store = store()

        val result = store.refresh(listOf(date("2025-03-01")), now)

        assertEquals(RefreshResult(addedDays = 0, failedRequests = 2), result)
        assertNull(store.unitsPerDollar("EUR", date("2025-03-01")))
        assertNull(store.lastUpdated)

        requested.clear()
        store.refresh(listOf(date("2025-03-01")), now)
        assertEquals(ExchangeRateStore.LATEST_URLS + urls("2025-03-01"), requested)
    }

    @Test
    fun recentDaysWithoutRatesAreAskedForAgain() = runTest {
        val store = store()
        responses[ExchangeRateStore.LATEST_URLS[0]] = currencyApi("2025-06-10", "EUR" to 0.9)
        // Providers answer for the day before, as they do for days they have no rates for.
        responses[urls("2025-05-31")[0]] = currencyApi("2025-05-30", "EUR" to 0.88)
        responses[urls("2025-06-07")[0]] = currencyApi("2025-06-06", "EUR" to 0.89)
        val dates = listOf(date("2025-05-31"), date("2025-06-07"))
        store.refresh(dates, now)

        requested.clear()
        store.refresh(dates, now)

        // Within a week, a day may not be published yet.
        assertEquals(listOf(urls("2025-06-07")[0]), requested)
    }

    @Test
    fun requestsPerRefreshAreLimited() = runTest {
        val store = store()
        val dates = (0L until 50L).map { date("2025-01-01").plusSeconds(it * 86_400) }

        val result = store.refresh(dates, now)

        assertEquals(ExchangeRateStore.MAX_REQUESTS, result.failedRequests)
        // Every request tries each of its three mirrors.
        assertEquals(3 * ExchangeRateStore.MAX_REQUESTS, requested.size)
    }

    @Test
    fun onlyPastDaysWithinProviderHistoryAreFetched() = runTest {
        val store = store()
        responses[ExchangeRateStore.LATEST_URLS[0]] = currencyApi("2025-06-10", "EUR" to 0.9)

        store.refresh(listOf(now, date("2025-06-11"), date("1998-12-31"), date("2025-06-09")), now)

        assertEquals(listOf(ExchangeRateStore.LATEST_URLS[0]) + urls("2025-06-09"), requested)
    }

    // Cache file

    @Test
    fun corruptCacheIsIgnoredAndReplaced() = runTest {
        file.writeText("{not json")
        val store = store()
        assertNull(store.unitsPerDollar("EUR", now))

        responses[ExchangeRateStore.LATEST_URLS[0]] = currencyApi("2025-06-09", "EUR" to 0.9)
        store.refresh(emptyList(), now)

        assertEquals(0.9, store().unitsPerDollar("EUR", now))
    }

    @Test
    fun cacheFromAnotherFormatVersionIsIgnored() = runTest {
        responses[ExchangeRateStore.LATEST_URLS[0]] = currencyApi("2025-06-09", "EUR" to 0.9)
        store().refresh(emptyList(), now)
        assertNotNull(store().unitsPerDollar("EUR", now))

        file.writeText(file.readText().replace("\"version\":1", "\"version\":99"))

        assertNull(store().unitsPerDollar("EUR", now))
        assertNull(store().lastUpdated)
    }
}
