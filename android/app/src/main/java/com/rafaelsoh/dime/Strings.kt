package com.rafaelsoh.dime

import android.content.res.AssetManager
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.util.Locale

/**
 * The app's text in the user's language: `t("Missing Amount")`, like SwiftUI's `Text("Missing Amount")`.
 * Keys are the iOS keys (mostly the English text; see app/Localizations/en.lproj), and arguments use the iOS
 * format: `t("%lld transactions", count)`. Translations come from tools/strings2json.py. Without a
 * translation, the key itself is the text, so English and unit tests read correctly with nothing loaded.
 */
fun t(key: String, vararg args: Any): String = Strings.t(key, *args)

object Strings {
    @Serializable
    private class Table(val strings: Map<String, String> = emptyMap(), val plurals: Map<String, Map<String, String>> = emptyMap())

    private class Loaded(val locale: Locale, val strings: Map<String, String>, val plurals: Map<String, Map<String, String>>)

    @Volatile private var loaded = Loaded(Locale.ENGLISH, emptyMap(), emptyMap())
    private val json = Json { ignoreUnknownKeys = true }

    /** Loads [locale]'s text over English. Call when the activity starts, which it does again when the language changes. */
    fun load(assets: AssetManager, locale: Locale) {
        val available = assets.list("strings").orEmpty().map { it.removeSuffix(".json") }
        fun read(tag: String) = runCatching {
            json.decodeFromString(Table.serializer(), assets.open("strings/$tag.json").bufferedReader().use { it.readText() })
        }.getOrNull() ?: Table()

        val english = read("en")
        val chosen = tagFor(locale, available)?.takeUnless { it == "en" }?.let(::read) ?: Table()
        loaded = Loaded(locale, english.strings + chosen.strings, english.plurals + chosen.plurals)
    }

    fun t(key: String, vararg args: Any): String {
        val current = loaded
        val forms = current.plurals[key]
        // The plural follows the first number, which can come after an amount.
        val count = (args.firstOrNull { it is Number } as? Number)?.toLong()
        val text = if (forms != null && count != null) {
            forms[pluralCategory(current.locale, count)] ?: forms["other"] ?: key
        } else {
            current.strings[key] ?: key
        }
        return if (args.isEmpty()) text.replace("%%", "%") else String.format(current.locale, javaFormat(text), *args)
    }

    /** The translation to use for [locale]: script or region first (zh-Hant, pt-BR), then the language alone. */
    internal fun tagFor(locale: Locale, available: List<String>): String? {
        val language = locale.language
        val script = locale.script.ifEmpty {
            if (language == "zh") (if (locale.country in setOf("TW", "HK", "MO")) "Hant" else "Hans") else ""
        }
        return listOf("$language-$script", "$language-${locale.country}", language)
            .firstOrNull { it in available }
            ?: available.firstOrNull { it.startsWith("$language-") }
    }

    /** iOS's %@ and %lld become Java's %s and %d; a lone % is literal. */
    internal fun javaFormat(text: String): String =
        Regex("""%(\d+\$)?(@|lld|ld|llu|lu|d|i|u|\.?\d*f|%)?""").replace(text) { match ->
            val position = match.groupValues[1]
            when (val spec = match.groupValues[2]) {
                "" -> "%%"
                "%" -> "%%"
                "@" -> "%${position}s"
                "lld", "ld", "llu", "lu", "d", "i", "u" -> "%${position}d"
                else -> "%$position$spec"
            }
        }

    private fun pluralCategory(locale: Locale, count: Long): String =
        runCatching { android.icu.text.PluralRules.forLocale(locale).select(count.toDouble()) }.getOrNull()
            ?: if (count == 1L) "one" else "other"
}
