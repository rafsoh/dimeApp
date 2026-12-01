package com.rafaelsoh.dime

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Every `t("…")` key must be an iOS key, so it's translated in all 28 languages. A key that isn't (a typo,
 * or wording that differs from iOS) would silently stay English.
 */
class TranslationKeysTest {
    /** Text Android has and iOS doesn't. It stays English until it's translated; keep this short. */
    private val androidOnly = setOf(
        // iOS's categories page has these too, but no translations for them.
        "Added %@", "Edited %@", "Duplicate Emoji", "Colour", "Edit Categories",
    )

    @Test fun everyKeyIsTranslated() {
        val english = Json.parseToJsonElement(File("src/main/assets/strings/en.json").readText()).jsonObject
        val known = english["strings"]!!.jsonObject.keys + english["plurals"]!!.jsonObject.keys + androidOnly

        val call = Regex("""(?<![A-Za-z0-9_.])t\(\s*"((?:[^"\\$]|\\.)*)"""")
        val unknown = File("src/main/java").walk().filter { it.extension == "kt" }.flatMap { file ->
            call.findAll(file.readText()).map { it.groupValues[1].replace("\\\"", "\"").replace("\\n", "\n") }
                .filter { it !in known }
                .map { "${file.name}: \"$it\"" }
        }.toList()

        assertTrue("Not iOS keys:\n" + unknown.joinToString("\n"), unknown.isEmpty())
    }
}
