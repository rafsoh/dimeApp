package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.DimeDatabase
import com.rafaelsoh.dime.data.db.Snapshot
import com.rafaelsoh.dime.data.db.Transaction
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant
import java.time.ZoneId

class DimeCsvTest {
    // As iOS's ExportCSV writes it, including a quoted note with a comma and a quote.
    private val export = """
        Date,Note,Amount,Category,Type,Currency,Account
        2025-02-11 21:13:00 +0800,"Fish, chips and ""mushy"" peas",5.99,Food,Expense,SGD,Main
        2025-02-10 09:00:00 +0800,Salary,3000.00,Salary,Income,SGD,Main
        2025-02-09 08:05:00 +0800,ATM,100.00,,Transfer Out,SGD,Main
        2025-02-09 08:05:00 +0800,ATM,100.00,,Transfer In,SGD,Cash
        2025-02-08 12:00:00 +0000,Ramen,1200.00,Dining,Expense,JPY,Card
    """.trimIndent()

    private val food = Category(id = "FOOD", name = "food", emoji = "🍔", colour = "#279AF4", income = false)
    private val existing = Snapshot(accounts = listOf(DimeDatabase.mainAccount()), categories = listOf(food))

    private fun rows(text: String = export, data: Snapshot = existing) = (DimeCsv.read(text, data, "SGD") as DimeCsv.Result.Rows)

    @Test fun readsAnIosExport() {
        val result = rows()
        val transactions = result.rows.transactions

        assertEquals(5, transactions.size)
        val fish = transactions.first()
        assertEquals("Fish, chips and \"mushy\" peas", fish.note)
        assertEquals(BigDecimal("5.99"), fish.amount)
        assertEquals(Instant.parse("2025-02-11T13:13:00Z"), fish.date)
        // Matched to the existing category by name, whatever its case.
        assertEquals(food.id, fish.categoryId)
        assertEquals(Account.MAIN_ID, fish.accountId)
        assertEquals("JPY", transactions.last().currency)
    }

    @Test fun makesWhatsMissing() {
        val result = rows()
        assertEquals(listOf("Salary", "Dining"), result.rows.categories.map { it.name })
        val (salary, dining) = result.rows.categories
        assertEquals("💼", salary.emoji)
        assertEquals(INCOME_CATEGORY_COLOUR, salary.colour)
        // The first colour no category has yet: Food has the first.
        assertEquals(CategoryColours[1], dining.colour)
        assertEquals(listOf("Cash", "Card"), result.rows.accounts.map { it.name })
    }

    @Test fun recreatesTransfers() {
        val legs = rows().rows.transactions.filter { it.transferId != null }
        assertEquals(2, legs.size)
        assertEquals(1, legs.map { it.transferId }.toSet().size)
        assertNull(legs.first().categoryId)
    }

    @Test fun importingTwiceAddsNothing() {
        val first = rows().rows
        val afterFirst = Snapshot(
            accounts = existing.accounts + first.accounts,
            categories = existing.categories + first.categories,
            transactions = first.transactions,
        )
        val second = rows(data = afterFirst)
        assertTrue(second.rows.isEmpty)
        assertEquals(5, second.skipped)
    }

    @Test fun equalRowsAreBothKeptAndNeverAddedAgain() {
        val fares = """
            Date,Note,Amount,Category,Type,Currency,Account
            2025-02-11 09:00:00 +0800,Bus,2.00,,Expense,SGD,Main
            2025-02-11 09:00:00 +0800,Bus,2.00,,Expense,SGD,Main
        """.trimIndent()
        val first = rows(fares).rows
        assertEquals(2, first.transactions.size)
        assertEquals(2, rows(fares, existing.copy(transactions = first.transactions)).skipped)
        // With one of them deleted, only that one comes back.
        assertEquals(1, rows(fares, existing.copy(transactions = first.transactions.take(1))).rows.transactions.size)
    }

    @Test fun readsAndWritesBalanceAdjustments() {
        val text = "Date,Note,Amount,Category,Type,Currency,Account\n2025-02-11 09:00:00 +0800,,40.00,,Adjustment Out,SGD,Main\n"
        val adjustment = rows(text).rows.transactions.single()
        assertTrue(adjustment.isBalanceAdjustment)
        assertEquals(false, adjustment.income)
        assertEquals(text, write(adjustment))
    }

    @Test fun aRenamedAccountDoesntAddEverythingAgain() {
        val first = rows().rows
        val renamed = Snapshot(
            accounts = existing.accounts + first.accounts.map { it.copy(name = it.name + " 2") },
            categories = existing.categories + first.categories,
            transactions = first.transactions,
        )
        assertTrue(rows(data = renamed).rows.isEmpty)
    }

    @Test fun olderExportsWithoutCurrencyOrAccount() {
        val old = "Date,Note,Amount,Category,Type\n2024-01-01 10:00:00 +0000,Bus,2.50,Transport,Expense\n"
        val transaction = rows(old).rows.transactions.single()
        assertEquals("SGD", transaction.currency)
        assertEquals(Account.MAIN_ID, transaction.accountId)
    }

    @Test fun refusesWhatIsntADimeExport() {
        assertEquals(DimeCsv.Result.Unreadable(1), DimeCsv.read("a,b,c\n1,2,3\n", existing, "SGD"))
        assertEquals(DimeCsv.Result.Unreadable(2), DimeCsv.read("Date,Note,Amount,Category,Type\nyesterday,x,1,,Expense\n", existing, "SGD"))
        assertEquals(DimeCsv.Result.Unreadable(null), DimeCsv.read("", existing, "SGD"))
    }

    @Test fun windowsLineEndingsAndAByteOrderMark() {
        val text = "﻿" + export.replace("\n", "\r\n")
        assertEquals(5, rows(text).rows.transactions.size)
    }

    // Writing, as iOS's ExportCSV does.

    private val singapore = ZoneId.of("Asia/Singapore")
    private val cash = Account(id = "CASH", name = "Cash", sortOrder = 1)
    private val main = DimeDatabase.mainAccount()

    private fun expense(amount: String, currency: String, note: String, at: String, categoryId: String? = null, accountId: String = main.id) =
        Transaction(amount = BigDecimal(amount), currency = currency, income = false, date = Instant.parse(at), note = note, categoryId = categoryId, accountId = accountId)

    private fun write(vararg transactions: Transaction) =
        DimeCsv.write(transactions.toList(), mapOf(food.id to food), listOf(main, cash).associateBy { it.id }, singapore)

    @Test fun writesIosColumnsNewestFirst() {
        val text = write(
            expense("12.5", "usd", "Lunch, with Sam", "2025-03-01T04:00:00Z", food.id),
            expense("1.25", "KWD", "Taxi", "2025-03-02T01:30:00Z", accountId = cash.id),
        )
        assertEquals(
            """
            Date,Note,Amount,Category,Type,Currency,Account
            2025-03-02 09:30:00 +0800,Taxi,1.250,,Expense,KWD,Cash
            2025-03-01 12:00:00 +0800,"Lunch, with Sam",12.50,food,Expense,USD,Main

            """.trimIndent(),
            text,
        )
    }

    @Test fun writesTwoDecimalsAtLeastAndQuotesWhatNeedsIt() {
        val line = write(expense("1200", "JPY", "Say \"hi\"\nthen go", "2025-03-01T04:00:00Z")).lines()[1]
        assertTrue(line, line.startsWith("2025-03-01 12:00:00 +0800,\"Say \"\"hi\"\""))
        assertTrue(write(expense("1200", "JPY", "Ramen", "2025-03-01T04:00:00Z")).contains(",Ramen,1200.00,,Expense,JPY,Main"))
    }

    @Test fun whatIsWrittenReadsBackTheSame() {
        val out = expense("100", "SGD", "ATM", "2025-02-09T00:05:00Z").copy(transferId = "T")
        val into = out.copy(id = "IN", income = true, accountId = cash.id)
        val salary = Transaction(amount = BigDecimal("3000"), currency = "SGD", income = true, date = Instant.parse("2025-02-10T01:00:00Z"), note = "Pay, finally")
        val written = listOf(out, into, salary, expense("5.99", "SGD", "Fish \"and\" chips", "2025-02-11T13:13:00Z", food.id))

        val read = rows(write(*written.toTypedArray()), Snapshot(accounts = listOf(main, cash), categories = listOf(food))).rows.transactions
        fun key(t: Transaction) = listOf(t.date, t.amount, t.currency, t.income, t.note, t.categoryId, t.accountId, t.transferId != null)
        assertEquals(written.map(::key).toSet(), read.map(::key).toSet())
        assertEquals(1, read.mapNotNull { it.transferId }.toSet().size)
    }
}
