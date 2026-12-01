package com.rafaelsoh.dime.domain

import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.Snapshot
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.db.newId
import com.rafaelsoh.dime.data.db.normalized
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * Dime's own CSV, as Settings > Export Data writes it on iOS or Android, and imports it:
 * `Date,Note,Amount,Category,Type,Currency,Account`, with the last two missing from older exports.
 * This is how people move from iPhone today, since iOS doesn't export its backups.
 */
object DimeCsv {
    const val HEADER = "Date,Note,Amount,Category,Type,Currency,Account"
    private const val TRANSFER_OUT = "transfer out"
    private const val TRANSFER_IN = "transfer in"
    private val DATE = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss Z", Locale.ROOT)

    /**
     * iOS `ExportCSV`: newest first, dates in [zone] to the second, and amounts with two decimals, or three for
     * currencies like KWD. Transfers' legs are "Transfer Out" and "Transfer In", so an import recreates the transfer.
     */
    fun write(transactions: List<Transaction>, categories: Map<String, Category>, accounts: Map<String, Account>, zone: ZoneId): String =
        buildString {
            append(HEADER).append('\n')
            for (transaction in transactions.sortedByDescending { it.date }) {
                val type = when {
                    transaction.transferId != null -> if (transaction.income) "Transfer In" else "Transfer Out"
                    transaction.income -> "Income"
                    else -> "Expense"
                }
                val columns = listOf(
                    DATE.format(transaction.date.atZone(zone)),
                    field(transaction.note),
                    transaction.amount.setScale(maxOf(2, Money.fractionDigits(transaction.currency)), RoundingMode.HALF_EVEN).toPlainString(),
                    field(transaction.categoryId?.let(categories::get)?.name.orEmpty()),
                    type,
                    transaction.currency.uppercase(),
                    field(accounts[transaction.accountId]?.name.orEmpty()),
                )
                append(columns.joinToString(",")).append('\n')
            }
        }

    /** Quoted only when it holds a comma, a quote or a line break, as iOS does; [records] reads it back. */
    private fun field(value: String): String =
        if (value.none { it == ',' || it == '"' || it in "\n\r\u000B\u000C\u0085  " }) value
        else "\"" + value.replace("\"", "\"\"") + "\""

    sealed interface Result {
        /** The rows to add, and how many of the file's transactions were already here. */
        data class Rows(val rows: Snapshot, val skipped: Int) : Result
        /** Not a Dime export, or a row that can't be read (1-based line in the file). */
        data class Unreadable(val line: Int?) : Result
    }

    /**
     * What importing [text] adds to [existing]. Categories and accounts are matched by name, or made; a
     * transaction already here (same moment, amount, note and direction) is skipped, so importing twice
     * adds nothing; a transfer's two rows become one transfer again.
     */
    fun read(text: String, existing: Snapshot, mainCurrency: String): Result {
        val records = records(text.removePrefix("﻿"))
        val header = records.firstOrNull()?.map { it.trim().lowercase() } ?: return Result.Unreadable(null)
        val columns = HEADER.lowercase().split(',').associateWith { header.indexOf(it) }
        if (listOf("date", "note", "amount", "category", "type").any { columns[it]!! < 0 }) return Result.Unreadable(1)

        val categories = existing.categories.toMutableList()
        val accounts = existing.accounts.toMutableList()
        val newCategories = mutableListOf<Category>()
        val newAccounts = mutableListOf<Account>()
        val keys = existing.transactions.mapTo(mutableSetOf()) { key(it) }
        val transactions = mutableListOf<Transaction>()
        var skipped = 0

        for ((index, record) in records.drop(1).withIndex()) {
            if (record.all { it.isBlank() }) continue
            fun field(name: String) = columns[name]!!.takeIf { it >= 0 }?.let { record.getOrNull(it)?.trim() }.orEmpty()

            val type = field("type").lowercase()
            val income = type == "income" || type == TRANSFER_IN
            val transfer = type == TRANSFER_OUT || type == TRANSFER_IN
            val date = runCatching { OffsetDateTime.parse(field("date"), DATE).toInstant() }.getOrNull()
            val amount = field("amount").toBigDecimalOrNull()?.abs()?.normalized()
            if (date == null || amount == null || type !in setOf("expense", "income", TRANSFER_OUT, TRANSFER_IN)) {
                return Result.Unreadable(index + 2)
            }

            val categoryName = field("category")
            val category = if (transfer || categoryName.isEmpty()) null else {
                categories.firstOrNull { it.income == income && it.name.equals(categoryName, ignoreCase = true) }
                    ?: Category(
                        name = categoryName,
                        emoji = defaultEmoji(categoryName, income),
                        colour = if (income) INCOME_CATEGORY_COLOUR else unusedColour(categories, newCategories.size),
                        income = income,
                        sortOrder = (categories.filter { it.income == income }.maxOfOrNull { it.sortOrder } ?: -1) + 1,
                    ).also { categories += it; newCategories += it }
            }

            val accountName = field("account")
            val account = if (accountName.isEmpty()) accounts.first { it.isMain } else {
                accounts.firstOrNull { it.name.equals(accountName, ignoreCase = true) }
                    ?: Account(name = accountName, sortOrder = (accounts.filterNot { it.isMain }.maxOfOrNull { it.sortOrder } ?: -1) + 1)
                        .also { accounts += it; newAccounts += it }
            }

            val transaction = Transaction(
                amount = amount,
                currency = field("currency").ifEmpty { mainCurrency }.uppercase(),
                income = income,
                date = date,
                note = field("note"),
                categoryId = category?.id,
                accountId = account.id,
                transferId = if (transfer) "" else null,
            )
            if (keys.add(key(transaction))) transactions += transaction else skipped++
        }

        return Result.Rows(Snapshot(newAccounts, newCategories, pairTransfers(transactions)), skipped)
    }

    /** Each Transfer Out takes the first matching Transfer In (same moment, amount and currency). */
    private fun pairTransfers(transactions: List<Transaction>): List<Transaction> {
        val legs = transactions.filter { it.transferId != null }
        val unmatchedIn = legs.filter { it.income }.toMutableList()
        val paired = mutableMapOf<Transaction, String>()
        for (out in legs.filterNot { it.income }) {
            val into = unmatchedIn.firstOrNull { it.date == out.date && it.amount == out.amount && it.currency == out.currency } ?: continue
            unmatchedIn -= into
            val id = newId()
            paired[out] = id
            paired[into] = id
        }
        // A leg without its pair is kept as a plain expense or income rather than lost.
        return transactions.map { if (it.transferId == null) it else it.copy(transferId = paired[it]) }
    }

    private fun key(transaction: Transaction) =
        "${transaction.date.epochSecond}|${transaction.amount.normalized().toPlainString()}|${transaction.note}|${transaction.income}"

    /** iOS gives new categories the colours no category has yet, then cycles through them. */
    private fun unusedColour(categories: List<Category>, created: Int): String =
        CategoryColours.firstOrNull { colour -> categories.none { it.colour.equals(colour, ignoreCase = true) } }
            ?: CategoryColours[created % CategoryColours.size]

    /** RFC 4180: commas, quoted fields with doubled quotes, and line breaks inside quotes. */
    internal fun records(text: String): List<List<String>> {
        val records = mutableListOf<List<String>>()
        var record = mutableListOf<String>()
        val field = StringBuilder()
        var quoted = false
        var i = 0
        while (i < text.length) {
            val c = text[i]
            when {
                quoted && c == '"' && text.getOrNull(i + 1) == '"' -> { field.append('"'); i++ }
                c == '"' -> quoted = !quoted
                !quoted && c == ',' -> { record += field.toString(); field.clear() }
                !quoted && (c == '\n' || c == '\r') -> {
                    if (c == '\r' && text.getOrNull(i + 1) == '\n') i++
                    record += field.toString(); field.clear()
                    records += record; record = mutableListOf()
                }
                else -> field.append(c)
            }
            i++
        }
        if (field.isNotEmpty() || record.isNotEmpty()) { record += field.toString(); records += record }
        return records
    }

}
