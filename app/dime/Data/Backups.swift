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
    /// Transactions and templates still in the store that had lost their account, put back in it.
    var relinked = 0
    /// Main's name and icon in the backup. Main has no object to restore, so the manager adopts them
    /// where this device hasn't set its own.
    var mainAccountName: String?
    var mainAccountSymbol: String?

    var total: Int { transactions + categories + budgets + templates + accounts + relinked }
}

private struct BackupFile: Codable {
    // 2 added Transaction.currencyCode. 3 added accounts, transfers and budget account scopes.
    static let currentVersion = 3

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
}

private struct AccountRecord: Codable {
    var ref: String
    var id: UUID?
    var name: String?
    var order: Int64
    var dateCreated: Date?
    /// Missing from backups made before accounts had icons; those guess one from their name.
    var symbol: String?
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
    func write(from context: NSManagedObjectContext, at date: Date = .now, mainCurrency: String? = UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.string(forKey: "currency")) throws -> BackupSummary {
        let categories: [Category] = try context.fetch(Category.fetchRequest())
        let transactionRequest: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        transactionRequest.relationshipKeyPathsForPrefetching = ["category"]
        let transactions = try context.fetch(transactionRequest)
        let budgets: [Budget] = try context.fetch(Budget.fetchRequest())
        let mainBudgets: [MainBudget] = try context.fetch(MainBudget.fetchRequest())
        let templates: [TemplateTransaction] = try context.fetch(TemplateTransaction.fetchRequest())
        let accounts: [Account] = try context.fetch(Account.fetchRequest())

        let file = BackupFile(
            createdAt: date,
            mainCurrency: mainCurrency?.uppercased(),
            categories: categories.map {
                CategoryRecord(ref: Self.reference(for: $0), id: $0.id, name: $0.name, emoji: $0.emoji, colour: $0.colour, income: $0.income, order: $0.order, dateCreated: $0.dateCreated)
            },
            transactions: transactions.map {
                TransactionRecord(id: $0.id, note: $0.note, amount: $0.amount, date: $0.date, day: $0.day, month: $0.month, income: $0.income, onceRecurring: $0.onceRecurring, recurringType: $0.recurringType, recurringCoefficient: $0.recurringCoefficient, categoryRef: $0.category.map(Self.reference(for:)), currencyCode: $0.currencyCode, accountRef: $0.account?.key, transferID: $0.transferID)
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
                AccountRecord(ref: $0.key, id: $0.id, name: $0.name, order: $0.order, dateCreated: $0.dateCreated, symbol: $0.symbol)
            },
            mainAccountName: UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.string(forKey: MainAccount.nameKey),
            mainAccountSymbol: UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.string(forKey: MainAccount.symbolKey)
        )

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("backup-\(Int(date.timeIntervalSince1970))-\(transactions.count).json")
        try JSONEncoder().encode(file).write(to: url, options: .atomic)
        prune()

        return BackupSummary(url: url, createdAt: Date(timeIntervalSince1970: TimeInterval(Int(date.timeIntervalSince1970))), transactionCount: transactions.count)
    }

    private func prune() {
        let backups = list()
        let kept = Self.retained(backups)

        for backup in backups where !kept.contains(backup.url) {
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
    func restore(_ backup: BackupSummary, into context: NSManagedObjectContext) throws -> RestoreResult {
        let file = try JSONDecoder().decode(BackupFile.self, from: Data(contentsOf: backup.url))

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
        let backupIDs = Set(file.transactions.compactMap(\.id))
        var remainingLegacyMatches = existingTransactions.reduce(into: [String: Int]()) { counts, transaction in
            // An identified backup row already claims its match. It cannot also stand in for an older row.
            if let id = transaction.id, backupIDs.contains(id) { return }
            let key = TransactionRecord.contentKey(date: transaction.date, amount: transaction.amount, note: transaction.note, income: transaction.income)
            counts[key, default: 0] += 1
        }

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
                let key = TransactionRecord.contentKey(date: record.date, amount: record.amount, note: record.note, income: record.income)
                if remainingLegacyMatches[key, default: 0] > 0 {
                    remainingLegacyMatches[key, default: 0] -= 1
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
            transaction.category = record.categoryRef.flatMap { categoriesByRef[$0] }
            transaction.account = record.accountRef.flatMap { accountsByRef[$0] }
            transaction.transferID = record.transferID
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

        return result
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
    }

    static let shared: BackupManager = {
        let dataController = DataController.shared
        let directory = dataController.usesLocalFirstPreview
            ? NSPersistentContainer.defaultDirectoryURL().appendingPathComponent("LocalFirstPreview/Backups", isDirectory: true)
            : BackupStore.defaultDirectory
        return BackupManager(dataController: dataController, store: BackupStore(directory: directory))
    }()

    @Published private(set) var backups: [BackupSummary] = []
    @Published private(set) var isWorking = false
    @Published var suggestedRestore: SuggestedRestore?

    private static let backupInterval: TimeInterval = 20 * 60 * 60
    /// After a change, a backup is written when the app goes to the background, at most this often. The newest
    /// backup is then close to what the store held at the end of the last session, which is what a sync wipe at
    /// the next launch would take.
    private static let changedBackupInterval: TimeInterval = 60 * 60
    @Published private(set) var lastStorageFailure: Date?
    private static let storageFailureKey = "backupOutOfSpaceAt"
    private static let handledBackupKey = "handledRestoreSuggestion"

    private let dataController: DataController
    private let store: BackupStore
    private let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")
    private let logger = Logger(subsystem: "com.rafaelsoh.dime", category: "Backups")
    private var observer: NSObjectProtocol?
    private var observers: [NSObjectProtocol] = []
    private var recordsObserver: AnyCancellable?
    /// Records changed here or by sync since the newest backup was started. Main thread.
    private var changedSinceBackup = false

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

        observer = NotificationCenter.default.addObserver(forName: DataController.dataIsCurrentNotification, object: nil, queue: .main) { [weak self] _ in
            self?.checkForMissingData()
        }

        observers.append(NotificationCenter.default.addObserver(forName: DataController.transactionsDroppedNotification, object: nil, queue: .main) { [weak self] _ in
            self?.checkForMissingData()
        })

        observers.append(NotificationCenter.default.addObserver(forName: DataController.extensionWritesMergedNotification, object: nil, queue: .main) { [weak self] _ in
            self?.changedSinceBackup = true
        })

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

    // Only called once the store is current with iCloud, so anything missing now is missing from iCloud too.
    func checkForMissingData() {
        guard suggestedRestore == nil, !isWorking, let backup = referenceBackup(in: store.list()) else {
            return
        }

        // A count that fails isn't evidence of loss, and isn't grounds to offer a restore.
        guard let currentCount = dataController.readableTransactionCount() else {
            return
        }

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
        }
    }

    func dismissSuggestion(_ suggestion: SuggestedRestore) {
        defaults?.set(suggestion.backup.url.lastPathComponent, forKey: Self.handledBackupKey)
        suggestedRestore = nil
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

    private func backUp(automatic: Bool, completion: ((Bool) -> Void)? = nil) {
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
                    let summary = try store.write(from: context)
                    succeeded = true
                    DataIntegrityLog.breadcrumb(
                        "backup written",
                        numbers: ["transactions": summary.transactionCount],
                        flags: ["automatic": automatic]
                    )
                } else {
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

                self.isWorking = false
                self.refreshList()
                finishBackgroundTask()
                completion?(succeeded)
            }
        }
    }

    func restore(_ backup: BackupSummary, completion: @escaping (Result<RestoreResult, Error>) -> Void) {
        // Restoring before iCloud has caught up would re-add items that are about to be downloaded again.
        guard dataController.isDataCurrentWithICloud else {
            DataIntegrityLog.breadcrumb(
                "restore skipped",
                numbers: ["backupTransactions": backup.transactionCount],
                tokens: ["reason": "waitingForICloud"]
            )
            completion(.failure(RestoreError.waitingForICloud))
            return
        }

        // Rows restored mid-change could miss it and be read in the wrong currency.
        guard defaults?.data(forKey: MainCurrencyChangeManager.pendingPlanKey) == nil else {
            DataIntegrityLog.breadcrumb(
                "restore skipped",
                numbers: ["backupTransactions": backup.transactionCount],
                tokens: ["reason": "currencyChange"]
            )
            completion(.failure(RestoreError.currencyChangeInProgress))
            return
        }

        DataIntegrityLog.breadcrumb(
            "restore started",
            numbers: ["backupTransactions": backup.transactionCount]
        )
        isWorking = true
        let context = dataController.container.newBackgroundContext()
        context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy

        context.perform { [store] in
            let result = Result {
                let restored = try store.restore(backup, into: context)

                if context.hasChanges {
                    try context.save()
                }

                return restored
            }

            DispatchQueue.main.async {
                self.isWorking = false

                switch result {
                case let .success(restored):
                    self.defaults?.set(backup.url.lastPathComponent, forKey: Self.handledBackupKey)
                    self.suggestedRestore = nil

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

                    WidgetCenter.shared.reloadAllTimelines()
                    DataIntegrityLog.breadcrumb(
                        "restore finished",
                        numbers: [
                            "transactions": restored.transactions,
                            "categories": restored.categories,
                            "budgets": restored.budgets,
                            "templates": restored.templates,
                            "accounts": restored.accounts,
                            "relinked": restored.relinked,
                            "backupTransactions": backup.transactionCount
                        ]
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
