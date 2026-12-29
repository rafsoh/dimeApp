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
    private const val ADJUSTMENT_OUT = "adjustment out"
    private const val ADJUSTMENT_IN = "adjustment in"
    /** A transfer's row until [pairTransfers] finds its other half. */
    private const val UNPAIRED = ""
    private val TYPES = setOf("expense", "income", TRANSFER_OUT, TRANSFER_IN, ADJUSTMENT_OUT, ADJUSTMENT_IN)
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
                    transaction.isBalanceAdjustment -> if (transaction.income) "Adjustment In" else "Adjustment Out"
                    transaction.transferId != null -> if (transaction.income) "Transfer In" else "Transfer Out"
                    transaction.income -> "Income"
                    else -> "Expense"
                }
                val columns = listOf(
                    DATE.format(transaction.date.atZone(zone)),
                    field(transaction.note),
                    decimals(transaction),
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
     * What importing [text] adds to [existing]. Categories and accounts are matched by name, or made, and a transfer's
     * two rows become one transfer again. Transactions already here are skipped, see [withoutDuplicates], so importing
     * twice adds nothing.
     */
    fun read(text: String, existing: Snapshot, mainCurrency: String): Result {
        val records = records(text.removePrefix("\uFEFF"))
        val header = records.firstOrNull()?.map { it.trim().lowercase() } ?: return Result.Unreadable(null)
        val columns = HEADER.lowercase().split(',').associateWith { header.indexOf(it) }
        if (listOf("date", "note", "amount", "category", "type").any { columns[it]!! < 0 }) return Result.Unreadable(1)

        val categories = existing.categories.toMutableList()
        val accounts = existing.accounts.toMutableList()
        val newCategories = mutableListOf<Category>()
        val newAccounts = mutableListOf<Account>()
        val transactions = mutableListOf<Transaction>()

        for ((index, record) in records.drop(1).withIndex()) {
            if (record.all { it.isBlank() }) continue
            fun field(name: String) = columns[name]!!.takeIf { it >= 0 }?.let { record.getOrNull(it)?.trim() }.orEmpty()

            val type = field("type").lowercase()
            val income = type == "income" || type == TRANSFER_IN || type == ADJUSTMENT_IN
            val transfer = type == TRANSFER_OUT || type == TRANSFER_IN
            val adjustment = type == ADJUSTMENT_OUT || type == ADJUSTMENT_IN
            val date = runCatching { OffsetDateTime.parse(field("date"), DATE).toInstant() }.getOrNull()
            val amount = field("amount").toBigDecimalOrNull()?.abs()?.normalized()
            if (date == null || amount == null || type !in TYPES) {
                return Result.Unreadable(index + 2)
            }

            val categoryName = field("category")
            val category = if (transfer || adjustment || categoryName.isEmpty()) null else {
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

            val id = newId()
            transactions += Transaction(
                id = id,
                amount = amount,
                currency = field("currency").ifEmpty { account.currency(mainCurrency) }.uppercase(),
                income = income,
                date = date,
                note = field("note"),
                categoryId = category?.id,
                accountId = account.id,
                transferId = if (transfer) UNPAIRED else if (adjustment) id else null,
            )
        }

        val new = withoutDuplicates(pairTransfers(transactions), existing, categories.associateBy { it.id })
        // Nothing is made for rows that were already here, such as an account that has been renamed since.
        val usedCategories = new.mapNotNullTo(HashSet()) { it.categoryId }
        val usedAccounts = new.mapTo(HashSet()) { it.accountId }
        return Result.Rows(
            Snapshot(newAccounts.filter { it.id in usedAccounts }, newCategories.filter { it.id in usedCategories }, new),
            skipped = transactions.size - new.size,
        )
    }

    /**
     * [read] without what [existing] already has: the same second, amount, note and direction. Each existing
     * transaction stands for one row only, so two equal rows, such as two fares logged together, are both kept. Rows
     * match in their own account first, then in any, so renaming an account since the export doesn't add everything
     * again. A transfer is skipped whole or not at all.
     */
    private fun withoutDuplicates(read: List<Transaction>, existing: Snapshot, categories: Map<String, Category>): List<Transaction> {
        val unmatched = existing.transactions.groupByTo(HashMap(), { key(it, categories) }, { it.accountId })
        fun take(entry: List<Transaction>, sameAccount: Boolean): Boolean {
            val taken = mutableListOf<Pair<MutableList<String>, String>>()
            for (row in entry) {
                val accounts = unmatched[key(row, categories)]
                val account = accounts?.firstOrNull { !sameAccount || it == row.accountId }
                if (accounts == null || account == null) {
                    taken.forEach { (list, id) -> list += id }
                    return false
                }
                accounts -= account
                taken += accounts to account
            }
            return true
        }
        val entries = read.groupBy { it.transferId ?: it.id }.values
        return entries.filterNot { take(it, sameAccount = true) }.filterNot { take(it, sameAccount = false) }.flatten()
    }

    /** Each Transfer Out takes the first matching Transfer In (same moment, amount and currency). */
    private fun pairTransfers(transactions: List<Transaction>): List<Transaction> {
        val legs = transactions.filter { it.transferId == UNPAIRED }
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
        return transactions.map { if (it.transferId == UNPAIRED) it.copy(transferId = paired[it]) else it }
    }

    /** As the file holds it: to the second, with [write]'s decimals. A note that only repeats the category's name is no note. */
    private fun key(transaction: Transaction, categories: Map<String, Category>): String {
        val note = transaction.note.trim().takeUnless { it.equals(transaction.categoryId?.let(categories::get)?.name, ignoreCase = true) }
        return "${transaction.date.epochSecond}|${decimals(transaction)}|${note.orEmpty()}|${transaction.income}"
    }

    private fun decimals(transaction: Transaction): String =
        transaction.amount.setScale(maxOf(2, Money.fractionDigits(transaction.currency)), RoundingMode.HALF_EVEN).toPlainString()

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
