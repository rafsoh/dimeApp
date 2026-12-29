package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Budget
import com.rafaelsoh.dime.data.db.BudgetPeriod
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale

class BudgetsTest {
    private val zone = ZoneId.of("Asia/Singapore")
    private val locale = Locale.UK
    private val converter = CurrencyConverter("USD", null)
    private val money = BudgetMoney("USD", showCents = true, locale = Locale.US)

    private fun day(text: String) = LocalDate.parse(text)
    private fun at(text: String, hour: Int = 12) = day(text).atTime(hour, 0).atZone(zone).toInstant()
    private fun dec(text: String) = BigDecimal(text)
    private fun span(frame: BudgetPeriod, start: String, now: Instant) = BudgetSpan(frame, day(start), now, zone)

    private val food = Category(id = "FOOD", name = "Food", emoji = "🍜", colour = "#FE724E", income = false)
    private val rent = Category(id = "RENT", name = "Rent", emoji = "🏠", colour = "#B1638B", income = false)

    private fun spend(amount: String, date: Instant, category: Category? = food, income: Boolean = false, account: String = Account.MAIN_ID, transferId: String? = null) =
        Transaction(amount = dec(amount), currency = "USD", income = income, date = date, categoryId = category?.id, accountId = account, transferId = transferId)

    // Periods

    @Test fun periodsCountWholePeriodsFromTheirStart() {
        val month = BudgetPeriod.Month
        assertEquals(0L, month.periodsBetween(day("2026-01-15"), day("2026-01-15")))
        assertEquals(1L, month.periodsBetween(day("2026-01-15"), day("2026-02-15")))
        assertEquals(12L, month.periodsBetween(day("2026-01-15"), day("2027-01-15")))
        // A day between period starts counts only finished periods.
        assertEquals(1L, month.periodsBetween(day("2026-01-15"), day("2026-03-01")))
        assertNull(month.periodsBetween(day("2026-01-15"), day("2026-01-14")))
        assertEquals(5L, BudgetPeriod.Day.periodsBetween(day("2026-02-26"), day("2026-03-03")))
        assertEquals(4L, BudgetPeriod.Week.periodsBetween(day("2026-01-04"), day("2026-02-01")))
        assertEquals(2L, BudgetPeriod.Year.periodsBetween(day("2024-06-01"), day("2026-06-01")))
    }

    @Test fun theCurrentPeriodFollowsOnFromTheFirst() {
        val weekly = Budget(amount = dec("70"), period = BudgetPeriod.Week, start = at("2025-01-05", 0))
        val now = at("2025-02-11", 22)
        assertEquals(day("2025-02-09"), weekly.span(now, zone).start)
        assertEquals(day("2025-02-16"), weekly.span(now, zone).end)
        assertEquals(day("2025-02-02"), weekly.span(now, zone, offset = 1).start)
        // Before its first period, a budget shows that one.
        assertEquals(day("2025-01-05"), weekly.span(at("2025-01-01"), zone).start)
    }

    @Test fun pastPeriodsAreReachableBackToTheFirstTransaction() {
        val monthly = Budget(amount = dec("100"), period = BudgetPeriod.Month, start = at("2024-01-01", 0))
        val now = at("2025-02-11")
        assertTrue(monthly.reaches(0, null, now, zone))
        assertFalse(monthly.reaches(-1, null, now, zone))
        assertFalse(monthly.reaches(1, null, now, zone))
        assertTrue(monthly.reaches(1, day("2025-01-20"), now, zone))
        assertFalse(monthly.reaches(2, day("2025-01-20"), now, zone))
    }

    @Test fun timeLeft() {
        val now = at("2025-02-11", 22)
        val week = span(BudgetPeriod.Week, "2025-02-09", now)
        assertTrue(week.isCurrent)
        assertEquals(5, week.daysLeft)
        assertEquals("5 days to go", week.toGo)
        assertEquals((2 * 24 + 22) / (7 * 24.0), week.elapsed, 1e-9)
        assertEquals("2 hours to go", span(BudgetPeriod.Day, "2025-02-11", now).toGo)
        assertEquals("1 day to go", span(BudgetPeriod.Week, "2025-02-05", now).toGo)

        val past = span(BudgetPeriod.Week, "2025-02-02", now)
        assertFalse(past.isCurrent)
        assertEquals(1.0, past.elapsed, 0.0)
    }

    @Test fun periodsReadAsOnIos() {
        val now = at("2025-02-11")
        assertEquals("tomorrow", span(BudgetPeriod.Day, "2025-02-11", now).resetText(locale))
        assertEquals("Sunday", span(BudgetPeriod.Week, "2025-02-09", now).resetText(locale))
        assertEquals("1 Mar", span(BudgetPeriod.Month, "2025-02-01", now).resetText(locale))
        assertEquals("1 Feb – 28 Feb", span(BudgetPeriod.Month, "2025-02-01", now).rangeTitle(locale))
        assertEquals("January", span(BudgetPeriod.Month, "2025-01-01", now).name(locale))
        assertEquals("December 2024", span(BudgetPeriod.Month, "2024-12-01", now).name(locale))
        assertEquals("15 Dec – 14 Jan", span(BudgetPeriod.Month, "2024-12-15", now).name(locale))
        assertEquals("2024", span(BudgetPeriod.Year, "2024-01-01", now).name(locale))
        assertEquals("1 Jun 24 – 31 May 25", span(BudgetPeriod.Year, "2024-06-01", now).rangeTitle(locale))
        assertEquals("10 Feb", span(BudgetPeriod.Day, "2025-02-10", now).name(locale))
    }

    // What's left

    @Test fun snapshotsSpendTheBudgetAndWhatRolledIn() {
        val march = span(BudgetPeriod.Month, "2026-03-01", at("2026-03-10"))
        val surplus = BudgetSnapshot(dec("200"), dec("220"), march, dec("50"))
        assertEquals(0, dec("250").compareTo(surplus.amount))
        assertFalse(surplus.isOver)
        assertEquals(0, dec("30").compareTo(surplus.difference))

        // An overspend larger than the budget leaves less than nothing, which is already over.
        val deficit = BudgetSnapshot(dec("200"), BigDecimal.ZERO, march, dec("-260"))
        assertEquals(0, dec("-60").compareTo(deficit.amount))
        assertTrue(deficit.isOver)
        assertEquals(1.0, deficit.share, 0.0)
        assertEquals(0, dec("60").compareTo(deficit.difference))

        val plain = BudgetSnapshot(dec("200"), dec("50"), march)
        assertNull(plain.carryIn)
        assertEquals(0.25, plain.share, 1e-9)
    }

    @Test fun statusFollowsThePace() {
        // Halfway through a 10-day-like stretch: 2025-02-01 to 03-01, at noon on the 15th.
        val mid = span(BudgetPeriod.Month, "2025-02-01", at("2025-02-15"))
        fun status(spent: String) = BudgetSnapshot(dec("100"), dec(spent), mid).status
        assertEquals(BudgetStatus.Fresh, status("0"))
        assertEquals(BudgetStatus.OnTrack, status("30"))
        assertEquals(BudgetStatus.AbovePace, status("70"))
        assertEquals(BudgetStatus.NearLimit, status("85"))
        assertEquals(BudgetStatus.Over, status("101"))
        assertEquals(BudgetStatus.Ended, BudgetSnapshot(dec("100"), dec("10"), span(BudgetPeriod.Month, "2025-01-01", at("2025-02-15"))).status)
        assertFalse(BudgetSnapshot(dec("100"), dec("101"), mid).showsTick)
        assertTrue(BudgetSnapshot(dec("100"), dec("30"), mid).showsTick)
        assertFalse(BudgetSnapshot(dec("100"), dec("30"), span(BudgetPeriod.Day, "2025-02-15", at("2025-02-15"))).showsTick)
    }

    @Test fun perDaySharesWhatsLeftOverTheDaysToGo() {
        val week = span(BudgetPeriod.Week, "2025-02-09", at("2025-02-11", 22))
        val snapshot = BudgetSnapshot(dec("300"), dec("60"), week)
        assertEquals(0, dec("48").compareTo(snapshot.perDay))
        assertEquals("$48 a day for 5 days", snapshot.overallLine(money).text)
        assertEquals("left of $300", snapshot.overallAmountWord(money))
        assertEquals("left for 5 days", snapshot.tileSubtitle.text)
        assertEquals(0, BigDecimal.ZERO.compareTo(BudgetSnapshot(dec("300"), dec("400"), week).perDay))
    }

    @Test fun budgetLinesReadAsOnIos() {
        val week = span(BudgetPeriod.Week, "2025-02-09", at("2025-02-11", 22))
        val over = BudgetSnapshot(dec("80"), dec("87.8"), week)
        assertEquals("over", over.resultWord)
        assertEquals("over · resets ${week.resetText()}", over.tileSubtitle.text)
        assertEquals("Spent $87.80 of $80 · resets ${week.resetText()}", over.overallLine(money).text)
        assertEquals(BudgetLine("left for 5 days"), BudgetSnapshot(dec("100"), dec("90"), week).tileSubtitle)
        assertEquals(BudgetLine(text = "left for 5 days"), BudgetSnapshot(dec("100"), dec("0"), week).tileSubtitle)
        val ended = BudgetSnapshot(dec("100"), dec("40"), span(BudgetPeriod.Month, "2025-01-01", at("2025-02-11")))
        assertEquals("under", ended.resultWord)
        assertEquals("under", ended.overallAmountWord(money))
    }

    @Test fun moneyKeepsCentsUnderAHundred() {
        assertEquals("$50.95", money.money(dec("50.95")))
        assertEquals("$1,146", money.money(dec("1146.4")))
        assertEquals("$7.80", money.money(dec("-7.8")))
        assertEquals("$300", money.whole(dec("300")))
        assertEquals("$12", money.whole(dec("12")))
        assertEquals("$12.50", money.whole(dec("12.5")))
        assertEquals("$12", BudgetMoney("USD", showCents = false, locale = Locale.US).money(dec("12.4")))
    }

    // Rollover

    @Test fun carryAddsEachPeriodsAmountLessSpending() {
        val rollover = BudgetRollover(BudgetPeriod.Month, dec("200"), day("2026-01-01"), dec("25"))
        assertEquals(dec("25"), rollover.carryIn(day("2026-01-01"), BigDecimal.ZERO))
        assertEquals(0, dec("75").compareTo(rollover.carryIn(day("2026-03-01"), dec("350"))))
        // Overspending carries forward as a negative amount.
        assertEquals(0, dec("-175").compareTo(rollover.carryIn(day("2026-03-01"), dec("600"))))
        assertNull(rollover.carryIn(day("2025-12-01"), BigDecimal.ZERO))
    }

    @Test fun rolloverReadsAsOnIos() {
        val week = span(BudgetPeriod.Week, "2025-02-09", at("2025-02-11", 22))
        assertEquals("+$42.00 rolled over", BudgetSnapshot(dec("100"), dec("0"), week, dec("42")).rolloverText(money))
        assertEquals("−$18.00 rolled over", BudgetSnapshot(dec("100"), dec("0"), week, dec("-18")).rolloverText(money))
        assertEquals("Leftover rolls over ${week.resetText()}", BudgetSnapshot(dec("100"), dec("0"), week, BigDecimal.ZERO).rolloverText(money))
        assertNull(BudgetSnapshot(dec("100"), dec("0"), week).rolloverText(money))
        assertEquals("$460 budget + $293 = $753", BudgetSnapshot(dec("460"), dec("0"), week, dec("293")).rolloverSummary(money))
        assertEquals("$200 budget − $260 = −$60.00", BudgetSnapshot(dec("200"), dec("0"), week, dec("-260")).rolloverSummary(money))
        assertNull(BudgetSnapshot(dec("200"), dec("0"), week, BigDecimal.ZERO).rolloverSummary(money))
    }

    @Test fun editsChangeRolloverAsOnIos() {
        fun of(was: Boolean, now: Boolean, type: Boolean = false, category: Boolean = false, amount: Boolean = false, start: Boolean = false) =
            RolloverChange.of(was, now, isNew = false, typeChanged = type, categoryChanged = category, amountChanged = amount, startChanged = start)
        assertEquals(RolloverChange.Unchanged, of(was = false, now = false, amount = true))
        assertEquals(RolloverChange.Start, of(was = false, now = true, type = true))
        assertEquals(RolloverChange.Stop, of(was = true, now = false, amount = true))
        assertEquals(RolloverChange.Unchanged, of(was = true, now = true))
        assertEquals(RolloverChange.LockIn, of(was = true, now = true, amount = true))
        assertEquals(RolloverChange.LockIn, of(was = true, now = true, start = true))
        assertEquals(RolloverChange.Reset, of(was = true, now = true, type = true, amount = true))
        assertEquals(RolloverChange.Reset, of(was = true, now = true, category = true))
    }

    @Test fun applyingChangesMovesTheAnchorAndBalance() {
        val budget = Budget(amount = dec("100"), period = BudgetPeriod.Month, start = at("2026-01-01", 0))
        val march = at("2026-03-01", 0)
        val april = at("2026-04-01", 0)
        val started = RolloverChange.Start.applied(budget, march, dec("99"))
        assertEquals(march, started.rolloverAnchor)
        assertEquals(BigDecimal.ZERO, started.rolloverBalance)
        val locked = RolloverChange.LockIn.applied(started, april, dec("-18"))
        assertEquals(april, locked.rolloverAnchor)
        assertEquals(dec("-18"), locked.rolloverBalance)
        assertEquals(locked, RolloverChange.Unchanged.applied(locked, march, dec("1")))
        val stopped = RolloverChange.Stop.applied(locked, march, BigDecimal.ZERO)
        assertFalse(stopped.rolloverEnabled)
        assertNull(stopped.rolloverAnchor)
    }

    // Spending

    @Test fun spendingCountsTheBudgetsExpensesInItsPeriod() {
        val now = at("2025-02-11", 22)
        val budget = Budget(categoryId = food.id, amount = dec("100"), period = BudgetPeriod.Week, start = at("2025-02-09", 0))
        val transactions = listOf(
            spend("10", at("2025-02-09", 9)),
            spend("5.5", at("2025-02-11", 20)),
            spend("7", at("2025-02-11", 23)), // later than now
            spend("20", at("2025-02-08")), // last week
            spend("30", at("2025-02-10"), category = rent),
            spend("40", at("2025-02-10"), income = true),
            spend("50", at("2025-02-10"), transferId = "T"),
            spend("60", at("2025-02-10"), account = "CARD"),
        )
        val figures = budgetFigures(budget, transactions, budget.span(now, zone), setOf("CARD"), converter)
        assertEquals(0, dec("75.5").compareTo(figures.snapshot.spent))
        assertEquals(3, figures.transactions.size)
        assertNull(figures.snapshot.carryIn)

        val overall = Budget(amount = dec("300"), period = BudgetPeriod.Week, start = at("2025-02-09", 0))
        assertEquals(0, dec("105.5").compareTo(budgetFigures(overall, transactions, overall.span(now, zone), setOf("CARD"), converter).snapshot.spent))
        // Limited to Main, the card's spending doesn't count.
        val mainOnly = overall.copy(accountScope = setOf(Account.MAIN_ID))
        assertEquals(0, dec("45.5").compareTo(budgetFigures(mainOnly, transactions, mainOnly.span(now, zone), setOf("CARD"), converter).snapshot.spent))
    }

    @Test fun scopesForgetAccountsThatAreGone() {
        val budget = Budget(amount = dec("1"), period = BudgetPeriod.Week, start = at("2025-02-09"), accountScope = setOf("CARD", "GONE"))
        assertEquals(setOf("CARD"), budget.scope(setOf("CARD", "CASH")))
        // A scope with nothing left counts every account rather than nothing.
        assertNull(budget.scope(emptySet()))
        assertEquals(setOf(Account.MAIN_ID), budget.copy(accountScope = setOf(Account.MAIN_ID)).scope(emptySet()))
        assertNull(budget.copy(accountScope = null).scope(setOf("CARD")))
    }

    @Test fun carryComesFromSpendingSinceTheAnchor() {
        val now = at("2026-04-10")
        val budget = Budget(
            categoryId = food.id, amount = dec("200"), period = BudgetPeriod.Month, start = at("2026-04-01", 0),
            rolloverEnabled = true, rolloverAnchor = at("2026-02-01", 0),
        )
        val transactions = listOf(
            spend("100", at("2026-02-01", 1)),
            spend("250", at("2026-03-01", 1)),
            spend("999", at("2026-03-01", 2), income = true),
            spend("40", at("2026-04-01", 1)),
        )
        // Two finished months of 200, less 350 spent; the income doesn't count.
        val figures = budgetFigures(budget, transactions, budget.span(now, zone), emptySet(), converter)
        assertEquals(0, dec("50").compareTo(figures.snapshot.carryIn))
        assertEquals(0, dec("210").compareTo(figures.snapshot.amount - figures.snapshot.spent))
        // Looking back at March, only February had finished.
        assertEquals(0, dec("100").compareTo(budgetFigures(budget, transactions, budget.span(now, zone, 1), emptySet(), converter).snapshot.carryIn))
        assertNull(budgetFigures(budget, transactions, budget.span(now, zone, 3), emptySet(), converter).snapshot.carryIn)
    }

    @Test fun overallBarsShowBudgetedCategoriesThenTheRest() {
        val date = at("2025-02-10")
        val transactions = listOf(spend("10", date), spend("30", date, category = rent), spend("20", date), spend("15", date, category = null))
        val segments = budgetSegments(transactions, mapOf(food.id to food), dec("100"), converter)
        assertEquals(listOf(BudgetSegment("FOOD", 0.3, "#FE724E"), BudgetSegment("rest", 0.45, null)), segments)
        assertEquals(emptyList<BudgetSegment>(), budgetSegments(transactions, emptyMap(), BigDecimal.ZERO, converter))
    }

    @Test fun yearlyBudgetsChartTheirMonthsFromTheirStart() {
        val span = BudgetSpan(BudgetPeriod.Year, LocalDate.of(2024, 12, 31), at("2025-02-11"), zone)
        val spent = Transaction(amount = dec("30"), currency = "USD", income = false, date = at("2025-01-31"))
        val figures = BudgetFigures(BudgetSnapshot(dec("100"), dec("30"), span), CurrencyConverter("USD", null).total(listOf(spent.money)), listOf(spent))
        val chart = figures.chart(CurrencyConverter("USD", null), Locale.US)!!
        assertEquals(12, chart.bars.size)
        assertEquals(LocalDate.of(2025, 3, 31), chart.bars[3].start)
        assertEquals(1, chart.bars.indexOfFirst { it.value.signum() > 0 })
        assertEquals(1, chart.bars.indexOfFirst { it.isCurrent })
        assertEquals(0, dec("15").compareTo(chart.average))
        assertEquals(1.0, figures.categoryTotals(CurrencyConverter("USD", null)).single().share, 0.0)
    }
}
