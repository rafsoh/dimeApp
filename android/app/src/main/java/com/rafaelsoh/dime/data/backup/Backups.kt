package com.rafaelsoh.dime.data.backup

import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Budget
import com.rafaelsoh.dime.data.db.BudgetPeriod
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.QuickAdd
import com.rafaelsoh.dime.data.db.Repeat
import com.rafaelsoh.dime.data.db.RepeatUnit
import com.rafaelsoh.dime.data.db.Snapshot
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.db.newId
import com.rafaelsoh.dime.data.db.normalized
import com.rafaelsoh.dime.domain.Recurrence
import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/*
 * Converts between Dime's data and the iOS backup file, both ways. A file written here restores on iOS, and
 * an iOS backup restores here, which is how people move from iPhone to Android.
 */

/** The backup file for [data]. [zone] gives transactions the day and month iOS stores. */
fun backupOf(data: Snapshot, mainCurrency: String, createdAt: Instant, zone: ZoneId): BackupFile {
    val main = data.accounts.firstOrNull { it.isMain }
    fun accountRef(id: String) = id.takeUnless { it == Account.MAIN_ID }

    return BackupFile(
        version = if (data.transactions.any { it.repeat?.until != null }) BACKUP_REPEAT_ENDS_VERSION else BACKUP_CURRENT_VERSION,
        createdAt = createdAt,
        mainCurrency = mainCurrency,
        categories = data.categories.map {
            CategoryRecord(ref = it.id, id = it.id, name = it.name, emoji = it.emoji, colour = it.colour, income = it.income, order = it.sortOrder, dateCreated = it.createdAt)
        },
        transactions = data.transactions.map {
            val local = it.date.atZone(zone).toLocalDate()
            TransactionRecord(
                id = it.id, note = it.note, amount = it.amount.toDouble(), date = it.date,
                day = local.atStartOfDay(zone).toInstant(), month = local.withDayOfMonth(1).atStartOfDay(zone).toInstant(),
                income = it.income, onceRecurring = it.fromRepeat,
                recurringType = it.repeat?.unit?.raw ?: 0, recurringCoefficient = it.repeat?.every ?: 0,
                categoryRef = it.categoryId, currencyCode = it.currency, accountRef = accountRef(it.accountId), transferId = it.transferId, splitId = it.splitId,
                recurrenceEnd = it.repeat?.until?.plusDays(1)?.atStartOfDay(zone)?.minusSeconds(1)?.toInstant(), recurrenceDay = it.repeat?.monthDay,
            )
        },
        budgets = data.budgets.filterNot { it.isOverall }.map {
            BudgetRecord(
                id = it.id, amount = it.amount.toDouble(), dateCreated = it.createdAt, green = it.green, startDate = it.start,
                type = it.period.raw, categoryRef = it.categoryId, rolloverEnabled = it.rolloverEnabled,
                rolloverAnchor = it.rolloverAnchor, rolloverBalance = it.rolloverBalance.toDouble(), accountScope = scopeStorage(it.accountScope),
            )
        },
        mainBudgets = data.budgets.filter { it.isOverall }.map {
            MainBudgetRecord(
                amount = it.amount.toDouble(), dateCreated = it.createdAt, green = it.green, startDate = it.start, type = it.period.raw,
                rolloverEnabled = it.rolloverEnabled, rolloverAnchor = it.rolloverAnchor, rolloverBalance = it.rolloverBalance.toDouble(),
                accountScope = scopeStorage(it.accountScope),
            )
        },
        templates = data.quickAdds.map {
            TemplateRecord(
                id = it.id, amount = it.amount.toDouble(), income = it.income, note = it.note, order = it.sortOrder,
                recurringCoefficient = it.repeat?.every ?: 0, recurringType = it.repeat?.unit?.raw ?: 0,
                categoryRef = it.categoryId, currencyCode = it.currency, accountRef = accountRef(it.accountId),
            )
        },
        accounts = data.accounts.filterNot { it.isMain }.map {
            AccountRecord(
                ref = it.id, id = it.id, name = it.name, order = it.sortOrder, dateCreated = it.createdAt,
                symbol = it.symbol.ifEmpty { null }, kind = it.kind.raw.takeUnless { raw -> raw == 0 },
                targetAmount = it.targetAmount.toDouble().takeUnless { amount -> amount == 0.0 },
                targetDate = it.targetDate, repeatsMonthly = true.takeIf { _ -> it.repeatsMonthly },
                startingBalance = it.startingBalance.toDouble().takeUnless { amount -> amount == 0.0 },
                interestRate = it.interestRate.toDouble().takeUnless { rate -> rate == 0.0 },
                paymentAmount = it.paymentAmount.toDouble().takeUnless { amount -> amount == 0.0 },
                closedAt = it.closedAt,
                currencyCode = it.currencyCode,
            )
        },
        mainAccountName = main?.name?.takeUnless { it == DEFAULT_MAIN_NAME },
        mainAccountSymbol = main?.symbol?.ifEmpty { null },
    )
}

private const val DEFAULT_MAIN_NAME = "Main"

/**
 * What restoring [file] adds to [existing]: whatever the backup has and this device lacks. Nothing here is
 * removed or changed, except that Main takes the backup's name and icon if it still has the defaults.
 * Matching follows iOS: accounts by id then name; categories by id, then name, then emoji; transactions by
 * id, or by date, amount, note and direction when an old backup has no ids.
 * [mainCurrency] is used for transactions from backups too old to say their currency.
 *
 * A repeating transaction with an occurrence already due by [today] comes back without repeating (iOS
 * `isScheduleDue`). Otherwise it would log every one since the backup: beside those a later row already logged, or for
 * something that was cancelled.
 */
fun restoreRows(
    file: BackupFile,
    existing: Snapshot,
    mainCurrency: String,
    today: LocalDate = LocalDate.now(),
    zone: ZoneId = ZoneId.systemDefault(),
): Snapshot {
    val currency = (file.mainCurrency ?: mainCurrency).uppercase()

    // Accounts. A backup's Main is "no account" (a null ref).
    val accounts = existing.accounts.toMutableList()
    val accountIds = mutableMapOf<String, String>()
    val added = mutableListOf<Account>()
    // After this device's own accounts, in the backup's order. Main is always first, whatever its order.
    val nextOrder = (existing.accounts.filterNot { it.isMain }.maxOfOrNull { it.sortOrder } ?: -1) + 1
    for (record in file.accounts.orEmpty()) {
        val kind = AccountKind.fromRaw(record.kind)
        val match = accounts.firstOrNull { record.id != null && it.id == record.id }
            ?: accounts.firstOrNull { !it.isMain && it.kind == kind && record.name != null && it.name.equals(record.name, ignoreCase = true) }
        val account = match ?: Account(
            id = record.id ?: newId(),
            name = record.name.orEmpty(),
            symbol = record.symbol.orEmpty(),
            sortOrder = nextOrder + record.order,
            createdAt = record.dateCreated ?: Instant.EPOCH,
            kind = kind,
            targetAmount = decimal(record.targetAmount ?: 0.0),
            targetDate = record.targetDate,
            repeatsMonthly = record.repeatsMonthly ?: false,
            startingBalance = decimal(record.startingBalance ?: 0.0),
            interestRate = decimal(record.interestRate ?: 0.0),
            paymentAmount = decimal(record.paymentAmount ?: 0.0),
            closedAt = record.closedAt,
            currencyCode = (record.currencyCode ?: currency).takeUnless { it.equals(mainCurrency, ignoreCase = true) }?.uppercase(),
        ).also { added += it; accounts += it }
        accountIds[record.ref] = account.id
    }
    val main = existing.accounts.firstOrNull { it.isMain }
    if (main != null && main.name == DEFAULT_MAIN_NAME && main.symbol.isEmpty() && (file.mainAccountName != null || file.mainAccountSymbol != null)) {
        added += main.copy(name = file.mainAccountName ?: main.name, symbol = file.mainAccountSymbol.orEmpty())
    }
    fun accountId(ref: String?) = ref?.let(accountIds::get) ?: Account.MAIN_ID
    fun scope(storage: String?) = scopeKeys(storage)?.map { accountIds[it] ?: it }?.toSet()

    // Categories.
    val categories = existing.categories.toMutableList()
    val categoryIds = mutableMapOf<String, String>()
    val addedCategories = mutableListOf<Category>()
    for (record in file.categories) {
        val match = categories.firstOrNull { record.id != null && it.id == record.id }
            ?: categories.firstOrNull { it.income == record.income && record.name != null && it.name.equals(record.name, ignoreCase = true) }
            ?: categories.firstOrNull { it.income == record.income && record.emoji != null && it.emoji == record.emoji }
        val category = match ?: Category(
            id = record.id ?: newId(),
            name = record.name.orEmpty(),
            emoji = record.emoji.orEmpty(),
            colour = record.colour ?: "#FFFFFF",
            income = record.income,
            sortOrder = record.order,
            createdAt = record.dateCreated ?: Instant.EPOCH,
        ).also { addedCategories += it; categories += it }
        categoryIds[record.ref] = category.id
    }

    // Transactions.
    val transactionIds = existing.transactions.mapTo(mutableSetOf()) { it.id }
    val contentKeys = existing.transactions.mapTo(mutableSetOf()) { contentKey(it.date, it.amount, it.note, it.income) }
    val transactions = file.transactions.mapNotNull { record ->
        val date = record.date ?: record.day ?: return@mapNotNull null
        val amount = decimal(record.amount)
        val isNew = if (record.id != null) transactionIds.add(record.id) else contentKeys.add(contentKey(date, amount, record.note.orEmpty(), record.income))
        if (!isNew) return@mapNotNull null
        Transaction(
            id = record.id ?: newId(),
            amount = amount,
            currency = record.currencyCode?.uppercase() ?: currency,
            income = record.income,
            date = date,
            note = record.note.orEmpty(),
            categoryId = record.categoryRef?.let(categoryIds::get),
            accountId = accountId(record.accountRef),
            transferId = record.transferId,
            splitId = record.splitId,
            repeat = repeatOf(record.recurringType, record.recurringCoefficient)
                ?.copy(until = record.recurrenceEnd?.atZone(zone)?.toLocalDate(), monthDay = record.recurrenceDay?.takeIf { it in 29..31 })
                ?.takeIf { repeat -> Recurrence.next(date.atZone(zone).toLocalDate(), repeat).let { it != null && it > today } },
            fromRepeat = record.onceRecurring,
        )
    }

    // Budgets. One per category, and one overall.
    val budgetIds = existing.budgets.mapTo(mutableSetOf()) { it.id }
    val budgetedCategories = existing.budgets.mapNotNullTo(mutableSetOf()) { it.categoryId }
    val budgets = file.budgets.mapNotNull { record ->
        val categoryId = record.categoryRef?.let(categoryIds::get) ?: return@mapNotNull null
        if ((record.id != null && record.id in budgetIds) || !budgetedCategories.add(categoryId)) return@mapNotNull null
        Budget(
            id = record.id ?: newId(), categoryId = categoryId, amount = decimal(record.amount),
            period = BudgetPeriod.fromRaw(record.type), start = record.startDate ?: record.dateCreated ?: Instant.EPOCH,
            green = record.green, rolloverEnabled = record.rolloverEnabled ?: false, rolloverAnchor = record.rolloverAnchor,
            rolloverBalance = decimal(record.rolloverBalance ?: 0.0), accountScope = scope(record.accountScope),
            createdAt = record.dateCreated ?: Instant.EPOCH,
        )
    }.toMutableList()
    val overall = file.mainBudgets.firstOrNull()
    if (overall != null && existing.budgets.none { it.isOverall }) {
        budgets += Budget(
            id = Budget.OVERALL_ID, amount = decimal(overall.amount), period = BudgetPeriod.fromRaw(overall.type),
            start = overall.startDate ?: overall.dateCreated ?: Instant.EPOCH, green = overall.green,
            rolloverEnabled = overall.rolloverEnabled ?: false, rolloverAnchor = overall.rolloverAnchor,
            rolloverBalance = decimal(overall.rolloverBalance ?: 0.0), accountScope = scope(overall.accountScope),
            createdAt = overall.dateCreated ?: Instant.EPOCH,
        )
    }

    // Quick Adds, by id, never two in the same slot, and no more than the limit.
    val quickAddIds = existing.quickAdds.mapTo(mutableSetOf()) { it.id }
    val slots = existing.quickAdds.mapTo(mutableSetOf()) { it.sortOrder }
    val quickAdds = file.templates.mapNotNull { record ->
        if ((record.id != null && record.id in quickAddIds) || slots.size >= QuickAdd.LIMIT || !slots.add(record.order)) return@mapNotNull null
        QuickAdd(
            id = record.id ?: newId(), amount = decimal(record.amount), currency = record.currencyCode?.uppercase() ?: currency,
            income = record.income, note = record.note.orEmpty(), categoryId = record.categoryRef?.let(categoryIds::get),
            accountId = accountId(record.accountRef), repeat = repeatOf(record.recurringType, record.recurringCoefficient), sortOrder = record.order,
        )
    }

    return Snapshot(added, addedCategories, transactions, budgets, quickAdds)
}

/** How many repeating transactions [restored] brought back from [file] without repeating. */
fun stoppedRepeating(file: BackupFile, restored: Snapshot): Int {
    val repeating = file.transactions.filter { it.recurringType > 0 }.mapNotNullTo(HashSet()) { it.id }
    return restored.transactions.filter { it.id in repeating && it.repeat == null }.distinctBy { it.transferId ?: it.id }.size
}

/** iOS stores Doubles; their shortest decimal text is the amount that was entered. */
private fun decimal(value: Double) = BigDecimal.valueOf(value).normalized()

/** Old iOS records can have a coefficient of 0, which meant every 1. */
private fun repeatOf(type: Int, coefficient: Int) = RepeatUnit.fromRaw(type)?.let { Repeat(it, maxOf(1, coefficient)) }

// Compares amounts by value, so 5.9 and 5.90 match.
private fun contentKey(date: Instant, amount: BigDecimal, note: String, income: Boolean) =
    "${date.toEpochMilli()}|${amount.stripTrailingZeros().toPlainString()}|$note|$income"

private fun scopeKeys(storage: String?) =
    storage?.split(',')?.map(String::trim)?.filter(String::isNotEmpty)?.takeIf { it.isNotEmpty() }

private fun scopeStorage(scope: Set<String>?) = scope?.takeIf { it.isNotEmpty() }?.sorted()?.joinToString(",")
