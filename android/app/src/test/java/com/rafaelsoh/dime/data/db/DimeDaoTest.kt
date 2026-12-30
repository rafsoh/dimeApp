package com.rafaelsoh.dime.data.db

import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.rafaelsoh.dime.domain.DeleteAction
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

@RunWith(AndroidJUnit4::class)
@Config(sdk = [36])
class DimeDaoTest {
    private lateinit var db: DimeDatabase
    private lateinit var dao: DimeDao
    private val zone = ZoneId.of("Asia/Singapore")

    @Before fun open() {
        db = DimeDatabase.inMemory(ApplicationProvider.getApplicationContext())
        dao = db.dao()
    }

    @After fun close() = db.close()

    private fun expense(amount: String, category: Category? = null, account: String = Account.MAIN_ID, date: Instant = Instant.parse("2025-01-10T04:00:00Z")) =
        Transaction(amount = BigDecimal(amount), currency = "SGD", income = false, date = date, categoryId = category?.id, accountId = account)

    private val food = Category(name = "Food", emoji = "🍔", colour = "#279AF4", income = false)
    private val travel = Category(name = "Travel", emoji = "✈️", colour = "#FE724E", income = false)

    @Test fun countsEachCategorysTransactions() = runTest {
        dao.save(food)
        dao.save(travel)
        dao.save(expense("1", food))
        dao.save(expense("2", food))
        dao.save(expense("3"))
        assertEquals(mapOf(food.id to 2), dao.categoryTransactionCounts().first())
    }

    @Test fun reorderingSavesTheOrderGiven() = runTest {
        dao.save(food)
        dao.save(travel.copy(sortOrder = 1))
        dao.reorderCategories(listOf(travel, food))
        assertEquals(listOf(travel.id, food.id), dao.categories().first().map { it.id })
    }

    @Test fun mainAlwaysExists() = runTest {
        assertEquals(listOf(Account.MAIN_ID), dao.accounts().first().map { it.id })
    }

    @Test fun convertingTheMainCurrencyKeepsWhatAccountsAreWorth() = runTest {
        val trip = Account(name = "Trip", sortOrder = 1)
        dao.save(trip)
        dao.save(expense("5", account = trip.id))
        dao.changeMainCurrency("SGD", "USD", relabel = false)
        assertEquals("SGD", dao.transactions().first().single().currency)
        assertEquals("SGD", dao.accounts().first().single { it.id == trip.id }.currencyCode)
        assertNull(dao.accounts().first().single { it.isMain }.currencyCode)
    }

    @Test fun relabellingTheMainCurrencyKeepsAmounts() = runTest {
        val trip = Account(name = "Trip", sortOrder = 1)
        val yen = Account(name = "Yen", sortOrder = 2, currencyCode = "JPY")
        dao.save(trip)
        dao.save(yen)
        dao.save(expense("5"))
        dao.save(expense("900", account = yen.id).copy(currency = "JPY"))
        assertEquals(2, dao.countInMainCurrency("SGD"))
        dao.changeMainCurrency("SGD", "USD", relabel = true)
        assertEquals(setOf("USD", "JPY"), dao.transactions().first().map { it.currency }.toSet())
        assertEquals(listOf(null, "JPY"), dao.accounts().first().filterNot { it.isMain }.map { it.currencyCode })
    }

    @Test fun entriesInAnAccountsOwnCurrencyNeedRates() = runTest {
        val yen = Account(name = "Yen", sortOrder = 1, currencyCode = "JPY")
        dao.save(yen)
        dao.save(expense("5"))
        assertTrue(dao.foreignCurrencyDates("SGD").isEmpty())
        dao.save(expense("6", account = yen.id))
        assertEquals(1, dao.foreignCurrencyDates("SGD").size)
    }

    @Test fun amountsAreExact() = runTest {
        // 0.1 + 0.2 is 0.30000000000000004 in Double; the store keeps decimals as they were entered.
        dao.save(expense("0.1"))
        dao.save(expense("0.2"))
        val total = dao.transactions().first().sumOf { it.amount }
        assertEquals(BigDecimal("0.3"), total)
    }

    @Test fun deletingAnAccountMovesItsTransactionsToMain() = runTest {
        val cash = Account(name = "Cash")
        dao.save(cash)
        dao.save(expense("4.50", account = cash.id))

        dao.delete(cash)

        assertEquals(Account.MAIN_ID, dao.transactions().first().single().accountId)
    }

    @Test fun deletingAnAccountRemovesTransfersThatWouldBecomeSelfTransfers() = runTest {
        val (out, into) = transfer()
        val savings = dao.accounts().first().single { it.id == into.accountId }
        dao.saveTransfer(out, into)
        dao.save(expense("4.50", account = savings.id))

        dao.delete(savings)

        val remaining = dao.transactions().first().single()
        assertEquals(Account.MAIN_ID, remaining.accountId)
        assertNull(remaining.transferId)
    }

    @Test(expected = IllegalArgumentException::class)
    fun mainCantBeDeleted() = runTest {
        dao.delete(DimeDatabase.mainAccount())
    }

    @Test fun deletingACategoryCanMoveItsTransactions() = runTest {
        dao.save(food); dao.save(travel)
        dao.save(expense("12", food))
        dao.save(Budget(categoryId = food.id, amount = BigDecimal("100"), period = BudgetPeriod.Month, start = Instant.EPOCH))

        dao.delete(food, CategoryFate.Move(travel.id))

        assertEquals(travel.id, dao.transactions().first().single().categoryId)
        // A category's budget always goes with it.
        assertTrue(dao.budgets().first().isEmpty())
    }

    @Test fun deletingACategoryNeverSilentlyDeletesTransactions() = runTest {
        dao.save(food)
        dao.save(expense("12", food))

        dao.delete(food, CategoryFate.Move(null))

        assertNull(dao.transactions().first().single().categoryId)
    }

    @Test fun deletingACategoryAndItsTransactionsTakesWholeTransfers() = runTest {
        dao.save(food)
        dao.save(expense("12", food))
        val (out, into) = transfer()
        dao.saveTransfer(out.copy(categoryId = food.id), into)

        dao.delete(food, CategoryFate.Delete)

        assertTrue(dao.transactions().first().isEmpty())
    }

    @Test fun deletingOneLegDeletesTheTransfer() = runTest {
        val (out, into) = transfer()
        dao.saveTransfer(out, into)
        dao.save(expense("1"))

        dao.delete(into)

        assertEquals(listOf(BigDecimal("1")), dao.transactions().first().map { it.amount })
    }

    @Test fun logsDueRepeatsAndCarriesTheRepeatForward() = runTest {
        val rent = expense("1000", date = Instant.parse("2025-01-01T02:00:00Z")).copy(repeat = Repeat(RepeatUnit.Month, 1))
        dao.save(rent)

        val logged = dao.logDueRepeats(today = LocalDate.parse("2025-03-15"), zone = zone)

        assertEquals(2, logged)
        val all = dao.transactions().first()
        assertEquals(3, all.size)
        // Only the newest occurrence carries the repeat, so each month is logged once.
        val carrying = all.single { it.repeat != null }
        assertEquals(LocalDate.parse("2025-03-01").atStartOfDay(zone).toInstant(), carrying.date)
        assertTrue(carrying.fromRepeat)
        assertEquals(0, dao.logDueRepeats(today = LocalDate.parse("2025-03-31"), zone = zone))
    }

    private fun loan(until: String? = null, date: String = "2025-01-05T02:00:00Z") = expense("100", date = Instant.parse(date))
        .copy(note = "Loan", repeat = Repeat(RepeatUnit.Month, 1, until?.let(LocalDate::parse)))

    private suspend fun days() = dao.transactions().first().map { it.date.atZone(zone).toLocalDate().toString() to it.repeat?.unit }.sortedBy { it.first }

    @Test fun nothingIsLoggedPastTheEndDate() = runTest {
        dao.save(loan(until = "2025-03-05"))
        dao.logDueRepeats(today = LocalDate.parse("2025-08-01"), zone = zone)
        // The last one doesn't repeat, so it never comes up again.
        assertEquals(listOf("2025-01-05" to null, "2025-02-05" to null, "2025-03-05" to null), days())
    }

    @Test fun aRepeatWhoseEndHasPassedStops() = runTest {
        dao.save(loan(until = "2025-01-20"))
        dao.logDueRepeats(today = LocalDate.parse("2025-01-10"), zone = zone)
        assertEquals(listOf("2025-01-05" to null), days())
    }

    @Test fun changingOnlyOnePaymentLeavesTheLaterOnesAsTheyWere() = runTest {
        val loan = loan().also { dao.save(it) }
        dao.saveToRepeat(loan, upcoming = false, onlyThis = true, zone) { it.copy(amount = BigDecimal("150")) }
        assertEquals(listOf("2025-01-05" to null, "2025-02-05" to RepeatUnit.Month), days())
        assertEquals(listOf("100", "150"), dao.transactions().first().map { it.amount.toPlainString() }.sorted())
    }

    @Test fun changingTheNextPaymentLeavesTheLoggedOne() = runTest {
        val loan = loan().also { dao.save(it) }
        val next = dao.saveToRepeat(loan, upcoming = true, onlyThis = false, zone) { it.copy(amount = BigDecimal("150")) }
        assertEquals(listOf("2025-01-05" to null, "2025-02-05" to RepeatUnit.Month), days())
        assertEquals(BigDecimal("100"), dao.transaction(loan.id)!!.amount)
        assertEquals(BigDecimal("150"), dao.transaction(next.id)!!.amount)
    }

    @Test fun changingOnlyTheNextPaymentLeavesTheRest() = runTest {
        val loan = loan().also { dao.save(it) }
        dao.saveToRepeat(loan, upcoming = true, onlyThis = true, zone) { it.copy(amount = BigDecimal("150")) }
        assertEquals(listOf("2025-01-05" to null, "2025-02-05" to null, "2025-03-05" to RepeatUnit.Month), days())
        assertEquals(listOf("100", "100", "150"), dao.transactions().first().map { it.amount.toPlainString() }.sorted())
    }

    @Test fun deletingOnePaymentKeepsOrStopsTheRepeat() = runTest {
        val loan = loan().also { dao.save(it) }
        dao.delete(loan, DeleteAction.KeepRepeat, upcoming = false, zone)
        assertEquals(listOf("2025-02-05" to RepeatUnit.Month), days())

        dao.delete(dao.transactions().first().single(), DeleteAction.Delete, upcoming = false, zone)
        assertEquals(0, dao.transactionCount())
    }

    @Test fun deletingTheNextPaymentLeavesTheLoggedOne() = runTest {
        val loan = loan().also { dao.save(it) }
        dao.delete(loan, DeleteAction.KeepRepeat, upcoming = true, zone)
        assertEquals(listOf("2025-01-05" to null, "2025-03-05" to RepeatUnit.Month), days())
    }

    @Test fun stoppingFromUpcomingDeletesNothing() = runTest {
        val loan = loan().also { dao.save(it) }
        dao.delete(loan, DeleteAction.StopRepeat, upcoming = true, zone)
        assertEquals(listOf("2025-01-05" to null), days())
    }

    @Test fun stoppingARepeatingTransferStopsBothLegs() = runTest {
        val weekly = Repeat(RepeatUnit.Week, 1)
        val (out, into) = transfer()
        dao.saveTransfer(out.copy(repeat = weekly), into.copy(repeat = weekly))
        dao.save(expense("1").copy(repeat = weekly))

        dao.stopRepeating(out)

        assertEquals(listOf(BigDecimal("1")), dao.transactions().first().filter { it.repeat != null }.map { it.amount })
    }

    @Test fun aRepeatingTransferLogsAPairPerOccurrence() = runTest {
        val (out, into) = transfer()
        val weekly = Repeat(RepeatUnit.Week, 1)
        dao.saveTransfer(out.copy(repeat = weekly), into.copy(repeat = weekly))

        dao.logDueRepeats(today = LocalDate.parse("2025-01-24"), zone = zone)

        // The original pair plus two weeks of pairs, each pair with its own transfer id.
        val byTransfer = dao.transactions().first().groupBy { it.transferId }
        assertEquals(3, byTransfer.size)
        byTransfer.values.forEach { legs -> assertEquals(setOf(false, true), legs.map { it.income }.toSet()) }

        // Deleting one occurrence deletes only its own pair.
        dao.delete(byTransfer.values.first { it.first().fromRepeat }.first())
        assertEquals(4, dao.transactionCount())
    }

    @Test fun eraseAllLeavesAFreshMain() = runTest {
        dao.save(Account(id = Account.MAIN_ID, name = "Wallet"))
        dao.save(food)
        dao.save(expense("3", food))

        dao.eraseAll()

        assertEquals(0, dao.transactionCount())
        assertEquals(listOf("Main"), dao.accounts().first().map { it.name })
    }

    @Test fun budgetScopesRoundTrip() = runTest {
        val scoped = Budget(id = Budget.OVERALL_ID, amount = BigDecimal("500"), period = BudgetPeriod.Week, start = Instant.EPOCH, accountScope = setOf("main", "B"))
        dao.save(scoped)
        assertEquals(scoped, dao.budgets().first().single())
    }

    private fun transfer(): Pair<Transaction, Transaction> {
        val savings = Account(id = "SAVINGS", name = "Savings")
        val id = newId()
        val date = Instant.parse("2025-01-10T04:00:00Z")
        val out = Transaction(amount = BigDecimal("50"), currency = "SGD", income = false, date = date, transferId = id)
        val into = out.copy(id = newId(), income = true, accountId = savings.id)
        kotlinx.coroutines.runBlocking { dao.save(savings) }
        return out to into
    }
}

class NormalizedTest {
    @Test fun equalAmountsAreEqual() {
        assertEquals(BigDecimal("50"), BigDecimal("50.00").normalized())
        assertEquals(BigDecimal("5.9"), BigDecimal("5.90").normalized())
        assertEquals(BigDecimal("0"), BigDecimal("0.000").normalized())
        assertEquals("1000", BigDecimal("1E+3").normalized().toPlainString())
    }
}
