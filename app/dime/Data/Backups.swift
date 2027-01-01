//
//  Backups.swift
//  dime
//

import Combine
import CoreData
import Foundation
import os
import SwiftUI
import WidgetKit

#if os(iOS)
import UIKit
#endif

struct BackupSummary: Identifiable, Equatable {
    let url: URL
    let createdAt: Date
    let transactionCount: Int

    var id: URL { url }
}

struct RestoreResult {
    var transactions = 0
    var categories = 0
    var budgets = 0
    var templates = 0
    var accounts = 0
    var groups = 0
    /// Transactions and templates still in the store that had lost their account, put back in it.
    var relinked = 0
    /// Repeating transactions that came back without repeating, because an occurrence was already due.
    var stoppedRepeating = 0
    /// Main's name and icon in the backup. Main has no object to restore, so the manager adopts them
    /// where this device hasn't set its own.
    var mainAccountName: String?
    var mainAccountSymbol: String?

    var total: Int { transactions + categories + budgets + templates + accounts + groups + relinked }
}

private struct BackupFile: Codable {
    // 2 added Transaction.currencyCode. 3 added accounts, transfers and budget account scopes. 4 added
    // Account.currencyCode. 5 added category groups and their budgets. A backup without groups is still written as
    // 4, so a version from before groups can restore it. 6 added when a repeat ends; an earlier version would repeat
    // it forever, so only a backup with one is written as 6.
    static let currentVersion = 6

    /// The version a file is written as: the lowest that holds everything in it.
    static func version(hasGroups: Bool, hasRepeatEnds: Bool) -> Int {
        hasRepeatEnds ? 6 : (hasGroups ? 5 : 4)
    }

    var version = BackupFile.currentVersion
    var createdAt: Date
    // What a transaction without a currency was in when this was written.
    var mainCurrency: String?
    var categories: [CategoryRecord]
    var transactions: [TransactionRecord]
    var budgets: [BudgetRecord]
    var mainBudgets: [MainBudgetRecord]
    var templates: [TemplateRecord]
    /// Missing from backups made before accounts; everything in those is in Main.
    var accounts: [AccountRecord]?
    /// Main's own name, when the user renamed it.
    var mainAccountName: String?
    /// Main's own icon, when the user changed it.
    var mainAccountSymbol: String?
    /// Category groups, from version 5. Missing when there are none.
    var groups: [GroupRecord]? = nil
}

private struct GroupRecord: Codable {
    var id: UUID?
    var name: String?
    var colour: String?
    var income: Bool
    var dateCreated: Date?
    /// The group's categories as category refs, in its order. An id this store had no category for is kept as it is.
    var memberRefs: [String]
    var budget: GroupBudgetRecord?
}

private struct GroupBudgetRecord: Codable {
    var id: UUID?
    var amount: Double
    var dateCreated: Date?
    var startDate: Date?
    var type: Int16
    var rolloverEnabled: Bool
    var rolloverAnchor: Date?
    var rolloverBalance: Double
    var accountScope: String?
}

private struct AccountRecord: Codable {
    var ref: String
    var id: UUID?
    var name: String?
    var order: Int64
    var dateCreated: Date?
    /// Missing from backups made before accounts had icons; those guess one from their name.
    var symbol: String?
    /// Goals and debts. All missing from backups made before them, which restore as everyday accounts.
    var kind: Int16?
    var targetAmount: Double?
    var targetDate: Date?
    var repeatsMonthly: Bool?
    var startingBalance: Double?
    var interestRate: Double?
    var paymentAmount: Double?
    var closedAt: Date?
    /// The currency the account's balance is kept in. Missing from backups before version 4, and nil for an account
    /// in the main currency, which is `BackupFile.mainCurrency`.
    var currencyCode: String?
}

private struct CategoryRecord: Codable {
    var ref: String
    var id: UUID?
    var name: String?
    var emoji: String?
    var colour: String?
    var income: Bool
    var order: Int64
    var dateCreated: Date?
}

private struct TransactionRecord: Codable {
    var id: UUID?
    var note: String?
    var amount: Double
    var date: Date?
    var day: Date?
    var month: Date?
    var income: Bool
    var onceRecurring: Bool
    var recurringType: Int16
    var recurringCoefficient: Int16
    var categoryRef: String?
    var currencyCode: String?
    /// Nil for Main.
    var accountRef: String?
    var transferID: UUID?
    /// The payment a debt's interest was logged with.
    var splitID: UUID?
    /// When a repeat stops, and the day of the month it keeps to. Nil for neither, as in older backups.
    var recurrenceEnd: Date?
    var recurrenceDay: Int16?

    // Matches transactions from versions that didn't assign ids. Leaves out the currency so backups
    // written before it existed still match.
    static func contentKey(date: Date?, amount: Double, note: String?, income: Bool) -> String {
        "\(date?.timeIntervalSinceReferenceDate ?? 0)|\(amount)|\(note ?? "")|\(income)"
    }
}

private struct BudgetRecord: Codable {
    var id: UUID?
    var amount: Double
    var dateCreated: Date?
    var green: Bool
    var startDate: Date?
    var type: Int16
    var categoryRef: String?
    // Rollover, added later: optional so older backups still decode.
    var rolloverEnabled: Bool?
    var rolloverAnchor: Date?
    var rolloverBalance: Double?
    /// Account refs (and "main"); nil counts every account.
    var accountScope: String?
}

private struct MainBudgetRecord: Codable {
    var amount: Double
    var dateCreated: Date?
    var green: Bool
    var startDate: Date?
    var type: Int16
    var rolloverEnabled: Bool?
    var rolloverAnchor: Date?
    var rolloverBalance: Double?
    var accountScope: String?
}

private struct TemplateRecord: Codable {
    var id: UUID?
    var amount: Double
    var income: Bool
    var note: String?
    var order: Int16
    var recurringCoefficient: Int16
    var recurringType: Int16
    var categoryRef: String?
    /// Missing from backups made before templates had a currency; those templates use the main currency.
    var currencyCode: String?
    var accountRef: String?
}

// Backups are plain JSON rather than copies of the SQLite file, so restoring never touches the CloudKit
// mirroring metadata stored in the database.
struct BackupStore {
    enum FormatError: Error {
        case newerVersion(Int)
    }

    let directory: URL

    // Backups are written after any change, so many can be written in a day. Loss is often noticed weeks later
    // (support emails: "the last record was in May"), so older ones are thinned out rather than dropped.
    static let recentCount = 5
    static let dailyCount = 14
    static let weeklyCount = 8

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Backups", isDirectory: true)
    }

    // A drop this large since the last backup is treated as data loss rather than the user tidying up.
    static func looksLikeDataLoss(currentTransactionCount: Int, backupTransactionCount: Int) -> Bool {
        backupTransactionCount >= 10 && currentTransactionCount * 2 < backupTransactionCount
    }

    func list() -> [BackupSummary] {
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        } catch {
            // No folder yet just means no backups. Anything else hides backups that are there.
            let nsError = error as NSError
            if !(nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError) {
                DataIntegrityLog.readFailed(error, entity: "Backup", operation: "list")
            }
            urls = []
        }
        return urls.compactMap(Self.summary(for:)).sorted { $0.createdAt > $1.createdAt }
    }

    // File names carry the date and transaction count so listing never has to read the backups.
    private static func summary(for url: URL) -> BackupSummary? {
        let parts = url.deletingPathExtension().lastPathComponent.split(separator: "-")

        guard url.pathExtension == "json", parts.count == 3, parts[0] == "backup",
              let seconds = TimeInterval(parts[1]), let transactionCount = Int(parts[2])
        else {
            return nil
        }

        return BackupSummary(url: url, createdAt: Date(timeIntervalSince1970: seconds), transactionCount: transactionCount)
    }

    private static func reference(for category: Category) -> String {
        category.id?.uuidString ?? category.objectID.uriRepresentation().absoluteString
    }

    // Call on the context's queue.
    @discardableResult
    func write(from context: NSManagedObjectContext, at date: Date = .now, mainCurrency: String? = UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.string(forKey: "currency"), keeping: URL? = nil) throws -> BackupSummary {
        let categories: [Category] = try context.fetch(NSFetchRequest<Category>(entityName: "Category"))
        let transactionRequest: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        transactionRequest.relationshipKeyPathsForPrefetching = ["category"]
        let transactions = try context.fetch(transactionRequest)
        let budgets: [Budget] = try context.fetch(Budget.fetchRequest())
        let mainBudgets: [MainBudget] = try context.fetch(MainBudget.fetchRequest())
        let templates: [TemplateTransaction] = try context.fetch(TemplateTransaction.fetchRequest())
        let accounts: [Account] = try context.fetch(Account.fetchRequest())
        let groups: [CategoryGroup] = try context.fetch(NSFetchRequest<CategoryGroup>(entityName: "CategoryGroup"))
        let categoriesByID = Dictionary(categories.compactMap { category in category.id.map { ($0, category) } }, uniquingKeysWith: { first, _ in first })

        var file = BackupFile(
            createdAt: date,
            mainCurrency: mainCurrency?.uppercased(),
            categories: categories.map {
                CategoryRecord(ref: Self.reference(for: $0), id: $0.id, name: $0.name, emoji: $0.emoji, colour: $0.colour, income: $0.income, order: $0.order, dateCreated: $0.dateCreated)
            },
            transactions: transactions.map {
                TransactionRecord(id: $0.id, note: $0.note, amount: $0.amount, date: $0.date, day: $0.day, month: $0.month, income: $0.income, onceRecurring: $0.onceRecurring, recurringType: $0.recurringType, recurringCoefficient: $0.recurringCoefficient, categoryRef: $0.category.map(Self.reference(for:)), currencyCode: $0.currencyCode, accountRef: $0.account?.key, transferID: $0.transferID, splitID: $0.splitID, recurrenceEnd: $0.recurrenceEnd, recurrenceDay: $0.recurrenceDay > 0 ? $0.recurrenceDay : nil)
            },
            budgets: budgets.map {
                BudgetRecord(id: $0.id, amount: $0.amount, dateCreated: $0.dateCreated, green: $0.green, startDate: $0.startDate, type: $0.type, categoryRef: $0.category.map(Self.reference(for:)), rolloverEnabled: $0.rolloverEnabled, rolloverAnchor: $0.rolloverAnchor, rolloverBalance: $0.rolloverBalance, accountScope: $0.accountScope)
            },
            mainBudgets: mainBudgets.map {
                MainBudgetRecord(amount: $0.amount, dateCreated: $0.dateCreated, green: $0.green, startDate: $0.startDate, type: $0.type, rolloverEnabled: $0.rolloverEnabled, rolloverAnchor: $0.rolloverAnchor, rolloverBalance: $0.rolloverBalance, accountScope: $0.accountScope)
            },
            templates: templates.map {
                TemplateRecord(id: $0.id, amount: $0.amount, income: $0.income, note: $0.note, order: $0.order, recurringCoefficient: $0.recurringCoefficient, recurringType: $0.recurringType, categoryRef: $0.category.map(Self.reference(for:)), currencyCode: $0.currencyCode, accountRef: $0.account?.key)
            },
            accounts: accounts.map {
                AccountRecord(ref: $0.key, id: $0.id, name: $0.name, order: $0.order, dateCreated: $0.dateCreated, symbol: $0.symbol, kind: $0.kind, targetAmount: $0.targetAmount, targetDate: $0.targetDate, repeatsMonthly: $0.repeatsMonthly, startingBalance: $0.startingBalance, interestRate: $0.interestRate, paymentAmount: $0.paymentAmount, closedAt: $0.closedAt, currencyCode: $0.currencyCode)
            },
            mainAccountName: UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.string(forKey: MainAccount.nameKey),
            mainAccountSymbol: UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.string(forKey: MainAccount.symbolKey)
        )
        if !groups.isEmpty {
            let memberIDs = Self.memberIDs(try context.fetch(NSFetchRequest<GroupMembership>(entityName: "GroupMembership")).compactMap { (membership: GroupMembership) -> CategoryGroups.Claim<NSManagedObjectID>? in
                guard let id = membership.categoryID, let group = membership.group else { return nil }
                return CategoryGroups.Claim(group: group.objectID, categoryID: id, dateAdded: membership.dateAdded, id: membership.id)
            })
            file.groups = groups.map { group in
                let memberRefs = (memberIDs[group.objectID] ?? []).map { id in
                    categoriesByID[id].map(Self.reference(for:)) ?? id.uuidString
                }
                let budget = group.budget.map {
                    GroupBudgetRecord(id: $0.id, amount: $0.amount, dateCreated: $0.dateCreated, startDate: $0.startDate, type: $0.type, rolloverEnabled: $0.rolloverEnabled, rolloverAnchor: $0.rolloverAnchor, rolloverBalance: $0.rolloverBalance, accountScope: $0.accountScope)
                }
                return GroupRecord(id: group.id, name: group.name, colour: group.colour, income: group.income, dateCreated: group.dateCreated, memberRefs: memberRefs, budget: budget)
            }
        }
        file.version = BackupFile.version(hasGroups: file.groups?.isEmpty == false, hasRepeatEnds: file.transactions.contains { $0.recurrenceEnd != nil })

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("backup-\(Int(date.timeIntervalSince1970))-\(transactions.count).json")
        try JSONEncoder().encode(file).write(to: url, options: .atomic)
        prune(keeping: keeping)

        return BackupSummary(url: url, createdAt: Date(timeIntervalSince1970: TimeInterval(Int(date.timeIntervalSince1970))), transactionCount: transactions.count)
    }

    /// `keeping` is a backup about to be restored, which the fresh one made first mustn't push out.
    private func prune(keeping: URL? = nil) {
        let backups = list()
        let kept = Self.retained(backups)

        for backup in backups where !kept.contains(backup.url) && backup.url.lastPathComponent != keeping?.lastPathComponent {
            try? FileManager.default.removeItem(at: backup.url)
        }
    }

    /// The newest few, the newest of each of the last 14 days and 8 weeks that have one, and the one with the most
    /// transactions, so a store that lost data slowly still has its fullest copy.
    static func retained(_ backups: [BackupSummary], calendar: Calendar = .current) -> Set<URL> {
        let newestFirst = backups.sorted { $0.createdAt > $1.createdAt }
        var kept = Set(newestFirst.prefix(recentCount).map(\.url))
        var days = Set<Date>()
        var weeks = Set<Date>()

        for backup in newestFirst {
            let day = calendar.startOfDay(for: backup.createdAt)
            if days.count < dailyCount, days.insert(day).inserted {
                kept.insert(backup.url)
            }

            let week = calendar.dateInterval(of: .weekOfYear, for: backup.createdAt)?.start ?? day
            if weeks.count < weeklyCount, weeks.insert(week).inserted {
                kept.insert(backup.url)
            }
        }

        // max(by:) keeps the first of equals, which is the newest.
        if let fullest = newestFirst.max(by: { $0.transactionCount < $1.transactionCount }) {
            kept.insert(fullest.url)
        }

        return kept
    }

    // Adds back whatever the backup has and the store lacks, matched by id. Existing objects are never
    // removed, and only ever changed to fill in an account they've lost. Call on the context's queue; the caller saves.
    // `now` decides which schedules are already due, see `isScheduleDue`.
    func restore(_ backup: BackupSummary, into context: NSManagedObjectContext, asOf now: Date = .now) throws -> RestoreResult {
        try restore(contents: Data(contentsOf: backup.url), into: context, asOf: now)
    }

    func restore(contents: Data, into context: NSManagedObjectContext, asOf now: Date = .now) throws -> RestoreResult {
        let file = try JSONDecoder().decode(BackupFile.self, from: contents)

        // Fields this version doesn't know would be dropped from the restored objects.
        guard file.version <= BackupFile.currentVersion else {
            throw FormatError.newerVersion(file.version)
        }

        var result = RestoreResult()
        result.mainAccountName = file.mainAccountName
        result.mainAccountSymbol = file.mainAccountSymbol

        var accounts: [Account] = try context.fetch(Account.fetchRequest())
        var accountsByRef: [String: Account] = [:]
        let nextAccountOrder = (accounts.map(\.order).max() ?? -1) + 1

        for record in file.accounts ?? [] {
            // An account recreated after data loss has a new id; accounts are unique by name.
            let match = accounts.first { record.id != nil && $0.id == record.id }
                ?? accounts.first { record.name != nil && $0.name?.caseInsensitiveCompare(record.name ?? "") == .orderedSame }

            if let match {
                accountsByRef[record.ref] = match
                continue
            }

            let account = Account(context: context)
            account.id = record.id ?? UUID()
            account.name = record.name
            account.symbol = record.symbol ?? record.name.map(AccountIcons.guess(for:))
            account.dateCreated = record.dateCreated
            account.kind = record.kind ?? AccountKind.everyday.rawValue
            account.targetAmount = record.targetAmount ?? 0
            account.targetDate = record.targetDate
            account.repeatsMonthly = record.repeatsMonthly ?? false
            account.startingBalance = record.startingBalance ?? 0
            account.interestRate = record.interestRate ?? 0
            account.paymentAmount = record.paymentAmount ?? 0
            account.closedAt = record.closedAt
            // Like a transaction's: no currency meant the main currency of the device that wrote the backup.
            account.currencyCode = record.currencyCode ?? file.mainCurrency
            // After the store's own accounts, in the backup's order.
            account.order = nextAccountOrder + record.order
            accountsByRef[record.ref] = account
            accounts.append(account)
            result.accounts += 1
        }

        // Budget scopes name accounts by ref; a matched account may have another id in this store.
        func restoredScope(_ storage: String?) -> String? {
            guard let keys = AccountScope(storage: storage).keys else { return nil }
            let mapped = keys.map { key in key == MainAccount.key ? key : (accountsByRef[key]?.key ?? key) }
            return AccountScope(keys: Set(mapped)).storage
        }

        var categories: [Category] = try context.fetch(Category.fetchRequest())
        var categoriesByRef: [String: Category] = [:]

        for record in file.categories {
            // A category recreated after data loss has a new id; categories are unique by name and by emoji.
            let match = categories.first { record.id != nil && $0.id == record.id }
                ?? categories.first { $0.income == record.income && record.name != nil && $0.name?.caseInsensitiveCompare(record.name ?? "") == .orderedSame }
                ?? categories.first { $0.income == record.income && record.emoji != nil && $0.emoji == record.emoji }

            if let match {
                categoriesByRef[record.ref] = match
                continue
            }

            let category = Category(context: context)
            category.id = record.id ?? UUID()
            category.name = record.name
            category.emoji = record.emoji
            category.colour = record.colour
            category.income = record.income
            category.order = record.order
            category.dateCreated = record.dateCreated
            categoriesByRef[record.ref] = category
            categories.append(category)
            result.categories += 1
        }

        let existingTransactions: [Transaction] = try context.fetch(Transaction.fetchRequest())
        var transactionIDs = Set(existingTransactions.compactMap(\.id))
        let existingTransactionsByID = Dictionary(existingTransactions.compactMap { transaction in transaction.id.map { ($0, transaction) } }, uniquingKeysWith: { first, _ in first })
        var transactionKeys = Set(existingTransactions.map {
            TransactionRecord.contentKey(date: $0.date, amount: $0.amount, note: $0.note, income: $0.income)
        })

        for record in file.transactions {
            if let id = record.id {
                guard transactionIDs.insert(id).inserted else {
                    // Already here, so left as it is, except that one which lost its account, such as to a sync
                    // problem, goes back into it. A link is only ever filled in, never changed.
                    if let existing = existingTransactionsByID[id], existing.account == nil,
                       let account = record.accountRef.flatMap({ accountsByRef[$0] }) {
                        existing.account = account
                        result.relinked += 1
                    }
                    continue
                }
            } else {
                guard transactionKeys.insert(TransactionRecord.contentKey(date: record.date, amount: record.amount, note: record.note, income: record.income)).inserted else {
                    continue
                }
            }

            let transaction = Transaction(context: context)
            transaction.id = record.id ?? UUID()
            transaction.note = record.note
            transaction.amount = record.amount
            // The main currency may have changed since the backup, so a missing currency is pinned to the one it meant.
            transaction.currencyCode = record.currencyCode ?? file.mainCurrency
            transaction.date = record.date
            transaction.day = record.day
            transaction.month = record.month
            transaction.income = record.income
            transaction.onceRecurring = record.onceRecurring
            transaction.recurringType = record.recurringType
            transaction.recurringCoefficient = record.recurringCoefficient
            transaction.recurrenceEnd = record.recurrenceEnd
            transaction.recurrenceDay = record.recurrenceDay ?? 0
            transaction.category = record.categoryRef.flatMap { categoriesByRef[$0] }
            transaction.account = record.accountRef.flatMap { accountsByRef[$0] }
            transaction.transferID = record.transferID
            transaction.splitID = record.splitID
            if Self.isScheduleDue(transaction, asOf: now) {
                transaction.clearRecurrence()
                result.stoppedRepeating += 1
            }
            result.transactions += 1
        }

        let existingBudgets: [Budget] = try context.fetch(Budget.fetchRequest())
        var budgetIDs = Set(existingBudgets.compactMap(\.id))

        for record in file.budgets {
            if let id = record.id, budgetIDs.contains(id) {
                continue
            }

            let category = record.categoryRef.flatMap { categoriesByRef[$0] }

            if category?.budget != nil {
                continue
            }

            let id = record.id ?? UUID()
            let budget = Budget(context: context)
            budget.id = id
            budget.amount = record.amount
            budget.dateCreated = record.dateCreated
            budget.green = record.green
            budget.startDate = record.startDate
            budget.type = record.type
            budget.category = category
            budget.rolloverEnabled = record.rolloverEnabled ?? false
            budget.rolloverAnchor = record.rolloverAnchor
            budget.rolloverBalance = record.rolloverBalance ?? 0
            budget.accountScope = restoredScope(record.accountScope)
            budgetIDs.insert(id)
            result.budgets += 1
        }

        let mainBudgetRequest: NSFetchRequest<MainBudget> = MainBudget.fetchRequest()

        if try context.count(for: mainBudgetRequest) == 0, let record = file.mainBudgets.first {
            let mainBudget = MainBudget(context: context)
            mainBudget.amount = record.amount
            mainBudget.dateCreated = record.dateCreated
            mainBudget.green = record.green
            mainBudget.startDate = record.startDate
            mainBudget.type = record.type
            mainBudget.rolloverEnabled = record.rolloverEnabled ?? false
            mainBudget.rolloverAnchor = record.rolloverAnchor
            mainBudget.rolloverBalance = record.rolloverBalance ?? 0
            mainBudget.accountScope = restoredScope(record.accountScope)
            result.budgets += 1
        }

        let existingTemplates: [TemplateTransaction] = try context.fetch(TemplateTransaction.fetchRequest())
        var templateIDs = Set(existingTemplates.compactMap(\.id))
        var templateOrders = Set(existingTemplates.map(\.order))
        let existingTemplatesByID = Dictionary(existingTemplates.compactMap { template in template.id.map { ($0, template) } }, uniquingKeysWith: { first, _ in first })

        for record in file.templates {
            if let id = record.id, templateIDs.contains(id) {
                // Like transactions: a template that lost its account goes back into it.
                if let existing = existingTemplatesByID[id], existing.account == nil,
                   let account = record.accountRef.flatMap({ accountsByRef[$0] }) {
                    existing.account = account
                    result.relinked += 1
                }
                continue
            }

            guard templateOrders.insert(record.order).inserted else {
                continue
            }

            let id = record.id ?? UUID()
            let template = TemplateTransaction(context: context)
            template.id = id
            template.amount = record.amount
            template.income = record.income
            template.note = record.note
            template.order = record.order
            template.recurringCoefficient = record.recurringCoefficient
            template.recurringType = record.recurringType
            template.category = record.categoryRef.flatMap { categoriesByRef[$0] }
            template.currencyCode = record.currencyCode
            template.account = record.accountRef.flatMap { accountsByRef[$0] }
            templateIDs.insert(id)
            result.templates += 1
        }

        try restoreGroups(file.groups ?? [], madeAt: file.createdAt, categoriesByRef: categoriesByRef, restoredScope: restoredScope, into: context, result: &result)

        return result
    }

    /// Each group's categories, with one that two groups list only in the group that has it. Sorted, so an unchanged
    /// store writes the same file.
    private static func memberIDs(_ claims: [CategoryGroups.Claim<NSManagedObjectID>]) -> [NSManagedObjectID: [UUID]] {
        Dictionary(grouping: CategoryGroups.owners(claims), by: \.value).mapValues { $0.map(\.key).sorted { $0.uuidString < $1.uuidString } }
    }

    /// Adds back groups the store lacks. A group that's here is left as it is, and a category that a group here
    /// already lists stays in that group: the restored group only gets the rest, and isn't made if nothing's left.
    private func restoreGroups(_ records: [GroupRecord], madeAt date: Date, categoriesByRef: [String: Category], restoredScope: (String?) -> String?, into context: NSManagedObjectContext, result: inout RestoreResult) throws {
        guard !records.isEmpty else { return }
        let existing: [CategoryGroup] = try context.fetch(NSFetchRequest<CategoryGroup>(entityName: "CategoryGroup"))
        var groupIDs = Set(existing.compactMap(\.id))
        var claimed = Set(try context.fetch(NSFetchRequest<GroupMembership>(entityName: "GroupMembership")).filter { $0.group != nil }.compactMap(\.categoryID))
        let categories: [Category] = try context.fetch(NSFetchRequest<Category>(entityName: "Category"))
        let categoriesByID = Dictionary(categories.compactMap { category in category.id.map { ($0, category) } }, uniquingKeysWith: { first, _ in first })
        let existingGroupBudgetIDs = Set(try context.fetch(NSFetchRequest<GroupBudget>(entityName: "GroupBudget")).compactMap(\.id))

        for record in records {
            if let id = record.id, groupIDs.contains(id) {
                continue
            }

            var members: [Category] = []
            for ref in record.memberRefs {
                guard let category = categoriesByRef[ref] ?? UUID(uuidString: ref).flatMap({ categoriesByID[$0] }),
                      category.income == record.income, let id = category.id, !claimed.contains(id),
                      !members.contains(category) else { continue }
                members.append(category)
            }
            guard !members.isEmpty else { continue }

            let group = CategoryGroup(context: context)
            group.id = record.id ?? UUID()
            group.name = record.name
            group.colour = record.colour
            group.income = record.income
            group.dateCreated = record.dateCreated ?? Date.now
            for id in members.compactMap(\.id) {
                let membership = GroupMembership(context: context)
                membership.id = UUID()
                membership.categoryID = id
                // As old as the backup, so a later move made on another device still wins.
                membership.dateAdded = date
                membership.group = group
            }
            claimed.formUnion(members.compactMap(\.id))
            groupIDs.insert(group.id!)
            result.groups += 1

            if let budgetRecord = record.budget, budgetRecord.id.map({ !existingGroupBudgetIDs.contains($0) }) ?? true {
                let budget = GroupBudget(context: context)
                budget.id = budgetRecord.id ?? UUID()
                budget.amount = budgetRecord.amount
                budget.dateCreated = budgetRecord.dateCreated
                budget.startDate = budgetRecord.startDate
                budget.type = budgetRecord.type
                budget.rolloverEnabled = budgetRecord.rolloverEnabled
                budget.rolloverAnchor = budgetRecord.rolloverAnchor
                budget.rolloverBalance = budgetRecord.rolloverBalance
                budget.accountScope = restoredScope(budgetRecord.accountScope)
                budget.group = group
                result.budgets += 1
            }
        }
    }

    /// Whether a repeating transaction would log at least one occurrence straight away. Restored like that, it logs
    /// every one since the backup: beside those a later row already logged, or for something that was cancelled.
    private static func isScheduleDue(_ transaction: Transaction, asOf now: Date) -> Bool {
        guard transaction.recurringType > 0,
              let startOfTomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) else {
            return false
        }

        return transaction.nextTransactionDate < startOfTomorrow
    }
}

// MARK: Pre-migration copies

extension BackupStore {
    /// Writes a backup from a copy of the store kept before a migration (see StoreSnapshot), so the restore offer and
    /// Settings › Backups can bring back what it holds. People updating from 2.1.3 have no other copy: Dime only
    /// started writing backups in 3.0. Returns nil when the copy has no transactions. Not on the main thread.
    func writeBackup(fromSnapshotAt snapshotURL: URL, createdAt date: Date, mainCurrency: String?) throws -> BackupSummary? {
        // Read from a scratch copy, so the kept copy is never opened for writing, and a write-ahead-log file
        // doesn't need its shared-memory file to be opened. That includes reading its model: the metadata used
        // to be read from the kept copy itself, which failed with no error to show for it (DIME-IOS-2J).
        let fileManager = FileManager.default
        let scratch = fileManager.temporaryDirectory.appendingPathComponent("snapshot-\(UUID().uuidString).sqlite")
        let suffixes = ["", "-wal", "-shm"]
        defer {
            for suffix in suffixes {
                try? fileManager.removeItem(at: URL(fileURLWithPath: scratch.path + suffix))
            }
        }

        guard fileManager.fileExists(atPath: snapshotURL.path) else {
            throw StoreSnapshot.SnapshotError.missingFile
        }

        // An empty file holds nothing to recover. Left by a copy that never got written, it used to fail to read
        // at every update (NSCocoaErrorDomain 134000 with 0 KB, DIME-IOS-6G), so it's read as a copy with no transactions.
        if Self.isEmptyFile(snapshotURL), Self.isEmptyFile(URL(fileURLWithPath: snapshotURL.path + "-wal")) {
            return nil
        }

        for suffix in suffixes {
            let source = URL(fileURLWithPath: snapshotURL.path + suffix)
            if fileManager.fileExists(atPath: source.path) {
                try fileManager.copyItem(at: source, to: URL(fileURLWithPath: scratch.path + suffix))
            }
        }

        // Thrown as is, so a report says why the copy can't be read rather than only that no model matched.
        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(ofType: NSSQLiteStoreType, at: scratch)
        guard let model = StoreSnapshot.modelVersions().first(where: { $0.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) }) else {
            throw StoreSnapshot.SnapshotError.unknownSourceModel
        }

        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let store = try coordinator.addPersistentStore(
            ofType: NSSQLiteStoreType,
            configurationName: nil,
            at: scratch,
            options: [
                NSPersistentHistoryTrackingKey: true as NSNumber,
                NSMigratePersistentStoresAutomaticallyOption: false as NSNumber,
                NSInferMappingModelAutomaticallyOption: false as NSNumber
            ]
        )
        defer { try? coordinator.remove(store) }

        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator

        var read: Result<BackupFile, Error>?
        context.performAndWait {
            read = Result { try Self.backupFile(readingFrom: context, model: model, createdAt: date, mainCurrency: mainCurrency) }
        }

        guard let file = try read?.get(), !file.transactions.isEmpty else {
            return nil
        }

        return try write(file, transactionCount: file.transactions.count, at: date)
    }

    /// No file, or one with no bytes.
    private static func isEmptyFile(_ url: URL) -> Bool {
        (((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0) == 0
    }

    fileprivate func write(_ file: BackupFile, transactionCount: Int, at date: Date) throws -> BackupSummary {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("backup-\(Int(date.timeIntervalSince1970))-\(transactionCount).json")
        try JSONEncoder().encode(file).write(to: url, options: .atomic)
        prune()

        return BackupSummary(url: url, createdAt: Date(timeIntervalSince1970: TimeInterval(Int(date.timeIntervalSince1970))), transactionCount: transactionCount)
    }

    /// The records of a store opened with an earlier model version, whose entities are plain NSManagedObject and may
    /// lack attributes added since. Call on the context's queue.
    private static func backupFile(readingFrom context: NSManagedObjectContext, model: NSManagedObjectModel, createdAt date: Date, mainCurrency: String?) throws -> BackupFile {
        func all(_ entityName: String) throws -> [NSManagedObject] {
            guard model.entitiesByName[entityName] != nil else {
                return []
            }
            return try context.fetch(NSFetchRequest<NSManagedObject>(entityName: entityName))
        }

        // Matches Account.key and the category references write(from:) uses.
        func reference(_ object: NSManagedObject) -> String {
            object.snapshotUUID("id")?.uuidString ?? object.objectID.uriRepresentation().absoluteString
        }

        let categories = try all("Category")
        let transactions = try all("Transaction")
        let budgets = try all("Budget")
        let mainBudgets = try all("MainBudget")
        let templates = try all("TemplateTransaction")
        let accounts = try all("Account")
        let groups = try all("CategoryGroup")

        var file = BackupFile(
            createdAt: date,
            mainCurrency: mainCurrency?.uppercased(),
            categories: categories.map { (object: NSManagedObject) -> CategoryRecord in
                CategoryRecord(ref: reference(object), id: object.snapshotUUID("id"), name: object.snapshotString("name"), emoji: object.snapshotString("emoji"), colour: object.snapshotString("colour"), income: object.snapshotNumber("income")?.boolValue ?? false, order: object.snapshotNumber("order")?.int64Value ?? 0, dateCreated: object.snapshotDate("dateCreated"))
            },
            transactions: transactions.map { (object: NSManagedObject) -> TransactionRecord in
                TransactionRecord(id: object.snapshotUUID("id"), note: object.snapshotString("note"), amount: object.snapshotNumber("amount")?.doubleValue ?? 0, date: object.snapshotDate("date"), day: object.snapshotDate("day"), month: object.snapshotDate("month"), income: object.snapshotNumber("income")?.boolValue ?? false, onceRecurring: object.snapshotNumber("onceRecurring")?.boolValue ?? false, recurringType: object.snapshotNumber("recurringType")?.int16Value ?? 0, recurringCoefficient: object.snapshotNumber("recurringCoefficient")?.int16Value ?? 0, categoryRef: object.snapshotRelated("category").map(reference), currencyCode: object.snapshotString("currencyCode"), accountRef: object.snapshotRelated("account").map(reference), transferID: object.snapshotUUID("transferID"), splitID: object.snapshotUUID("splitID"), recurrenceEnd: object.snapshotDate("recurrenceEnd"), recurrenceDay: object.snapshotNumber("recurrenceDay").flatMap { $0.int16Value > 0 ? $0.int16Value : nil })
            },
            budgets: budgets.map { (object: NSManagedObject) -> BudgetRecord in
                BudgetRecord(id: object.snapshotUUID("id"), amount: object.snapshotNumber("amount")?.doubleValue ?? 0, dateCreated: object.snapshotDate("dateCreated"), green: object.snapshotNumber("green")?.boolValue ?? false, startDate: object.snapshotDate("startDate"), type: object.snapshotNumber("type")?.int16Value ?? 0, categoryRef: object.snapshotRelated("category").map(reference), rolloverEnabled: object.snapshotNumber("rolloverEnabled")?.boolValue, rolloverAnchor: object.snapshotDate("rolloverAnchor"), rolloverBalance: object.snapshotNumber("rolloverBalance")?.doubleValue, accountScope: object.snapshotString("accountScope"))
            },
            mainBudgets: mainBudgets.map { (object: NSManagedObject) -> MainBudgetRecord in
                MainBudgetRecord(amount: object.snapshotNumber("amount")?.doubleValue ?? 0, dateCreated: object.snapshotDate("dateCreated"), green: object.snapshotNumber("green")?.boolValue ?? false, startDate: object.snapshotDate("startDate"), type: object.snapshotNumber("type")?.int16Value ?? 0, rolloverEnabled: object.snapshotNumber("rolloverEnabled")?.boolValue, rolloverAnchor: object.snapshotDate("rolloverAnchor"), rolloverBalance: object.snapshotNumber("rolloverBalance")?.doubleValue, accountScope: object.snapshotString("accountScope"))
            },
            templates: templates.map { (object: NSManagedObject) -> TemplateRecord in
                TemplateRecord(id: object.snapshotUUID("id"), amount: object.snapshotNumber("amount")?.doubleValue ?? 0, income: object.snapshotNumber("income")?.boolValue ?? false, note: object.snapshotString("note"), order: object.snapshotNumber("order")?.int16Value ?? 0, recurringCoefficient: object.snapshotNumber("recurringCoefficient")?.int16Value ?? 0, recurringType: object.snapshotNumber("recurringType")?.int16Value ?? 0, categoryRef: object.snapshotRelated("category").map(reference), currencyCode: object.snapshotString("currencyCode"), accountRef: object.snapshotRelated("account").map(reference))
            },
            accounts: accounts.map { (object: NSManagedObject) -> AccountRecord in
                AccountRecord(ref: reference(object), id: object.snapshotUUID("id"), name: object.snapshotString("name"), order: object.snapshotNumber("order")?.int64Value ?? 0, dateCreated: object.snapshotDate("dateCreated"), symbol: object.snapshotString("symbol"), kind: object.snapshotNumber("kind")?.int16Value, targetAmount: object.snapshotNumber("targetAmount")?.doubleValue, targetDate: object.snapshotDate("targetDate"), repeatsMonthly: object.snapshotNumber("repeatsMonthly")?.boolValue, startingBalance: object.snapshotNumber("startingBalance")?.doubleValue, interestRate: object.snapshotNumber("interestRate")?.doubleValue, paymentAmount: object.snapshotNumber("paymentAmount")?.doubleValue, closedAt: object.snapshotDate("closedAt"), currencyCode: object.snapshotString("currencyCode"))
            },
            // Main's name and icon live in preferences, not in the store.
            mainAccountName: nil,
            mainAccountSymbol: nil
        )

        if !groups.isEmpty {
            var refsByID: [UUID: String] = [:]
            for category in categories {
                if let id = category.snapshotUUID("id") { refsByID[id] = reference(category) }
            }
            let memberIDs = Self.memberIDs(try all("GroupMembership").compactMap { (membership: NSManagedObject) -> CategoryGroups.Claim<NSManagedObjectID>? in
                guard let id = membership.snapshotUUID("categoryID"), let group = membership.snapshotRelated("group") else { return nil }
                return CategoryGroups.Claim(group: group.objectID, categoryID: id, dateAdded: membership.snapshotDate("dateAdded"), id: membership.snapshotUUID("id"))
            })
            file.groups = groups.map { (object: NSManagedObject) -> GroupRecord in
                let memberRefs = (memberIDs[object.objectID] ?? []).map { refsByID[$0] ?? $0.uuidString }
                let budget = object.snapshotRelated("budget").map { (budget: NSManagedObject) -> GroupBudgetRecord in
                    GroupBudgetRecord(id: budget.snapshotUUID("id"), amount: budget.snapshotNumber("amount")?.doubleValue ?? 0, dateCreated: budget.snapshotDate("dateCreated"), startDate: budget.snapshotDate("startDate"), type: budget.snapshotNumber("type")?.int16Value ?? 0, rolloverEnabled: budget.snapshotNumber("rolloverEnabled")?.boolValue ?? false, rolloverAnchor: budget.snapshotDate("rolloverAnchor"), rolloverBalance: budget.snapshotNumber("rolloverBalance")?.doubleValue ?? 0, accountScope: budget.snapshotString("accountScope"))
                }
                return GroupRecord(id: object.snapshotUUID("id"), name: object.snapshotString("name"), colour: object.snapshotString("colour"), income: object.snapshotNumber("income")?.boolValue ?? false, dateCreated: object.snapshotDate("dateCreated"), memberRefs: memberRefs, budget: budget)
            }
        }
        file.version = BackupFile.version(hasGroups: file.groups?.isEmpty == false, hasRepeatEnds: file.transactions.contains { $0.recurrenceEnd != nil })
        return file
    }
}

/// Values from a store opened with an earlier model version. Nil when that version doesn't have the property.
private extension NSManagedObject {
    func snapshotAttribute(_ key: String) -> Any? {
        guard entity.attributesByName[key] != nil else {
            return nil
        }
        return value(forKey: key)
    }

    func snapshotString(_ key: String) -> String? { snapshotAttribute(key) as? String }
    func snapshotDate(_ key: String) -> Date? { snapshotAttribute(key) as? Date }
    func snapshotUUID(_ key: String) -> UUID? { snapshotAttribute(key) as? UUID }
    func snapshotNumber(_ key: String) -> NSNumber? { snapshotAttribute(key) as? NSNumber }

    func snapshotRelated(_ key: String) -> NSManagedObject? {
        guard entity.relationshipsByName[key] != nil else {
            return nil
        }
        return value(forKey: key) as? NSManagedObject
    }
}

final class BackupManager: ObservableObject {
    struct SuggestedRestore: Identifiable {
        let backup: BackupSummary
        let currentTransactionCount: Int

        var id: URL { backup.url }
    }

    enum RestoreError: Error {
        case waitingForICloud
        case currencyChangeInProgress
        /// The fresh backup made before restoring couldn't be written, so nothing was restored.
        case backupFailed
    }

    static let shared = BackupManager(dataController: .shared)

    @Published private(set) var backups: [BackupSummary] = []
    @Published private(set) var isWorking = false
    private(set) var isRestoring = false
    @Published var suggestedRestore: SuggestedRestore?
    /// Off on the Mac: deletions are only counted on the device that made them, so entries deleted on an iPhone can
    /// look missing here, and an accepted offer would bring them back on every device.
    var offersRestores = true
    /// On for the Mac: a restore also waits until sync has brought everything in, see `RestoreReadiness`.
    var requiresFinishedSync = false
    /// The last automatic backup was skipped because the store holds far less than the newest backup.
    @Published private(set) var isAutomaticBackupPaused = false
    /// Transactions went missing and no backup on this device has them. The person is asked to contact support
    /// rather than delete the app.
    @Published var unrecoverableLoss: DataController.DetectedLoss?

    private static let backupInterval: TimeInterval = 20 * 60 * 60
    /// After a change, a backup is written when the app goes to the background, at most this often. The newest
    /// backup is then close to what the store held at the end of the last session, which is what a sync wipe at
    /// the next launch would take.
    private static let changedBackupInterval: TimeInterval = 60 * 60
    @Published private(set) var lastStorageFailure: Date?
    private static let storageFailureKey = DataController.ownKeyPrefix + "backupOutOfSpaceAt"
    private static let handledBackupKey = DataController.ownKeyPrefix + "handledRestoreSuggestion"
    /// File names of pre-migration copies already turned into backups.
    private static let importedSnapshotsKey = DataController.ownKeyPrefix + "backups.importedSnapshots"
    /// File names of the backups written from those copies.
    private static let copyBackupsKey = DataController.ownKeyPrefix + "backups.fromPreMigrationCopies"
    /// Failed reads of a copy, by file name, as "<build>:<count>". A copy that keeps failing is left alone for the
    /// rest of that build rather than read again at every launch; the next build tries it afresh.
    private static let snapshotFailuresKey = DataController.ownKeyPrefix + "backups.snapshotImportFailures"
    private static let snapshotAttemptsPerBuild = 3

    private let dataController: DataController
    private let store: BackupStore
    private let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")
    private let logger = Logger(subsystem: "com.rafaelsoh.dime", category: "Backups")
    private var observer: NSObjectProtocol?
    private var observers: [NSObjectProtocol] = []
    private var recordsObserver: AnyCancellable?
    /// Records changed here or by sync since the newest backup was started. Main thread.
    private var changedSinceBackup = false
    /// Copies kept before a migration are being turned into backups. Main thread.
    private var isReadingPreMigrationCopies = false
    /// A check for missing data waited for those copies. Main thread.
    private var checkWaitingForCopies = false
    /// Copies are waiting to be read because the iPhone was locked when the app started. Until they're read, the
    /// newest copy that's a backup may be an older update's, so it isn't compared with the store. Main thread.
    private var copiesWaitingForUnlock = false

    init(dataController: DataController, store: BackupStore = BackupStore(directory: BackupStore.defaultDirectory)) {
        self.dataController = dataController
        self.store = store
        lastStorageFailure = defaults?.object(forKey: Self.storageFailureKey) as? Date
    }

    private var isUsingTemporaryStore: Bool {
        dataController.container.persistentStoreCoordinator.persistentStores.first?.url?.path == "/dev/null"
    }

    func start() {
        guard observer == nil, !isUsingTemporaryStore else {
            return
        }

        refreshList()
        importPreMigrationSnapshots()

        observer = NotificationCenter.default.addObserver(forName: DataController.dataIsCurrentNotification, object: nil, queue: .main) { [weak self] _ in
            self?.checkForMissingData()
        }

        observers.append(NotificationCenter.default.addObserver(forName: DataController.transactionsDroppedNotification, object: nil, queue: .main) { [weak self] _ in
            self?.checkForMissingData()
        })

        observers.append(NotificationCenter.default.addObserver(forName: DataController.extensionWritesMergedNotification, object: nil, queue: .main) { [weak self] _ in
            self?.changedSinceBackup = true
        })

        #if os(iOS)
        // Started in the background while locked, the copies couldn't be read; this launch can still read them.
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.copiesWaitingForUnlock, !self.isReadingPreMigrationCopies else {
                return
            }
            self.importPreMigrationSnapshots()
        })
        #endif

        recordsObserver = NSManagedObjectContext.recordsDidSave.sink { [weak self] _ in
            self?.changedSinceBackup = true
        }

        if dataController.isDataCurrentWithICloud {
            checkForMissingData()
        }
    }

    func refreshList() {
        backups = store.list()
    }

    // The newest backup that a later deliberate bulk delete (a category, Erase All) hasn't superseded.
    private func referenceBackup(in backups: [BackupSummary]) -> BackupSummary? {
        guard let latest = backups.first else {
            return nil
        }

        if let deletion = defaults?.object(forKey: DataController.lastBulkDeletionKey) as? Date, deletion > latest.createdAt {
            return nil
        }

        if defaults?.string(forKey: Self.handledBackupKey) == latest.url.lastPathComponent {
            return nil
        }

        return latest
    }

    // Only called once the store is current with iCloud, so anything missing now is missing from iCloud too, or
    // when the store itself saw transactions go.
    func checkForMissingData() {
        guard offersRestores else {
            return
        }

        guard suggestedRestore == nil, !isWorking else {
            return
        }

        // On the launch that migrates, the copy just kept isn't a backup yet, so the newest copy and the newest
        // backup are still the previous update's, and what the person deleted since read as missing: a store of 12
        // that had just been copied was compared with an older copy of 43 (DIME-IOS-6A on 3.2.2). The check runs
        // once the copies have been read.
        guard !isReadingPreMigrationCopies else {
            checkWaitingForCopies = true
            return
        }

        // A count that fails isn't evidence of loss, and isn't grounds to offer a restore.
        guard let currentCount = dataController.readableTransactionCount() else {
            return
        }

        let backups = store.list()

        if let backup = referenceBackup(in: backups) {
            // What the person deleted on this device since the backup isn't missing (DIME-IOS-G).
            let deletedSinceBackup = defaults?.integer(forKey: DataController.deletedSinceBackupKey) ?? 0

            if BackupStore.looksLikeDataLoss(currentTransactionCount: currentCount + deletedSinceBackup, backupTransactionCount: backup.transactionCount) {
                DataIntegrityLog.captureOnce(
                    key: "below-backup",
                    message: "Transaction count is far below the newest backup",
                    numbers: [
                        "transactions": currentCount,
                        "backupTransactions": backup.transactionCount,
                        "deletedSinceBackup": deletedSinceBackup
                    ],
                    flags: ["cloudKit": dataController.isCloudKitSyncEnabled]
                )
                suggestedRestore = SuggestedRestore(backup: backup, currentTransactionCount: currentCount)
                return
            }
        }

        offerFullestBackupForDetectedLoss(currentCount: currentCount, backups: backups)

        if suggestedRestore == nil, unrecoverableLoss == nil {
            offerPreMigrationCopy(currentCount: currentCount, backups: backups)
        }
    }

    /// The copy kept before the latest update has far more transactions than the store. DIME-IOS-2G: on the first
    /// launch of 3.1 (8), CloudKit setup with no iCloud account emptied stores of 920 and 179 transactions seconds
    /// after their copies were made. A backup written after such a loss is newer and small, so the newest backup
    /// alone never shows it.
    ///
    /// Only the newest copy counts. The fullest of every copy ever kept compared today's store with one from
    /// updates ago, and what the person deleted since was read as missing: on 3.2, devices whose 3.2 copy matched
    /// their store (28 of 28) were told it was far below a 2.x copy of 2,010 (DIME-IOS-6A).
    private func offerPreMigrationCopy(currentCount: Int, backups: [BackupSummary]) {
        // The copy this update kept isn't a backup yet, and the one that is predates it (DIME-IOS-6A on 3.2.2).
        guard !copiesWaitingForUnlock else {
            return
        }

        let fromCopies = Set(defaults?.stringArray(forKey: Self.copyBackupsKey) ?? [])
        let readCopies = Set(defaults?.stringArray(forKey: Self.importedSnapshotsKey) ?? [])
        let handled = defaults?.string(forKey: Self.handledBackupKey)
        let lastBulkDeletion = defaults?.object(forKey: DataController.lastBulkDeletionKey) as? Date

        guard let copy = Self.newestPreMigrationCopy(in: backups, fromCopies: fromCopies, readCopies: readCopies),
              copy.url.lastPathComponent != handled,
              !(lastBulkDeletion.map { $0 > copy.createdAt } ?? false)
        else {
            return
        }

        // What the person deleted on this device since the copy isn't missing. The counter started with 3.2.1, so
        // when the copy is also the newest backup, the deletes since that backup are a floor.
        var deletedSinceCopy = defaults?.integer(forKey: DataController.deletedSinceCopyKey) ?? 0
        if copy == backups.first {
            deletedSinceCopy = max(deletedSinceCopy, defaults?.integer(forKey: DataController.deletedSinceBackupKey) ?? 0)
        }

        guard BackupStore.looksLikeDataLoss(currentTransactionCount: currentCount + deletedSinceCopy, backupTransactionCount: copy.transactionCount) else {
            return
        }

        DataIntegrityLog.captureOnce(
            key: "below-pre-migration-copy",
            message: "Transaction count is far below the copy kept before an update",
            numbers: ["transactions": currentCount, "copyTransactions": copy.transactionCount, "backups": backups.count, "deletedSinceCopy": deletedSinceCopy],
            flags: ["cloudKit": dataController.isCloudKitSyncEnabled]
        )
        suggestedRestore = SuggestedRestore(backup: copy, currentTransactionCount: currentCount)
    }

    /// The backup made from the copy kept before the latest update, when there is one. `fromCopies` names every
    /// backup written from a copy (backup-<seconds>-<count>.json) and `readCopies` every copy read
    /// (Main-<seconds>.sqlite). Neither list is ever shortened.
    ///
    /// Nil when the latest copy left no backup, because it had no transactions or its backup was pruned. The newest
    /// one still on disk is then an earlier update's, and the deletes counted since the latest copy don't explain
    /// what went before it. Stores that were already empty when migrated were compared with such a copy, and so was
    /// one whose latest copy's backup had been pruned while an earlier, fuller one was kept (DIME-IOS-6A).
    static func newestPreMigrationCopy(in backups: [BackupSummary], fromCopies: Set<String>, readCopies: Set<String> = []) -> BackupSummary? {
        let latest = fromCopies.union(readCopies).compactMap { name -> TimeInterval? in
            let parts = (name as NSString).deletingPathExtension.split(separator: "-")
            return parts.count > 1 ? TimeInterval(parts[1]) : nil
        }.max() ?? -.infinity

        return backups
            .filter { $0.createdAt.timeIntervalSince1970 >= latest && fromCopies.contains($0.url.lastPathComponent) }
            .max { $0.createdAt < $1.createdAt }
    }

    /// The store saw transactions go (at load, in a sync, or while not synced) and the newest backup doesn't cover
    /// them, as when the newest was written after the loss. The fullest backup with clearly more is offered instead;
    /// when there's none, the person is told so and asked to contact support rather than delete the app.
    private func offerFullestBackupForDetectedLoss(currentCount: Int, backups: [BackupSummary]) {
        guard let loss = dataController.detectedLoss, unrecoverableLoss == nil else {
            return
        }

        // Back since the drop was seen, for one by an import.
        guard BackupStore.looksLikeDataLoss(currentTransactionCount: currentCount, backupTransactionCount: loss.before) else {
            dataController.acknowledgeDetectedLoss()
            return
        }

        let handled = defaults?.string(forKey: Self.handledBackupKey)
        let lastBulkDeletion = defaults?.object(forKey: DataController.lastBulkDeletionKey) as? Date
        let candidates = backups.filter { backup in
            // One older than a deliberate bulk delete would bring back what the person removed.
            backup.url.lastPathComponent != handled && !(lastBulkDeletion.map { $0 > backup.createdAt } ?? false)
        }

        if let fullest = candidates.max(by: { $0.transactionCount < $1.transactionCount }),
           BackupStore.looksLikeDataLoss(currentTransactionCount: currentCount, backupTransactionCount: fullest.transactionCount) {
            DataIntegrityLog.captureOnce(
                key: "below-fullest-backup",
                message: "Transactions went missing; offering the fullest backup",
                numbers: ["transactions": currentCount, "backupTransactions": fullest.transactionCount, "before": loss.before, "backups": backups.count],
                tokens: ["source": loss.source]
            )
            suggestedRestore = SuggestedRestore(backup: fullest, currentTransactionCount: currentCount)
            return
        }

        DataIntegrityLog.captureOnce(
            key: "loss-without-backup",
            message: "Transactions went missing and no backup on this device has them",
            numbers: ["transactions": currentCount, "before": loss.before, "after": loss.after, "backups": backups.count],
            flags: ["cloudKit": dataController.isCloudKitSyncEnabled],
            tokens: ["source": loss.source]
        )
        unrecoverableLoss = loss
    }

    /// The person has read that nothing on this device can bring the entries back.
    func acknowledgeUnrecoverableLoss() {
        unrecoverableLoss = nil
        dataController.acknowledgeDetectedLoss()
    }

    /// Turns copies of the store kept before a migration into backups, once each, so what a 2.1.3 store held can
    /// be offered and restored like any backup.
    private func importPreMigrationSnapshots() {
        guard let storeURL = dataController.container.persistentStoreDescriptions.first?.url, storeURL.path != "/dev/null" else {
            return
        }

        let imported = Set(defaults?.stringArray(forKey: Self.importedSnapshotsKey) ?? [])
        let build = Self.currentBuild
        let failures = defaults?.dictionary(forKey: Self.snapshotFailuresKey) as? [String: String] ?? [:]
        let pending = StoreSnapshot.list(in: StoreSnapshot.directory(forStoreAt: storeURL)).filter {
            !imported.contains($0.lastPathComponent)
                && Self.failedAttempts(failures[$0.lastPathComponent], build: build) < Self.snapshotAttemptsPerBuild
        }

        guard !pending.isEmpty else {
            copiesWaitingForUnlock = false
            return
        }

        #if os(iOS)
        // Launched in the background while the iPhone is locked (a sync push, say), the copies can't be read.
        // That isn't a failure: they're read once the iPhone is unlocked, and the copy check waits until then.
        guard UIApplication.shared.isProtectedDataAvailable else {
            if !copiesWaitingForUnlock {
                copiesWaitingForUnlock = true
                DataIntegrityLog.breadcrumb("pre-migration copies wait for unlock", numbers: ["copies": pending.count])
            }
            return
        }
        #endif

        copiesWaitingForUnlock = false

        let mainCurrency = defaults?.string(forKey: "currency")
        isReadingPreMigrationCopies = true

        DispatchQueue.global(qos: .utility).async { [store] in
            var done: [String] = []
            var failed: [String] = []
            var written: [BackupSummary] = []

            for snapshot in pending {
                autoreleasepool {
                    do {
                        if let backup = try store.writeBackup(fromSnapshotAt: snapshot, createdAt: Self.creationDate(ofSnapshot: snapshot), mainCurrency: mainCurrency) {
                            written.append(backup)
                        }
                        done.append(snapshot.lastPathComponent)
                    } catch {
                        failed.append(snapshot.lastPathComponent)
                        // Tried again at the next launch, a few times per build; reported once per version.
                        let wal = URL(fileURLWithPath: snapshot.path + "-wal")
                        DataIntegrityLog.captureOnce(
                            key: "snapshot-import-failed",
                            message: "Reading a pre-migration copy failed",
                            numbers: [
                                "kilobytes": Self.fileSize(of: snapshot) / 1024,
                                "walKilobytes": Self.fileSize(of: wal) / 1024,
                                "copies": pending.count,
                                "modelVersions": StoreSnapshot.modelVersions().count
                            ],
                            chainOf: error
                        )
                    }
                }
            }

            DispatchQueue.main.async {
                var failures = self.defaults?.dictionary(forKey: Self.snapshotFailuresKey) as? [String: String] ?? [:]
                for name in failed {
                    failures[name] = "\(build):\(Self.failedAttempts(failures[name], build: build) + 1)"
                }
                for name in done {
                    failures[name] = nil
                }
                self.defaults?.set(failures, forKey: Self.snapshotFailuresKey)
                self.defaults?.set(Array(imported.union(done)), forKey: Self.importedSnapshotsKey)
                let copyBackups = Set(self.defaults?.stringArray(forKey: Self.copyBackupsKey) ?? []).union(written.map(\.url.lastPathComponent))
                self.defaults?.set(Array(copyBackups), forKey: Self.copyBackupsKey)
                DataIntegrityLog.breadcrumb(
                    "pre-migration copies read",
                    numbers: ["copies": pending.count, "backups": written.count, "mostTransactions": written.map(\.transactionCount).max() ?? 0],
                    persist: true
                )
                self.refreshList()
                self.isReadingPreMigrationCopies = false
                let checkWaited = self.checkWaitingForCopies
                self.checkWaitingForCopies = false

                if checkWaited || !written.isEmpty, self.dataController.isDataCurrentWithICloud || self.dataController.detectedLoss != nil {
                    self.checkForMissingData()
                }
            }
        }
    }

    private static var currentBuild: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?")+\(info?["CFBundleVersion"] as? String ?? "?")"
    }

    /// Failed reads recorded in `build`, from an entry written as "<build>:<count>". An entry from another build counts as none.
    static func failedAttempts(_ entry: String?, build: String) -> Int {
        guard let entry, let separator = entry.lastIndex(of: ":"), entry[..<separator] == build else {
            return 0
        }

        return Int(entry[entry.index(after: separator)...]) ?? 0
    }

    private static func fileSize(of url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    /// From the copy's name, Main-<seconds>.sqlite, or else the file's creation date.
    private static func creationDate(ofSnapshot url: URL) -> Date {
        let name = url.deletingPathExtension().lastPathComponent

        if name.hasPrefix("Main-"), let seconds = TimeInterval(name.dropFirst("Main-".count)) {
            return Date(timeIntervalSince1970: seconds)
        }

        return (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
    }

    func dismissSuggestion(_ suggestion: SuggestedRestore) {
        defaults?.set(suggestion.backup.url.lastPathComponent, forKey: Self.handledBackupKey)
        suggestedRestore = nil
        // The person chose; the same drop isn't raised again this launch.
        dataController.acknowledgeDetectedLoss()
    }

    /// A watch request can wake the phone without ever opening a scene. In that case
    /// ContentView won't subscribe to the save or get a transition to the background.
    func didSaveInBackground() {
        changedSinceBackup = true
        guard !isReadingPreMigrationCopies, suggestedRestore == nil, unrecoverableLoss == nil,
              dataController.detectedLoss == nil else { return }
        backUpIfNeeded()
    }

    func backUpIfNeeded() {
        if let lastStorageFailure, (0..<Self.changedBackupInterval).contains(Date.now.timeIntervalSince(lastStorageFailure)) {
            return
        }

        if lastStorageFailure == nil, let latest = store.list().first {
            let age = Date.now.timeIntervalSince(latest.createdAt)
            let due = age >= Self.backupInterval || (changedSinceBackup && age >= Self.changedBackupInterval)

            guard due else {
                return
            }
        }

        backUp(automatic: true)
    }

    func backUpNow(completion: ((Bool) -> Void)? = nil) {
        backUp(automatic: false, completion: completion)
    }

    /// Restores `backup` after writing a fresh backup of what's here now. Restores nothing if that can't be written.
    func backUpThenRestore(_ backup: BackupSummary, completion: @escaping (Result<RestoreResult, Error>) -> Void) {
        // `restore` checks this too; first here, so a restore that can't happen doesn't push out a recent backup.
        if let blocker = restoreBlocker {
            completion(.failure(blocker))
            return
        }

        // Read before anything is written, so nothing that prunes meanwhile can take it away.
        let contents: Data
        do {
            contents = try Data(contentsOf: backup.url)
        } catch {
            completion(.failure(error))
            return
        }

        backUp(automatic: false, keeping: backup.url) { succeeded in
            guard succeeded else {
                completion(.failure(RestoreError.backupFailed))
                return
            }
            self.restore(backup, contents: contents, completion: completion)
        }
    }

    /// Why a restore can't start now. Main thread.
    private var restoreBlocker: RestoreError? {
        // Restoring before iCloud has caught up would re-add items that are about to be downloaded again.
        guard dataController.isDataCurrentWithICloud, hasEverythingFromICloud else {
            return .waitingForICloud
        }

        // Rows restored mid-change could miss it and be read in the wrong currency.
        guard defaults?.data(forKey: MainCurrencyChangeManager.pendingPlanKey) == nil else {
            return .currencyChangeInProgress
        }

        return nil
    }

    private var hasEverythingFromICloud: Bool {
        !requiresFinishedSync
            || restoreReadiness.answer != .waiting
    }

    private var restoreReadiness: RestoreReadiness {
        dataController.syncStatus.restoreReadiness(isGateOpen: dataController.isDataCurrentWithICloud)
    }

    /// Whether what a restore adds now could arrive a second time once sync is on again. Asked before confirming.
    var restoreMayDuplicate: Bool {
        restoreReadiness.answer == .mayDuplicate
    }

    /// What restoring `backup` would add, without adding it. Main thread.
    func previewRestore(_ backup: BackupSummary, completion: @escaping (Result<RestoreResult, Error>) -> Void) {
        if let blocker = restoreBlocker {
            completion(.failure(blocker))
            return
        }

        isWorking = true
        // Never saved, so nothing it inserts reaches the store.
        let context = dataController.container.newBackgroundContext()

        context.perform { [store] in
            let result = Result { try store.restore(backup, into: context) }
            context.rollback()

            DispatchQueue.main.async {
                self.isWorking = false
                completion(result)
            }
        }
    }

    private func backUp(automatic: Bool, isRetry: Bool = false, keeping: URL? = nil, completion: ((Bool) -> Void)? = nil) {
        guard !isUsingTemporaryStore, !isWorking else {
            completion?(false)
            return
        }

        isWorking = true
        // Changes saved while this one is written are picked up by the next.
        changedSinceBackup = false
        let reference = referenceBackup(in: store.list())
        let deletedSinceBackup = defaults?.integer(forKey: DataController.deletedSinceBackupKey) ?? 0
        let finishBackgroundTask = beginBackgroundTask()

        dataController.container.performBackgroundTask { [store, logger] context in
            var succeeded = false
            var failed = false
            var outOfSpace = false
            var retryLater = false
            var paused = false

            do {
                let transactionRequest: NSFetchRequest<Transaction> = Transaction.fetchRequest()
                let categoryRequest: NSFetchRequest<Category> = Category.fetchRequest()
                let transactionCount = try context.count(for: transactionRequest)
                let isEmpty = try transactionCount == 0 && context.count(for: categoryRequest) == 0
                // Never let a wiped or shrunken store push good backups out of the rotation.
                let looksLost = reference.map {
                    BackupStore.looksLikeDataLoss(currentTransactionCount: transactionCount + deletedSinceBackup, backupTransactionCount: $0.transactionCount)
                } ?? false

                if !automatic || (!isEmpty && !looksLost) {
                    let summary = try store.write(from: context, keeping: keeping)
                    succeeded = true
                    DataIntegrityLog.breadcrumb(
                        "backup written",
                        numbers: ["transactions": summary.transactionCount],
                        flags: ["automatic": automatic]
                    )
                } else {
                    paused = looksLost
                    DataIntegrityLog.breadcrumb(
                        "backup skipped",
                        numbers: ["transactions": transactionCount],
                        flags: ["automatic": automatic, "empty": isEmpty, "looksLost": looksLost]
                    )
                }
            } catch {
                failed = true
                let nsError = error as NSError
                logger.error("Backing up failed: \(nsError.domain, privacy: .public) \(nsError.code, privacy: .public)")
                outOfSpace = DataIntegrityLog.isOutOfSpace(error)
                if outOfSpace {
                    DataIntegrityLog.breadcrumb("backup failed: device storage full", flags: ["automatic": automatic])
                } else if automatic, !isRetry, DataIntegrityLog.isTransientReadFailure(error) {
                    // The file can be unreadable for a few seconds as a Mac wakes (DIME-IOS-91). Tried once more
                    // shortly, and reported only if that fails too.
                    retryLater = true
                    DataIntegrityLog.breadcrumb("backup waits for a readable store", flags: ["automatic": automatic])
                } else {
                    DataIntegrityLog.capture(error, message: "Backup failed", flags: ["automatic": automatic])
                }
            }

            DispatchQueue.main.async {
                if succeeded {
                    // The new backup already leaves out what was deleted before it.
                    self.defaults?.set(0, forKey: DataController.deletedSinceBackupKey)
                }

                if succeeded || failed {
                    let failureDate: Date? = outOfSpace ? .now : nil
                    self.lastStorageFailure = failureDate
                    self.defaults?.set(failureDate, forKey: Self.storageFailureKey)
                }

                if failed {
                    self.changedSinceBackup = true
                }

                if !failed {
                    self.isAutomaticBackupPaused = paused
                }

                self.isWorking = false
                self.refreshList()
                finishBackgroundTask()
                completion?(succeeded)

                if retryLater {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                        self.backUp(automatic: true, isRetry: true)
                    }
                }
            }
        }
    }

    /// `contents` is the backup's file when it's already been read.
    func restore(_ backup: BackupSummary, contents: Data? = nil, completion: @escaping (Result<RestoreResult, Error>) -> Void) {
        if let blocker = restoreBlocker {
            DataIntegrityLog.breadcrumb(
                "restore skipped",
                numbers: ["backupTransactions": backup.transactionCount],
                tokens: ["reason": blocker == .waitingForICloud ? "waitingForICloud" : "currencyChange"]
            )
            completion(.failure(blocker))
            return
        }

        DataIntegrityLog.breadcrumb(
            "restore started",
            numbers: ["backupTransactions": backup.transactionCount]
        )
        isWorking = true
        isRestoring = true
        let generation = dataController.syncStatus.incomingGeneration
        let context = dataController.container.newBackgroundContext()
        context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy

        context.perform { [store] in
            let result = Result {
                let restored = try store.restore(contents: contents ?? Data(contentsOf: backup.url), into: context)

                if context.hasChanges {
                    // An import that began meanwhile may have brought in rows this didn't see. Nothing waits on this
                    // context, so asking the main thread can't deadlock.
                    let isUnchanged = DispatchQueue.main.sync {
                        !self.requiresFinishedSync
                            || (self.dataController.syncStatus.incomingGeneration == generation && self.hasEverythingFromICloud)
                    }
                    guard isUnchanged else {
                        throw RestoreError.waitingForICloud
                    }

                    try context.save()
                }

                return restored
            }

            DispatchQueue.main.async {
                self.isRestoring = false
                self.isWorking = false

                switch result {
                case let .success(restored):
                    self.defaults?.set(backup.url.lastPathComponent, forKey: Self.handledBackupKey)
                    self.suggestedRestore = nil
                    self.unrecoverableLoss = nil
                    self.dataController.acknowledgeDetectedLoss()

                    // Restored records exist only here until they're exported, like any other change.
                    if restored.total > 0 {
                        self.dataController.syncStatus.noteLocalChange()
                    }

                    // Like everything else a restore adds, Main's name and icon only fill in what's missing.
                    if let name = restored.mainAccountName, self.defaults?.string(forKey: MainAccount.nameKey) == nil {
                        self.dataController.renameAccount(.main, to: name)
                    }

                    if let symbol = restored.mainAccountSymbol, self.defaults?.string(forKey: MainAccount.symbolKey) == nil {
                        self.dataController.setMainAccountSymbol(symbol)
                    }

                    WidgetReloader.reloadAll()
                    DataIntegrityLog.breadcrumb(
                        "restore finished",
                        numbers: [
                            "transactions": restored.transactions,
                            "categories": restored.categories,
                            "budgets": restored.budgets,
                            "templates": restored.templates,
                            "accounts": restored.accounts,
                            "groups": restored.groups,
                            "relinked": restored.relinked,
                            "backupTransactions": backup.transactionCount
                        ]
                    )
                case .failure(RestoreError.waitingForICloud):
                    DataIntegrityLog.breadcrumb(
                        "restore stopped",
                        numbers: ["backupTransactions": backup.transactionCount],
                        tokens: ["reason": "importStarted"]
                    )
                case let .failure(error):
                    DataIntegrityLog.capture(
                        error,
                        message: "Restore failed",
                        numbers: ["backupTransactions": backup.transactionCount]
                    )
                }

                completion(result)
            }
        }
    }

    private func beginBackgroundTask() -> () -> Void {
        #if os(iOS)
        var identifier = UIBackgroundTaskIdentifier.invalid
        identifier = UIApplication.shared.beginBackgroundTask(withName: "Dime backup") {
            UIApplication.shared.endBackgroundTask(identifier)
            identifier = .invalid
        }

        return {
            guard identifier != .invalid else {
                return
            }

            UIApplication.shared.endBackgroundTask(identifier)
            identifier = .invalid
        }
        #else
        return {}
        #endif
    }
}
