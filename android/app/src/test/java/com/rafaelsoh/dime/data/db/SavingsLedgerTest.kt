package com.rafaelsoh.dime.data.db

import android.app.Application
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.rafaelsoh.dime.data.backup.BackupJson
import com.rafaelsoh.dime.data.backup.backupOf
import com.rafaelsoh.dime.data.backup.restoreRows
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.ledgerBalance
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.io.File
import java.math.BigDecimal
import java.time.Instant
import java.time.ZoneOffset

@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], application = Application::class)
class SavingsLedgerTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val converter = CurrencyConverter("USD", null)
    private val date = Instant.parse("2026-12-01T00:00:00Z")

    @Test fun interestFollowsPaymentAndDeletingDebtPreservesOtherCharges() = runTest {
        val db = DimeDatabase.inMemory(context)
        try {
            val dao = db.dao()
            val debt = Account(name = "Card", kind = AccountKind.Debt, targetAmount = BigDecimal(1000),
                startingBalance = BigDecimal(-1000), interestRate = BigDecimal(12))
            dao.save(debt)
            val id = newId()
            val payment = Transaction(amount = BigDecimal(200), currency = "USD", income = true, date = date,
                accountId = debt.id, transferId = id)
            val outgoing = payment.copy(id = newId(), income = false, accountId = Account.MAIN_ID)
            assertTrue(dao.saveTransfer(outgoing, payment, converter))
            assertTrue(dao.saveTransfer(outgoing, payment, converter))
            val rows = dao.transactions().first()
            assertEquals(BigDecimal(10), rows.single { it.splitId == id }.amount)
            assertEquals(BigDecimal(-810), debt.ledgerBalance(rows, converter, date).value)
            assertFalse(dao.saveTransfer(outgoing.copy(currency = "EUR"), payment.copy(currency = "EUR"), converter))
            assertEquals(rows.toSet(), dao.transactions().first().toSet())

            val backup = BackupJson.decode(BackupJson.encode(backupOf(dao.snapshot(), "USD", date, ZoneOffset.UTC)))
            val restored = restoreRows(backup, Snapshot(accounts = listOf(DimeDatabase.mainAccount())), "USD")
            assertEquals(debt.interestRate, restored.accounts.single().interestRate)
            assertEquals(debt.kind, restored.accounts.single().kind)
            assertEquals(BigDecimal(-810), restored.accounts.single().ledgerBalance(restored.transactions, converter, date).value)
            assertEquals(BigDecimal(10), restored.transactions.single { it.splitId == id }.amount)

            dao.delete(outgoing)
            assertTrue(dao.transactions().first().isEmpty())
            assertTrue(dao.saveTransfer(outgoing, payment, converter))
            val charge = Transaction(amount = BigDecimal(12), currency = "USD", income = false, date = date, accountId = debt.id)
            dao.save(charge)
            dao.deleteSavings(debt)
            assertEquals(charge.copy(accountId = Account.MAIN_ID), dao.transactions().first().single())
        } finally {
            db.close()
        }
    }

    @Test fun changingADebtsCurrencyConvertsOrKeepsItsAmounts() = runTest {
        val db = DimeDatabase.inMemory(context)
        try {
            val dao = db.dao()
            val rates = CurrencyConverter("USD") { currency, _ -> mapOf("USD" to 1.0, "EUR" to 0.5)[currency] }
            val debt = Account(name = "Card", kind = AccountKind.Debt, targetAmount = BigDecimal(1000), startingBalance = BigDecimal(-1000))
            dao.save(debt)
            dao.save(Transaction(amount = BigDecimal(100), currency = "USD", income = false, date = date, accountId = debt.id))
            suspend fun owed() = dao.account(debt.id)!!.let { it.ledgerBalance(dao.transactions().first(), rates.converting(it.currencyCode ?: "USD"), date).value.negate() }

            assertTrue(dao.saveSavings(debt.copy(currencyCode = "EUR"), debt.id, null, rates, date, convertsAmounts = true))
            assertEquals(0, BigDecimal(550).compareTo(owed()))
            assertEquals(0, BigDecimal(500).compareTo(dao.account(debt.id)!!.targetAmount))

            // Kept as typed: it owes 550 in the new currency too.
            assertTrue(dao.saveSavings(dao.account(debt.id)!!.copy(currencyCode = null), debt.id, BigDecimal(550), rates, date))
            assertEquals(0, BigDecimal(550).compareTo(owed()))

            // Without a rate nothing is saved.
            val before = dao.account(debt.id)
            assertFalse(dao.saveSavings(debt.copy(currencyCode = "JPY"), debt.id, null, rates, date, convertsAmounts = true))
            assertEquals(before, dao.account(debt.id))
        } finally {
            db.close()
        }
    }

    @Test fun interestIsChargedOnceAMonthInTheDebtsCurrency() = runTest {
        val db = DimeDatabase.inMemory(context)
        try {
            val dao = db.dao()
            val rates = CurrencyConverter("USD") { currency, _ -> mapOf("USD" to 1.0, "EUR" to 0.5)[currency] }
            val debt = Account(name = "Card", kind = AccountKind.Debt, targetAmount = BigDecimal(1000), startingBalance = BigDecimal(-1000),
                interestRate = BigDecimal(12), currencyCode = "EUR")
            dao.save(debt)
            suspend fun pay(on: String): String {
                val id = newId()
                val payment = Transaction(amount = BigDecimal(200), currency = "USD", income = true, date = Instant.parse(on), accountId = debt.id, transferId = id)
                assertTrue(dao.saveTransfer(payment.copy(id = newId(), income = false, accountId = Account.MAIN_ID), payment, rates, zone = ZoneOffset.UTC))
                return id
            }
            val first = pay("2026-12-01T00:00:00Z")
            pay("2026-12-20T00:00:00Z")
            val january = pay("2027-01-02T00:00:00Z")
            val interest = dao.transactions().first().filter { it.splitId != null }.associateBy { it.splitId }
            assertEquals(setOf(first, january), interest.keys)
            assertEquals("EUR", interest.getValue(first).currency)
            assertEquals(0, BigDecimal(10).compareTo(interest.getValue(first).amount))
        } finally {
            db.close()
        }
    }

    @Test fun repeatingDebtPaymentsUseTheBalanceFromEachOccurrence() = runTest {
        val db = DimeDatabase.inMemory(context)
        try {
            val dao = db.dao()
            val debt = Account(name = "Loan", kind = AccountKind.Debt, startingBalance = BigDecimal(-1000),
                interestRate = BigDecimal(12))
            dao.save(debt)
            val payment = Transaction(amount = BigDecimal(200), currency = "USD", income = true, date = date,
                accountId = debt.id, transferId = newId(), repeat = Repeat(RepeatUnit.Month, 1))
            val outgoing = payment.copy(id = newId(), income = false, accountId = Account.MAIN_ID)
            assertTrue(dao.saveTransfer(outgoing, payment, converter))
            val through = java.time.LocalDate.of(2027, 2, 1)
            assertEquals(4, dao.logDueRepeats(through, ZoneOffset.UTC, converter))
            assertEquals(0, dao.logDueRepeats(through, ZoneOffset.UTC, converter))
            val rows = dao.transactions().first()
            val interest = rows.filter { it.splitId != null }.sortedBy { it.date }.map { it.amount }
            assertEquals(listOf(BigDecimal(10), BigDecimal("8.1"), BigDecimal("6.18")), interest)
            assertEquals(2, rows.count { it.repeat != null })
        } finally {
            db.close()
        }
    }

    @Test fun upgradeKeepsVersionOneAccountsAndTransactions() = runTest {
        val fileName = "dime.db"
        context.deleteDatabase(fileName)
        try {
            val schema = File("schemas/com.rafaelsoh.dime.data.db.DimeDatabase/1.json").readText()
            val database = Json.parseToJsonElement(schema).jsonObject.getValue("database").jsonObject
            context.openOrCreateDatabase(fileName, Context.MODE_PRIVATE, null).use { db ->
                database.getValue("entities").jsonArray.forEach { item ->
                    val entity = item.jsonObject
                    val name = entity.getValue("tableName").jsonPrimitive.content
                    db.execSQL(entity.getValue("createSql").jsonPrimitive.content.replace("\${TABLE_NAME}", name))
                    entity["indices"]?.jsonArray.orEmpty().forEach {
                        db.execSQL(it.jsonObject.getValue("createSql").jsonPrimitive.content.replace("\${TABLE_NAME}", name))
                    }
                }
                db.execSQL("INSERT INTO accounts (id, name, symbol, sortOrder, createdAt) VALUES ('main', 'Cash', '', 0, 0)")
                db.execSQL("INSERT INTO transactions (id, amount, currency, income, date, note, accountId, fromRepeat) VALUES ('old', '12.34', 'USD', 0, 0, 'Lunch', 'main', 0)")
                db.version = 1
            }
            val upgraded = DimeDatabase.build(context)
            try {
                val dao = upgraded.dao()
                val account = requireNotNull(dao.account(Account.MAIN_ID))
                assertEquals("Cash", account.name)
                assertEquals(AccountKind.Everyday, account.kind)
                assertEquals(BigDecimal.ZERO, account.startingBalance)
                assertEquals(BigDecimal("12.34"), dao.transaction("old")?.amount)
            } finally {
                upgraded.close()
            }
        } finally {
            context.deleteDatabase(fileName)
        }
    }
}
