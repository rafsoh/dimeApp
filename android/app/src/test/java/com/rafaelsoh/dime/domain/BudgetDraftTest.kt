package com.rafaelsoh.dime.domain

import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.rafaelsoh.dime.Strings
import com.rafaelsoh.dime.data.db.Budget
import com.rafaelsoh.dime.data.db.BudgetPeriod
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.math.BigDecimal
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale

/** On Robolectric to load the English text: the period after "every" has a symbolic key. */
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36])
class BudgetDraftTest {
    private val zone = ZoneId.of("Asia/Singapore")
    // A Tuesday.
    private val today = LocalDate.of(2025, 2, 11)
    private val money = BudgetMoney("USD", showCents = true, locale = Locale.US)

    private fun draft(amount: String = "0", period: BudgetPeriod = BudgetPeriod.Month) =
        BudgetDraft.new("USD", decimalPoint = true, today, PeriodSettings()).let { draft ->
            draft.copy(entry = amount.fold(draft.entry) { entry, key -> if (key == '.') entry.point() else entry.type(key.digitToInt()) }, period = period)
        }

    @Before fun english() = Strings.load(ApplicationProvider.getApplicationContext<android.content.Context>().assets, Locale.ENGLISH)

    private fun midnight(day: LocalDate) = day.atStartOfDay(zone).toInstant()

    @Test fun periodsStartOnTheChosenDay() {
        assertEquals(today, draft(period = BudgetPeriod.Day).start(today))
        // iOS weekday 2 is Monday.
        assertEquals(LocalDate.of(2025, 2, 10), draft(period = BudgetPeriod.Week).copy(weekday = 2).start(today))
        assertEquals(LocalDate.of(2025, 2, 11), draft(period = BudgetPeriod.Week).copy(weekday = 3).start(today))
        assertEquals(LocalDate.of(2025, 2, 5), draft(period = BudgetPeriod.Week).copy(weekday = 4).start(today))
        assertEquals(LocalDate.of(2025, 2, 1), draft().start(today))
        assertEquals(LocalDate.of(2025, 1, 25), draft().copy(monthDay = 25).start(today))
        assertEquals(LocalDate.of(2024, 6, 1), draft(period = BudgetPeriod.Year).copy(yearStart = LocalDate.of(2024, 6, 1)).start(today))
    }

    @Test fun readsAsASentence() {
        assertEquals("$0", draft().amountText("USD", typing = false, locale = Locale.US))
        assertEquals("$460", draft("460").amountText("USD", typing = false, locale = Locale.US))
        assertEquals("$12.50", draft("12.5").amountText("USD", typing = false, locale = Locale.US))
        assertEquals("$12.", draft("12.").amountText("USD", typing = true, locale = Locale.US))
        assertEquals("the 1st", draft().startText(Locale.US))
        assertEquals("the 22nd", draft().copy(monthDay = 22).startText(Locale.US))
        assertEquals("the 13th", draft().copy(monthDay = 13).startText(Locale.US))
        assertEquals("Sunday", draft(period = BudgetPeriod.Week).startText(Locale.US))
        assertEquals("", draft(period = BudgetPeriod.Day).startText(Locale.US))
        assertEquals("month", draft().periodText)
        assertEquals(listOf("Daily", "Weekly", "Monthly", "Yearly"), BudgetPeriod.entries.map { it.adjective })
        assertEquals("≈ $15 a day", draft("460").perDayHint("USD", Locale.US))
        assertEquals("≈ $1.43 a day", draft("10", BudgetPeriod.Week).perDayHint("USD", Locale.US))
        assertNull(draft("10", BudgetPeriod.Day).perDayHint("USD", Locale.US))
        assertNull(draft().perDayHint("USD", Locale.US))
    }

    @Test fun editsStartFromTheBudget() {
        val budget = Budget(categoryId = "FOOD", amount = BigDecimal("12.5"), period = BudgetPeriod.Week, start = midnight(LocalDate.of(2025, 1, 6)), rolloverEnabled = true)
        val draft = BudgetDraft.of(budget, "USD", decimalPoint = true, today, zone, PeriodSettings())
        assertEquals("FOOD", draft.categoryId)
        assertEquals(2, draft.weekday)
        assertTrue(draft.rollover)
        assertFalse(draft.missingCategory)
        assertEquals(0, BigDecimal("12.5").compareTo(draft.entry.amount))
    }

    @Test fun newBudgetsStartRolloverThisPeriod() {
        val budget = draft("300").copy(overall = true, rollover = true).toBudget(null, today, zone, BigDecimal.ONE)
        assertEquals(Budget.OVERALL_ID, budget.id)
        assertTrue(budget.isOverall)
        assertEquals(midnight(LocalDate.of(2025, 2, 1)), budget.start)
        assertEquals(midnight(LocalDate.of(2025, 2, 1)), budget.rolloverAnchor)
        assertEquals(BigDecimal.ZERO, budget.rolloverBalance)
        assertNull(rolloverNotice(draft("300"), null, BigDecimal.ONE, today, zone, money))
    }

    @Test fun changingTheAmountKeepsTheCarry() {
        val original = Budget(
            categoryId = "FOOD", amount = BigDecimal("200"), period = BudgetPeriod.Month, start = midnight(LocalDate.of(2024, 11, 1)),
            rolloverEnabled = true, rolloverAnchor = midnight(LocalDate.of(2024, 11, 1)),
        )
        val edited = BudgetDraft.of(original, "USD", true, today, zone, PeriodSettings()).copy(entry = draft("250").entry)
        assertEquals(RolloverChange.LockIn, edited.rolloverChange(original, today, zone))

        val saved = edited.toBudget(original, today, zone, BigDecimal("42"))
        assertEquals(original.id, saved.id)
        assertEquals(BigDecimal("250"), saved.amount)
        assertEquals(midnight(LocalDate.of(2025, 2, 1)), saved.rolloverAnchor)
        assertEquals(BigDecimal("42"), saved.rolloverBalance)

        val notice = rolloverNotice(edited, original, BigDecimal("42"), today, zone, money)!!
        assertEquals("Apply from this period?", notice.title)
        assertEquals("The new amount applies from this period on, and earlier periods keep the old one. The $42.00 left over from earlier periods is kept.", notice.message)
    }

    @Test fun noticesExplainWhatHappensToTheCarry() {
        val original = Budget(
            categoryId = "FOOD", amount = BigDecimal("200"), period = BudgetPeriod.Month, start = midnight(LocalDate.of(2025, 2, 1)),
            rolloverEnabled = true, rolloverAnchor = midnight(LocalDate.of(2025, 1, 1)),
        )
        val draft = BudgetDraft.of(original, "USD", true, today, zone, PeriodSettings())
        assertNull(rolloverNotice(draft, original, BigDecimal("5"), today, zone, money))

        val off = rolloverNotice(draft.copy(rollover = false), original, BigDecimal("-18"), today, zone, money)!!
        assertEquals("The $18.00 overspend from earlier periods will be cleared. Turning rollover back on starts fresh.", off.message)
        assertTrue(off.destructive)

        val weekly = rolloverNotice(draft.copy(period = BudgetPeriod.Week), original, BigDecimal.ZERO, today, zone, money)!!
        assertEquals("Changing how often this budget repeats restarts rollover from this period.", weekly.message)
        // Rollover that only began this period has nothing to lose.
        val fresh = original.copy(rolloverAnchor = midnight(LocalDate.of(2025, 2, 1)))
        assertNull(rolloverNotice(draft.copy(period = BudgetPeriod.Week), fresh, BigDecimal.ZERO, today, zone, money))
        assertEquals("Turn On Rollover", rolloverNotice(draft.copy(rollover = true), original.copy(rolloverEnabled = false), BigDecimal.ZERO, today, zone, money)!!.confirm)
    }

    @Test fun monthsCanStartOnTheirLastDay() {
        val last = draft("300").copy(monthDay = LAST_DAY_OF_MONTH)
        assertEquals(LocalDate.of(2025, 1, 31), last.start(today))
        // Never saved as the 28th, which would then stay the 28th.
        assertEquals(LocalDate.of(2025, 1, 31), last.start(LocalDate.of(2025, 2, 28)))
        assertEquals(LocalDate.of(2025, 4, 30), last.start(LocalDate.of(2025, 5, 30)))
        val saved = last.toBudget(null, today, zone, BigDecimal.ZERO)
        assertEquals(LAST_DAY_OF_MONTH, BudgetDraft.of(saved, "USD", true, today, zone, PeriodSettings()).monthDay)
    }

    @Test fun countsThePickedAccounts() {
        val choices = listOf("main", "card", "cash")
        val picked = draft("300").toggling("card")
        assertEquals(setOf("card"), picked.savedAccounts(choices))
        // The last one can't be unpicked, and picking every one is saved as all.
        assertEquals(setOf("card"), picked.toggling("card").savedAccounts(choices))
        assertNull(picked.toggling("main").toggling("cash").savedAccounts(choices))
        // Accounts that are gone don't count.
        assertNull(draft().copy(accounts = setOf("gone")).savedAccounts(choices))
        val budget = picked.toBudget(null, today, zone, BigDecimal.ZERO, choices)
        assertEquals(setOf("card"), budget.accountScope)
        assertEquals("Card + Cash", accountsText(listOf("Card", "Cash")))
        assertEquals("all accounts", accountsText(null))
    }

    @Test fun readsItsSentenceFromAPattern() {
        val parts = sentenceParts("Spend at most {amount} on {category}, every {period}.")
        assertEquals(listOf(SentencePart("Spend at most", "amount"), SentencePart("on", "category", ","), SentencePart("every", "period", ".")), parts)
        assertEquals(listOf("amount", "category", "accounts", "period", "start", "rollover"), budgetSentence(BudgetPeriod.Week, showsAccounts = true).mapNotNull { it.token })
    }
}
