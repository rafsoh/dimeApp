package com.rafaelsoh.dime

import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.util.Locale

@RunWith(AndroidJUnit4::class)
@Config(sdk = [36])
class StringsTest {
    private val assets get() = ApplicationProvider.getApplicationContext<android.content.Context>().assets

    @After fun english() = Strings.load(assets, Locale.ENGLISH)

    @Test fun translatesByTheIosKey() {
        Strings.load(assets, Locale.GERMAN)
        assertEquals("Los geht’s", t("Get Started"))
        // A key with no translation is its own text.
        assertEquals("Not a key", t("Not a key"))
    }

    @Test fun symbolicKeysFallBackToEnglish() {
        Strings.load(assets, Locale.ENGLISH)
        assertEquals("Dime", t("dime_name"))
    }

    @Test fun plurals() {
        Strings.load(assets, Locale.ENGLISH)
        assertEquals("1 transaction", t("%lld transactions", 1))
        assertEquals("3 transactions", t("%lld transactions", 3))
        assertEquals("1 day left", t("%lld days left", 1))
        // The number can come after an amount.
        val goal = "It starts with the %@ in it now. Its %lld expenses become spending from the goal: they still count in Insights, but no longer against your budgets. Nothing is deleted."
        assertTrue(t(goal, "$20.00", 1).startsWith("It starts with the $20.00 in it now. Its 1 expense becomes"))
        assertTrue(t(goal, "$20.00", 3).startsWith("It starts with the $20.00 in it now. Its 3 expenses become"))
    }

    @Test fun choosesTheClosestTranslation() {
        val available = listOf("de", "en", "pt-BR", "zh-Hans", "zh-Hant")
        assertEquals("zh-Hant", Strings.tagFor(Locale.forLanguageTag("zh-TW"), available))
        assertEquals("zh-Hans", Strings.tagFor(Locale.forLanguageTag("zh-CN"), available))
        assertEquals("zh-Hant", Strings.tagFor(Locale.forLanguageTag("zh-Hant-SG"), available))
        assertEquals("pt-BR", Strings.tagFor(Locale.forLanguageTag("pt-PT"), available))
        assertEquals("de", Strings.tagFor(Locale.forLanguageTag("de-AT"), available))
        assertEquals(null, Strings.tagFor(Locale.forLanguageTag("sv-SE"), available))
    }

    @Test fun iosFormatsBecomeJavaFormats() {
        assertEquals("%s left of %s", Strings.javaFormat("%@ left of %@"))
        assertEquals("%2\$s, %1\$d", Strings.javaFormat("%2$@, %1\$lld"))
        assertEquals("50%% of %d", Strings.javaFormat("50% of %lld"))
        assertEquals("Spent 40%", t("Spent 40%"))
        assertEquals("Spent 40% of $5", t("Spent 40% of %@", "$5"))
    }
}
