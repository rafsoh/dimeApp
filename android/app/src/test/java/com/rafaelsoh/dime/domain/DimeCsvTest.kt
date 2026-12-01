package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.DimeDatabase
import com.rafaelsoh.dime.data.db.Snapshot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.math.BigDecimal
import java.time.Instant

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
}
