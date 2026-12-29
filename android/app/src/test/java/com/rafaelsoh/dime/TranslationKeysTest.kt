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
        "Export Backup", "Import Backup", "Rate on Google Play", "Privacy Policy",
        "This file is empty.", "This file isn't a Dime backup, or it's damaged.",
        "This backup is from a newer version of Dime. Update Dime, then try again.",
        "This isn't a file from Export Data.", "Line %lld of this file can't be read.", "%lld were already in Dime.",
        "All four template slots are filled.",
        "Average: %@",
        "Some exchange rates are missing. Refresh them in Settings and try again.",
        "Tap to log an expense.",
        "This transfer couldn’t be saved. Check the accounts and exchange rates.",
    )

    /** iOS text that iOS itself doesn't translate yet, so it's English there too. */
    private val untranslatedOnIos = setOf(
        "Haptics", "Haptic Feedback", "The 'Excessive' mode makes the entire numpad haptic.", "Feature Request",
        "Follow Dime on X", "Follow Rafael on X", "Start of Month", "Display on Log Page", "Limit to 14-Day Outlook",
        "Don't worry, even if you do hide them there, you will aways be able to find all upcoming transactions right here.",
        "Import Data", "Import Complete", "1 transaction was added to Dime.", "%lld transactions were added to Dime.",
        "Couldn't Read File", "Couldn't Open File",
        // The categories page.
        "Added %@", "Edited %@", "Duplicate Emoji", "Colour", "Edit Categories", "Emoji",
        "Filter",
        "Suggestions",
        "Trip",
        "Automatic",
        "Clear",
        "Uncategorised",
        // Insights.
        "Previous week", "Next week", "Previous month", "Next month", "Previous quarter", "Next quarter", "Previous year", "Next year",
        "%lld%% paid off", "Done this month", "Done for %@", "%@ of %@ this month", "%@ of %@ in %@", "Reached %@", "%lld%% of %@", "Goals & debts",
    )

    @Test fun everyKeyIsTranslated() {
        // English lists only the keys en.lproj has; others, such as "Theme", are translated but use the key as English.
        val known = File("src/main/assets/strings").listFiles()!!.flatMap { file ->
            val table = Json.parseToJsonElement(file.readText()).jsonObject
            table["strings"]!!.jsonObject.keys + table["plurals"]!!.jsonObject.keys
        }.toSet() + androidOnly + untranslatedOnIos

        val call = Regex("""(?<![A-Za-z0-9_.])t\(\s*"((?:[^"\\$]|\\.)*)"""")
        val unknown = File("src/main/java").walk().filter { it.extension == "kt" }.flatMap { file ->
            call.findAll(file.readText()).map { it.groupValues[1].replace("\\\"", "\"").replace("\\n", "\n") }
                .filter { it !in known }
                .map { "${file.name}: \"$it\"" }
        }.toList()

        assertTrue("Not iOS keys:\n" + unknown.joinToString("\n"), unknown.isEmpty())
    }
}
