package com.rafaelsoh.dime.domain.currency

import kotlinx.coroutines.flow.update
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import java.util.NavigableMap
import java.util.TreeMap

enum class RateSource { CurrencyApi, Frankfurter }

data class RefreshResult(val addedDays: Int, val failedRequests: Int)

/**
 * Daily exchange rates, as units of each currency one US dollar bought, cached in [file]. The cache can always
 * be fetched again, so a file that can't be read is ignored. Days are calendar days in [zone].
 */
class ExchangeRateStore(
    private val file: File,
    private val zone: ZoneId = ZoneId.systemDefault(),
    private val download: suspend (URL) -> ByteArray? = ::httpGet,
) : ExchangeRates {
    private data class State(
        val days: NavigableMap<LocalDate, Map<String, Double>> = TreeMap(),
        /** Past days a provider answered for without rates, such as weekends, so they aren't asked for again. */
        val coveredDays: Set<LocalDate> = emptySet(),
        val latestSource: RateSource? = null,
        val lastUpdated: Instant? = null,
    )

    @Serializable
    private class CacheFile(
        val version: Int,
        val days: Map<String, Map<String, Double>>,
        val coveredDays: List<String>,
        val latestSource: RateSource?,
        val lastUpdated: String?,
    )

    internal data class Request(val urls: List<String>, val days: List<LocalDate>, val latest: Boolean = false)

    // Replaced whole, never changed, so lookups on any thread see a consistent cache.
    @Volatile private var state = load()
    private val refreshing = Mutex()
    override val changes = MutableStateFlow(0)

    /** When the latest rates were last fetched. */
    val lastUpdated get() = state.lastUpdated
    val latestSource get() = state.latestSource
    /** Days with rates on this device. */
    val dayCount get() = state.days.size

    /** The exact day, then the nearest earlier day that has the currency, then a later day within a month. */
    override fun unitsPerDollar(currency: String, on: Instant): Double? {
        val code = currency.uppercase()
        val day = dayOf(on)
        val days = state.days

        days.headMap(day, true).descendingMap().values.firstNotNullOfOrNull { it[code] }?.let { return it }

        // A later day's rate stands in only for a recent gap. Years-old amounts in a currency without history
        // would be badly wrong at today's rate, so they're left out instead.
        return days.tailMap(day, false).entries
            .takeWhile { ChronoUnit.DAYS.between(day, it.key) <= MAX_DAYS_TO_LATER_RATE }
            .firstNotNullOfOrNull { it.value[code] }
    }

    /**
     * Fetches the latest rates once a day, or when [force] is set, then the past days of [dates] that aren't
     * cached, up to [MAX_REQUESTS] requests. Today and later days use the latest rates. Safe to call often.
     */
    suspend fun refresh(dates: Collection<Instant>, now: Instant, force: Boolean = false): RefreshResult =
        refreshing.withLock {
            var sent = 0
            var added = 0
            var failed = 0

            suspend fun send(request: Request) {
                if (sent++ > 0) delay(DELAY_BETWEEN_REQUESTS_MS)
                val fetched = fetch(request.urls)
                if (fetched == null) failed++ else added += store(fetched.first, fetched.second, request, now)
            }

            if (force || needsLatest(now)) send(Request(LATEST_URLS, days = emptyList(), latest = true))
            requests(missingDays(dates, now)).take(MAX_REQUESTS - sent).forEach { send(it) }
            RefreshResult(added, failed)
        }

    private fun dayOf(instant: Instant) = instant.atZone(zone).toLocalDate()

    private fun needsLatest(now: Instant): Boolean {
        val lastUpdated = state.lastUpdated ?: return true
        return lastUpdated > now || dayOf(lastUpdated) != dayOf(now)
    }

    private fun missingDays(dates: Collection<Instant>, now: Instant): List<LocalDate> {
        val state = state
        val today = dayOf(now)
        return dates.map(::dayOf).distinct()
            .filter { it < today && it >= FRANKFURTER_FIRST_DAY }
            .filter { it !in state.days && it !in state.coveredDays }
            .sorted()
    }

    /** Tries each mirror in turn, and returns the first answer that could be read. */
    private suspend fun fetch(urls: List<String>): Pair<RateSource, Map<LocalDate, Map<String, Double>>>? {
        for (url in urls) {
            val bytes = download(URL(url)) ?: continue
            parseCurrencyApi(bytes)?.let { return RateSource.CurrencyApi to it }
            parseFrankfurter(bytes)?.let { return RateSource.Frankfurter to it }
        }
        return null
    }

    private suspend fun store(
        source: RateSource,
        fetched: Map<LocalDate, Map<String, Double>>,
        request: Request,
        now: Instant,
    ): Int {
        val old = state
        val days = TreeMap(old.days)
        // The latest rates replace any cached for their day, which may be from earlier that day.
        val added = if (request.latest) fetched else fetched.filterKeys { it !in days }
        days.putAll(added)

        // Recent days may only be missing because they haven't been published yet.
        val settled = dayOf(now).minusDays(7)
        val covered = request.days.filter { it !in days && it < settled }
        var new = old.copy(days = days, coveredDays = old.coveredDays + covered)
        if (request.latest) new = new.copy(latestSource = source, lastUpdated = now)

        state = new
        changes.update { it + 1 }
        save(new)
        return added.size
    }

    private fun load(): State = try {
        val saved = Json.decodeFromString<CacheFile>(file.readText())
        check(saved.version == CACHE_VERSION)
        State(
            days = TreeMap(saved.days.mapKeys { LocalDate.parse(it.key) }),
            coveredDays = saved.coveredDays.mapTo(HashSet(), LocalDate::parse),
            latestSource = saved.latestSource,
            lastUpdated = saved.lastUpdated?.let(Instant::parse),
        )
    } catch (e: Exception) {
        // Missing, unreadable or from another version: start over.
        State()
    }

    private suspend fun save(state: State) = withContext(Dispatchers.IO) {
        val saved = CacheFile(
            version = CACHE_VERSION,
            days = state.days.mapKeys { it.key.toString() },
            coveredDays = state.coveredDays.map { it.toString() },
            latestSource = state.latestSource,
            lastUpdated = state.lastUpdated?.toString(),
        )
        try {
            file.writeText(Json.encodeToString(saved))
        } catch (e: IOException) {
            // The rates stay in memory, and the next save tries again.
        }
    }

    internal companion object {
        const val MAX_REQUESTS = 40
        private const val DELAY_BETWEEN_REQUESTS_MS = 250L
        private const val MAX_DAYS_TO_LATER_RATE = 31
        private const val CACHE_VERSION = 1

        // fawazahmed0/exchange-api has history from this day; Frankfurter covers earlier days back to 1999.
        private val CURRENCY_API_FIRST_DAY = LocalDate.of(2024, 3, 2)
        private val FRANKFURTER_FIRST_DAY = LocalDate.of(1999, 1, 4)

        val LATEST_URLS = currencyApiUrls("latest", "latest") + frankfurterUrl("latest")

        /**
         * Recent days go to exchange-api a day at a time, falling back to Frankfurter. Older days go to Frankfurter,
         * a year per request.
         */
        fun requests(days: List<LocalDate>): List<Request> {
            val (recent, older) = days.sorted().partition { it >= CURRENCY_API_FIRST_DAY }
            // Newest first, so the days most likely to be looked at are fetched before the request limit.
            val recentRequests = recent.reversed().map { day ->
                // npm version tags have no zero padding.
                val tag = "${day.year}.${day.monthValue}.${day.dayOfMonth}"
                Request(currencyApiUrls(tag, "$day") + frankfurterUrl("$day"), listOf(day))
            }
            val olderRequests = older.groupBy { it.year }.values.reversed().map { year ->
                val path = if (year.size == 1) "${year[0]}" else "${year.first()}..${year.last()}"
                Request(listOf(frankfurterUrl(path)), year)
            }
            return recentRequests + olderRequests
        }

        private fun currencyApiUrls(tag: String, subdomain: String) = listOf(
            "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@$tag/v1/currencies/usd.min.json",
            "https://$subdomain.currency-api.pages.dev/v1/currencies/usd.min.json",
        )

        private fun frankfurterUrl(path: String) = "https://api.frankfurter.dev/v1/$path?base=USD"

        /** `{"date": "2025-03-01", "usd": {"eur": 0.96, …}}` */
        fun parseCurrencyApi(bytes: ByteArray): Map<LocalDate, Map<String, Double>>? {
            val root = parseObject(bytes) ?: return null
            val day = root.day("date") ?: return null
            val rates = (root["usd"] as? JsonObject)?.let(::cleaned) ?: return null
            return if (rates.isEmpty()) null else mapOf(day to rates)
        }

        /**
         * `{"base": "USD", "date": "2020-01-02", "rates": {…}}`, or for a range
         * `{"base": "USD", "start_date": …, "end_date": …, "rates": {"2020-01-02": {…}, …}}`.
         */
        fun parseFrankfurter(bytes: ByteArray): Map<LocalDate, Map<String, Double>>? {
            val root = parseObject(bytes) ?: return null
            if (root.string("base")?.uppercase() != "USD") return null
            val rates = root["rates"] as? JsonObject ?: return null
            val day = root.day("date")
            val days = if (day != null) {
                mapOf(day to cleaned(rates))
            } else {
                rates.mapNotNull { (key, value) ->
                    val rangeDay = parseDay(key) ?: return@mapNotNull null
                    (value as? JsonObject)?.let { rangeDay to cleaned(it) }
                }.toMap()
            }
            return days.filterValues { it.isNotEmpty() }.ifEmpty { null }
        }

        private fun parseObject(bytes: ByteArray) =
            runCatching { Json.parseToJsonElement(bytes.decodeToString()) as? JsonObject }.getOrNull()

        private fun JsonObject.string(key: String) = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content

        private fun JsonObject.day(key: String) = string(key)?.let(::parseDay)

        private fun parseDay(text: String) = runCatching { LocalDate.parse(text) }.getOrNull()

        /** Upper-case codes with usable numbers only. */
        private fun cleaned(rates: JsonObject) = rates.mapNotNull { (code, value) ->
            val number = (value as? JsonPrimitive)?.takeUnless { it.isString }?.content?.toDoubleOrNull()
            number?.takeIf { it.isFinite() && it > 0 }?.let { code.uppercase() to it }
        }.toMap()
    }
}

private suspend fun httpGet(url: URL): ByteArray? = withContext(Dispatchers.IO) {
    try {
        val connection = url.openConnection() as HttpURLConnection
        connection.connectTimeout = 20_000
        connection.readTimeout = 20_000
        try {
            if (connection.responseCode in 200..299) connection.inputStream.use { it.readBytes() } else null
        } finally {
            connection.disconnect()
        }
    } catch (e: IOException) {
        null
    }
}
