package com.rafaelsoh.dime.ui.transaction

import com.rafaelsoh.dime.domain.DeleteAction
import java.time.LocalDate
import com.rafaelsoh.dime.data.db.RepeatUnit
import com.rafaelsoh.dime.data.db.Repeat
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.domain.EntryKind
import com.rafaelsoh.dime.data.db.DimeDao
import com.rafaelsoh.dime.data.db.DimeDatabase
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingsStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.math.BigDecimal
import java.time.Instant

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36])
class TransactionViewModelTest {
    private lateinit var db: DimeDatabase
    private lateinit var dao: DimeDao
    private lateinit var settings: SettingsStore

    @Before fun open() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        db = DimeDatabase.inMemory(ApplicationProvider.getApplicationContext())
        dao = db.dao()
        settings = SettingsStore(ApplicationProvider.getApplicationContext())
        // Settings outlive a test; the database doesn't.
        runBlocking { settings.set(Keys.lastUsedAccount, Account.MAIN_ID) }
    }

    @After fun close() {
        db.close()
        Dispatchers.resetMain()
    }

    private suspend fun TransactionViewModel.loaded() = state.filterNotNull().first()
    private suspend fun TransactionViewModel.closed() = state.filterNotNull().first { it.done }

    @Test fun savesANewTransactionInTheMainCurrencyToMain() = runTest {
        settings.set(Keys.currency, "SGD")
        val viewModel = TransactionViewModel(dao, settings, editingId = null)
        viewModel.loaded()

        viewModel.edit { it.copy(entry = it.entry.type(4).type(2)).withNote("Lunch") }
        assertTrue(viewModel.save())
        viewModel.closed()

        val saved = dao.transactions().first().single()
        assertEquals(BigDecimal("42"), saved.amount)
        assertEquals("SGD", saved.currency)
        assertEquals(Account.MAIN_ID, saved.accountId)
        assertEquals("Lunch", saved.note)
    }

    @Test fun refusesToSaveWithoutAnAmount() = runTest {
        val viewModel = TransactionViewModel(dao, settings, editingId = null)
        viewModel.loaded()

        assertFalse(viewModel.save())
        viewModel.state.filterNotNull().first { it.refusedSaves == 1 }
        assertTrue(dao.transactions().first().isEmpty())
    }

    private val date = Instant.parse("2025-02-11T13:13:00Z")
    private val savings = Account(id = "SAV", name = "Savings")
    private val expenseLeg = Transaction(id = "OUT", amount = BigDecimal("50"), currency = "SGD", income = false, date = date, transferId = "TR")
    private val incomeLeg = expenseLeg.copy(id = "IN", income = true, accountId = savings.id)

    @Test fun savingAnExpenseUsesTheSelectedAccountAndCloses() = runTest {
        dao.save(savings)
        val viewModel = TransactionViewModel(dao, settings, editingId = null)
        viewModel.loaded()

        viewModel.edit { it.copy(entry = it.entry.type(5), accountId = savings.id) }
        assertTrue(viewModel.save())
        viewModel.closed()

        assertEquals(savings.id, dao.transactions().first().single().accountId)
    }

    @Test fun aNewTransferSavesBothLegsAndNeedsTwoAccounts() = runTest {
        dao.save(savings)
        val viewModel = TransactionViewModel(dao, settings, editingId = null)
        // The first snapshot can arrive before Room has published the new account.
        val state = viewModel.state.filterNotNull().first { it.accounts.any { account -> account.id == savings.id } }
        assertEquals(listOf(EntryKind.Expense, EntryKind.Income, EntryKind.Transfer), state.kinds)

        viewModel.edit { it.copy(entry = it.entry.type(8)).withKind(EntryKind.Transfer, state.accountIds) }
        // Pointed at the first account that isn't where it comes from.
        val pointed = viewModel.state.filterNotNull().first { it.draft.transfer }
        assertEquals(savings.id, pointed.draft.transferTo)
        viewModel.edit { it.withTo(Account.MAIN_ID, state.accountIds) }
        // Picking where it comes from as where it goes swaps them, so it still has two accounts.
        val swapped = viewModel.state.filterNotNull().first { it.draft.accountId == savings.id && it.draft.transferTo == Account.MAIN_ID }
        assertEquals(savings.id to Account.MAIN_ID, swapped.draft.let { it.accountId to it.transferTo })

        viewModel.edit { it.copy(transferTo = it.accountId) }
        assertFalse(viewModel.save())
        assertTrue(viewModel.state.filterNotNull().first { it.refusedSaves == 1 }.refusedForAccounts)

        viewModel.edit { it.swapped().copy(transferTo = Account.MAIN_ID) }
        assertTrue(viewModel.save())
        viewModel.closed()

        val legs = dao.transactions().first()
        assertEquals(2, legs.size)
        assertEquals(1, legs.map { it.transferId }.toSet().size)
        assertEquals(savings.id, legs.single { !it.income }.accountId)
        assertEquals(Account.MAIN_ID, legs.single { it.income }.accountId)
    }

    @Test fun transferIsOfferedOnlyWithASecondAccount() = runTest {
        val viewModel = TransactionViewModel(dao, settings, editingId = null)
        assertEquals(listOf(EntryKind.Expense, EntryKind.Income), viewModel.loaded().kinds)
    }

    @Test fun aTransferMadeAnExpenseKeepsOneLeg() = runTest {
        dao.save(savings)
        dao.saveTransfer(expenseLeg, incomeLeg)
        val viewModel = TransactionViewModel(dao, settings, editingId = expenseLeg.id)
        val state = viewModel.loaded()

        viewModel.edit { it.withKind(EntryKind.Expense, state.accountIds) }
        assertTrue(viewModel.save())
        viewModel.closed()

        val kept = dao.transactions().first().single()
        assertEquals(expenseLeg.id, kept.id)
        assertEquals(null, kept.transferId)
    }

    @Test fun aNewTransactionStartsInTheLastAccountUsed() = runTest {
        dao.save(savings)
        val first = TransactionViewModel(dao, settings, editingId = null)
        first.loaded()
        first.edit { it.copy(entry = it.entry.type(5), accountId = savings.id) }
        assertTrue(first.save())
        first.closed()

        assertEquals(savings.id, TransactionViewModel(dao, settings, editingId = null).loaded().draft.accountId)
    }

    @Test fun editingATransferChangesBothLegs() = runTest {
        dao.save(savings)
        dao.saveTransfer(expenseLeg, incomeLeg)
        val viewModel = TransactionViewModel(dao, settings, editingId = incomeLeg.id)
        assertTrue(viewModel.loaded().isTransfer)

        viewModel.edit { it.copy(entry = it.entry.delete().type(5)) }
        assertTrue(viewModel.save())
        viewModel.closed()

        val legs = dao.transfer("TR").associateBy { it.id }
        assertEquals(BigDecimal("55"), legs.getValue("OUT").amount)
        assertEquals(BigDecimal("55"), legs.getValue("IN").amount)
        assertEquals(savings.id, legs.getValue("IN").accountId)
    }

    @Test fun deletingATransferDeletesBothLegs() = runTest {
        dao.save(savings)
        dao.saveTransfer(expenseLeg, incomeLeg)
        val viewModel = TransactionViewModel(dao, settings, editingId = expenseLeg.id)
        viewModel.loaded()

        viewModel.delete(DeleteAction.Delete)
        viewModel.closed()

        assertTrue(dao.transactions().first().isEmpty())
    }

    private val loan = Transaction(
        id = "LOAN", amount = BigDecimal("50"), currency = "SGD", income = false, note = "Loan",
        date = Instant.now().minusSeconds(86_400), repeat = Repeat(RepeatUnit.Month, 1),
    )

    @Test fun changingAPaymentOthersFollowAsksWhichItsFor() = runTest {
        dao.save(loan)
        val viewModel = TransactionViewModel(dao, settings, editingId = loan.id)
        viewModel.loaded()
        viewModel.edit { it.withNote("Car loan") }
        viewModel.save()
        assertTrue(viewModel.state.filterNotNull().first { it.asksScope }.splits)
        assertEquals("Loan", dao.transactions().first().single().note)

        viewModel.saveFor(onlyThis = true)
        viewModel.closed()
        val (last, next) = dao.transactions().first().sortedBy { it.date }
        assertEquals("Car loan" to null, last.note to last.repeat)
        assertEquals("Loan" to RepeatUnit.Month, next.note to next.repeat?.unit)
    }

    @Test fun endingARepeatDoesntAsk() = runTest {
        dao.save(loan)
        val viewModel = TransactionViewModel(dao, settings, editingId = loan.id)
        viewModel.loaded()
        val end = LocalDate.now().plusYears(1)
        viewModel.edit { it.copy(repeat = it.repeat?.copy(until = end)) }
        viewModel.save()
        viewModel.closed()
        assertEquals(end, dao.transactions().first().single().repeat?.until)
    }

    @Test fun editingTheNextPaymentLeavesTheLoggedOne() = runTest {
        dao.save(loan)
        val viewModel = TransactionViewModel(dao, settings, editingId = loan.id, start = TransactionStart(nextPayment = true))
        assertTrue(viewModel.loaded().editsNextPayment)
        viewModel.edit { it.withNote("Car loan") }
        viewModel.save()
        viewModel.saveFor(onlyThis = false)
        viewModel.closed()
        assertEquals("Loan", dao.transaction(loan.id)!!.note)
        assertEquals(listOf("Car loan"), dao.transactions().first().filter { it.repeat != null }.map { it.note })
    }
}
