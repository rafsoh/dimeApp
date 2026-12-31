//
//  StoreMigrationTests.swift
//  dimeTests
//

import CoreData
@testable import dime
import XCTest

final class StoreMigrationTests: XCTestCase {
    private struct TransactionValues: Equatable {
        var amount: Double?
        var note: String?
        var date: Date?
        var day: Date?
        var month: Date?
        var recurringType: Int16?
        var categoryName: String?
        var income: Bool?
        var onceRecurring: Bool?
        var recurringCoefficient: Int16?
        var currencyCode: String?
    }

    private var directory: URL!

    private var currentModel: NSManagedObjectModel {
        DataController.shared.container.managedObjectModel
    }

    private var earlierModels: [NSManagedObjectModel] {
        StoreSnapshot.modelVersions().filter { $0.entityVersionHashesByName != currentModel.entityVersionHashesByName }
    }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testRecordCountsReadsTheStoreWithoutMigratingIt() throws {
        let model = try XCTUnwrap(earlierModels.first)
        let storeURL = directory.appendingPathComponent("counts.sqlite")
        _ = try writeFixture(to: storeURL, model: model)

        let counts = try XCTUnwrap(StoreSnapshot.recordCounts(storeAt: storeURL, model: model))

        XCTAssertEqual(counts["categories"], 3)
        XCTAssertGreaterThan(counts["transactions"] ?? 0, 0)
        XCTAssertTrue(StoreSnapshot.needsMigration(storeAt: storeURL, to: currentModel))
        XCTAssertEqual(StoreSnapshot.sourceModel(forStoreAt: storeURL)?.entityVersionHashesByName, model.entityVersionHashesByName)
    }

    // The migration launch opens earlier model versions while the app's own model is loaded. If they claimed
    // the app's classes, +entity couldn't choose and every @FetchRequest(sortDescriptors:) would crash.
    func testEarlierModelVersionsLeaveEntityLookupUnambiguous() throws {
        let models = StoreSnapshot.modelVersions()
        XCTAssertFalse(models.isEmpty)

        for model in models {
            XCTAssertEqual(Set(model.entities.compactMap(\.managedObjectClassName)), [NSStringFromClass(NSManagedObject.self)])
        }

        let coordinators = models.map { NSPersistentStoreCoordinator(managedObjectModel: $0) }

        try withExtendedLifetime(coordinators) {
            XCTAssertEqual(Transaction.entity().name, "Transaction")
            XCTAssertEqual(Category.entity().name, "Category")

            let request = NSFetchRequest<Transaction>()
            request.entity = Transaction.entity()
            XCTAssertNoThrow(try DataController.shared.container.viewContext.count(for: request))
        }
    }

    func testTestsNeverOpenTheRealStore() {
        let urls = DataController.shared.container.persistentStoreCoordinator.persistentStores.map(\.url?.path)

        XCTAssertEqual(urls, ["/dev/null"])
    }

    func testEveryEarlierModelVersionMigratesWithoutLosingData() throws {
        XCTAssertFalse(earlierModels.isEmpty)

        for (index, model) in earlierModels.enumerated() {
            let storeURL = directory.appendingPathComponent("v\(index)", isDirectory: true).appendingPathComponent("Main.sqlite")
            try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let expected = try writeFixture(to: storeURL, model: model)

            let snapshot = try XCTUnwrap(StoreSnapshot.snapshotIfMigrationNeeded(storeAt: storeURL, to: currentModel, in: StoreSnapshot.directory(forStoreAt: storeURL)))
            XCTAssertEqual(try readTransactions(at: snapshot, model: model), expected, "The snapshot of model \(index) differs from the original")

            XCTAssertEqual(try readTransactions(at: storeURL, model: currentModel, comparingAttributesOf: model), expected, "Migrating model \(index) changed transactions")
            XCTAssertFalse(StoreSnapshot.needsMigration(storeAt: storeURL, to: currentModel))

            let context = try openStore(at: storeURL, model: currentModel)
            XCTAssertEqual(try context.count(for: NSFetchRequest(entityName: "Category")), 3)

            // Every migrated transaction is in Main, and none is a transfer.
            let moved = NSFetchRequest<NSManagedObject>(entityName: "Transaction")
            moved.predicate = NSPredicate(format: "account != nil OR transferID != nil")
            XCTAssertEqual(try context.count(for: moved), 0)
            XCTAssertEqual(try context.count(for: NSFetchRequest(entityName: "Account")), 0)
            let budgets = try context.fetch(NSFetchRequest<NSManagedObject>(entityName: "Budget"))
            XCTAssertEqual(budgets.count, 1)
            XCTAssertEqual(budgets.first?.value(forKey: "amount") as? Double, 420.5)
            XCTAssertEqual((budgets.first?.value(forKey: "category") as? NSManagedObject)?.value(forKey: "name") as? String, "Food")
            try close(context)
        }
    }

    // People updating from 2.1.3 have no backups: Dime started writing them in 3.0. The copy kept before the
    // migration is the only one, so it's turned into a backup the restore offer can use.
    func testPreMigrationCopyBecomesARestorableBackup() throws {
        XCTAssertFalse(earlierModels.isEmpty)

        for (index, model) in earlierModels.enumerated() {
            let storeURL = directory.appendingPathComponent("copy\(index)", isDirectory: true).appendingPathComponent("Main.sqlite")
            try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let expected = try writeFixture(to: storeURL, model: model)
            let snapshot = try XCTUnwrap(StoreSnapshot.snapshotIfMigrationNeeded(storeAt: storeURL, to: currentModel, in: StoreSnapshot.directory(forStoreAt: storeURL)))

            let backups = BackupStore(directory: directory.appendingPathComponent("Backups\(index)", isDirectory: true))
            let summary = try XCTUnwrap(backups.writeBackup(fromSnapshotAt: snapshot, createdAt: Date(timeIntervalSince1970: 1_700_000_000), mainCurrency: "usd"))

            XCTAssertEqual(summary.transactionCount, expected.count, "Model \(index)")
            XCTAssertEqual(backups.list().map(\.url), [summary.url])
            // The kept copy is read through a scratch copy and stays as it was.
            XCTAssertEqual(try readTransactions(at: snapshot, model: model), expected, "Model \(index)")

            let coordinator = NSPersistentStoreCoordinator(managedObjectModel: currentModel)
            try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil)
            let target = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
            target.persistentStoreCoordinator = coordinator

            // As if nothing were due yet, so the schedules can be compared too.
            let restored = try backups.restore(summary, into: target, asOf: .distantPast)
            try target.save()

            XCTAssertEqual(restored.transactions, expected.count, "Model \(index)")
            XCTAssertEqual(restored.categories, 3, "Model \(index)")
            XCTAssertEqual(restored.budgets, 1, "Model \(index)")

            let transactions = try target.fetch(NSFetchRequest<NSManagedObject>(entityName: "Transaction"))
            XCTAssertEqual(Set(transactions.compactMap { $0.value(forKey: "id") as? UUID }), Set(expected.keys), "Model \(index)")
            for transaction in transactions {
                let id = try XCTUnwrap(transaction.value(forKey: "id") as? UUID)
                XCTAssertEqual(transaction.value(forKey: "amount") as? Double, expected[id]?.amount, "Model \(index)")
                XCTAssertEqual(transaction.value(forKey: "note") as? String, expected[id]?.note, "Model \(index)")
                XCTAssertEqual(transaction.value(forKey: "date") as? Date, expected[id]?.date, "Model \(index)")
                XCTAssertEqual((transaction.value(forKey: "category") as? NSManagedObject)?.value(forKey: "name") as? String, expected[id]?.categoryName, "Model \(index)")
            }
        }
    }

    func testAPreMigrationCopyWithNoTransactionsWritesNoBackup() throws {
        let model = try XCTUnwrap(earlierModels.first)
        let storeURL = directory.appendingPathComponent("empty", isDirectory: true).appendingPathComponent("Main.sqlite")
        try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let context = try openStore(at: storeURL, model: model)
        try close(context)

        let snapshot = try XCTUnwrap(StoreSnapshot.snapshotIfMigrationNeeded(storeAt: storeURL, to: currentModel, in: StoreSnapshot.directory(forStoreAt: storeURL)))
        let backups = BackupStore(directory: directory.appendingPathComponent("EmptyBackups", isDirectory: true))

        XCTAssertNil(try backups.writeBackup(fromSnapshotAt: snapshot, createdAt: .now, mainCurrency: nil))
        XCTAssertTrue(backups.list().isEmpty)
    }

    func testAMissingPreMigrationCopySaysSo() {
        let backups = BackupStore(directory: directory.appendingPathComponent("MissingBackups", isDirectory: true))
        let snapshot = directory.appendingPathComponent("Main-1700000000.sqlite")

        XCTAssertThrowsError(try backups.writeBackup(fromSnapshotAt: snapshot, createdAt: .now, mainCurrency: nil)) { error in
            guard case StoreSnapshot.SnapshotError.missingFile = error else {
                return XCTFail("Expected missingFile, got \(error)")
            }
        }
    }

    func testAnUnreadablePreMigrationCopyReportsWhy() throws {
        let backups = BackupStore(directory: directory.appendingPathComponent("UnreadableBackups", isDirectory: true))
        let snapshot = directory.appendingPathComponent("Main-1700000001.sqlite")
        try Data("not a database".utf8).write(to: snapshot)

        XCTAssertThrowsError(try backups.writeBackup(fromSnapshotAt: snapshot, createdAt: .now, mainCurrency: nil)) { error in
            XCTAssertFalse(error is StoreSnapshot.SnapshotError, "The read error should come through, not a model mismatch")
        }
    }

    // An empty file left where a copy should be has nothing to recover, so it isn't a failed read (DIME-IOS-6G).
    func testAnEmptyPreMigrationCopyIsReadAsHoldingNothing() throws {
        let backups = BackupStore(directory: directory.appendingPathComponent("EmptyFileBackups", isDirectory: true))
        let snapshot = directory.appendingPathComponent("Main-1700000002.sqlite")
        try Data().write(to: snapshot)

        XCTAssertNil(try backups.writeBackup(fromSnapshotAt: snapshot, createdAt: .now, mainCurrency: nil))
        XCTAssertTrue(backups.list().isEmpty)
    }

    // The copy kept before the latest update is the one compared, not the fullest of every update (DIME-IOS-6A).
    func testTheNewestPreMigrationCopyIsTheOneCompared() {
        let folder = directory.appendingPathComponent("Copies", isDirectory: true)
        let old = BackupSummary(url: folder.appendingPathComponent("backup-1600000000-2010.json"), createdAt: Date(timeIntervalSince1970: 1_600_000_000), transactionCount: 2010)
        let newest = BackupSummary(url: folder.appendingPathComponent("backup-1700000000-28.json"), createdAt: Date(timeIntervalSince1970: 1_700_000_000), transactionCount: 28)
        let regular = BackupSummary(url: folder.appendingPathComponent("backup-1800000000-28.json"), createdAt: Date(timeIntervalSince1970: 1_800_000_000), transactionCount: 28)
        let copies: Set<String> = [old.url.lastPathComponent, newest.url.lastPathComponent]

        XCTAssertEqual(BackupManager.newestPreMigrationCopy(in: [regular, newest, old], fromCopies: copies), newest)
        XCTAssertNil(BackupManager.newestPreMigrationCopy(in: [regular], fromCopies: copies))
    }

    func testFailedCopyReadsCountOnlyForTheirBuild() {
        XCTAssertEqual(BackupManager.failedAttempts(nil, build: "3.1.4+23"), 0)
        XCTAssertEqual(BackupManager.failedAttempts("3.1.4+23:2", build: "3.1.4+23"), 2)
        XCTAssertEqual(BackupManager.failedAttempts("3.1.3+32:3", build: "3.1.4+23"), 0)
        XCTAssertEqual(BackupManager.failedAttempts("garbage", build: "3.1.4+23"), 0)
    }

    // Models 2 onward have MainBudget; model 3 added a currency to transactions, model 4 one to templates,
    // and model 5 rollover to both budget entities.
    private var modelTwo: NSManagedObjectModel? {
        earlierModels.first { $0.entitiesByName["MainBudget"] != nil && $0.entitiesByName["Transaction"]?.attributesByName["currencyCode"] == nil }
    }

    private var modelThree: NSManagedObjectModel? {
        earlierModels.first { $0.entitiesByName["Transaction"]?.attributesByName["currencyCode"] != nil && $0.entitiesByName["TemplateTransaction"]?.attributesByName["currencyCode"] == nil }
    }

    private var modelFour: NSManagedObjectModel? {
        earlierModels.first { $0.entitiesByName["TemplateTransaction"]?.attributesByName["currencyCode"] != nil && $0.entitiesByName["Budget"]?.attributesByName["rolloverEnabled"] == nil }
    }

    private var modelFive: NSManagedObjectModel? {
        earlierModels.first { $0.entitiesByName["Budget"]?.attributesByName["rolloverEnabled"] != nil && $0.entitiesByName["Account"] == nil }
    }

    private var modelSix: NSManagedObjectModel? {
        earlierModels.first { $0.entitiesByName["Account"] != nil && $0.entitiesByName["Account"]?.attributesByName["symbol"] == nil }
    }

    // Model 7 gave accounts an icon; model 8 made goals and debts kinds of account; model 9 gave accounts a currency.
    private var modelSeven: NSManagedObjectModel? {
        earlierModels.first { $0.entitiesByName["Account"]?.attributesByName["symbol"] != nil && $0.entitiesByName["Account"]?.attributesByName["kind"] == nil }
    }

    private var modelEight: NSManagedObjectModel? {
        earlierModels.first { $0.entitiesByName["Account"]?.attributesByName["kind"] != nil && $0.entitiesByName["Account"]?.attributesByName["currencyCode"] == nil }
    }

    private var modelNine: NSManagedObjectModel? {
        earlierModels.first { $0.entitiesByName["Account"]?.attributesByName["currencyCode"] != nil && $0.entitiesByName["CategoryGroup"] == nil }
    }

    private var modelTen: NSManagedObjectModel? {
        earlierModels.first { $0.entitiesByName["CategoryGroup"] != nil }
    }

    func testModelThreeOnlyAddsAnOptionalCurrencyToTransactions() throws {
        try assertOnlyAddsOptionalCurrency(from: XCTUnwrap(modelTwo), to: XCTUnwrap(modelThree), on: "Transaction")
    }

    func testModelFourOnlyAddsAnOptionalCurrencyToTemplates() throws {
        try assertOnlyAddsOptionalCurrency(from: XCTUnwrap(modelThree), to: XCTUnwrap(modelFour), on: "TemplateTransaction")
    }

    /// CloudKit only accepts optional or defaulted additions, and older app versions keep syncing the other fields untouched.
    func testModelFiveOnlyAddsOptionalRolloverToBudgets() throws {
        let previous = try XCTUnwrap(modelFour)
        let model = try XCTUnwrap(modelFive)
        let added: Set<String> = ["rolloverEnabled", "rolloverAnchor", "rolloverBalance"]
        XCTAssertEqual(Set(model.entitiesByName.keys), Set(previous.entitiesByName.keys))

        for (name, entity) in model.entitiesByName where name != "Budget" && name != "MainBudget" {
            XCTAssertEqual(entity.versionHash, previous.entitiesByName[name]?.versionHash, "\(name) changed")
        }

        for entityName in ["Budget", "MainBudget"] {
            let entity = try XCTUnwrap(model.entitiesByName[entityName])
            let previousEntity = try XCTUnwrap(previous.entitiesByName[entityName])
            XCTAssertEqual(Set(entity.propertiesByName.keys), Set(previousEntity.propertiesByName.keys).union(added))

            for (name, property) in previousEntity.propertiesByName {
                XCTAssertEqual(entity.propertiesByName[name]?.versionHash, property.versionHash, "\(entityName).\(name) changed")
            }

            for name in added {
                XCTAssertTrue(try XCTUnwrap(entity.attributesByName[name]).isOptional, "\(entityName).\(name) isn't optional")
            }
            XCTAssertEqual(entity.attributesByName["rolloverEnabled"]?.defaultValue as? Bool, false)
            XCTAssertEqual(entity.attributesByName["rolloverBalance"]?.defaultValue as? Double, 0)
        }
    }

    /// Models 6 to 8 add accounts and transfers. Older app versions keep syncing every field they know, a
    /// transaction they write has no account (so it's in Main), and nothing about accounts can ever delete a transaction.
    func testModelEightOnlyAddsAccountsAndTransfers() throws {
        let previous = try XCTUnwrap(modelFive)
        let currentModel = try XCTUnwrap(modelEight)
        let added: [String: Set<String>] = [
            "Transaction": ["account", "transferID", "splitID"],
            "TemplateTransaction": ["account"],
            "Budget": ["accountScope"],
            "MainBudget": ["accountScope"]
        ]

        XCTAssertEqual(Set(currentModel.entitiesByName.keys), Set(previous.entitiesByName.keys).union(["Account"]))

        for (name, entity) in currentModel.entitiesByName where name != "Account" {
            let previousEntity = try XCTUnwrap(previous.entitiesByName[name])
            let newProperties = added[name] ?? []
            XCTAssertEqual(Set(entity.propertiesByName.keys), Set(previousEntity.propertiesByName.keys).union(newProperties), "\(name)")

            for (property, description) in previousEntity.propertiesByName {
                XCTAssertEqual(entity.propertiesByName[property]?.versionHash, description.versionHash, "\(name).\(property) changed")
            }

            for property in newProperties {
                XCTAssertTrue(try XCTUnwrap(entity.propertiesByName[property]).isOptional, "\(name).\(property) isn't optional")
            }

            if newProperties.isEmpty {
                XCTAssertEqual(entity.versionHash, previousEntity.versionHash, "\(name) changed")
            }
        }

        let account = try XCTUnwrap(currentModel.entitiesByName["Account"])
        XCTAssertTrue(account.properties.allSatisfy(\.isOptional))

        // Deleting an account moves its transactions and templates to Main; it never deletes them.
        for relationship in account.relationshipsByName.values {
            XCTAssertEqual(relationship.deleteRule, .nullifyDeleteRule, "Account.\(relationship.name)")
            XCTAssertNotNil(relationship.inverseRelationship)
        }

        for entityName in ["Transaction", "TemplateTransaction"] {
            let relationship = try XCTUnwrap(currentModel.entitiesByName[entityName]?.relationshipsByName["account"])
            XCTAssertEqual(relationship.deleteRule, .nullifyDeleteRule)
            XCTAssertFalse(relationship.isToMany)
        }
    }

    /// Model 7 only gives accounts an optional icon. Model 6 never shipped, but builds of the accounts work
    /// ran it, so model 6 stays exactly as they had it and their stores still open.
    func testModelSevenOnlyAddsAnOptionalIconToAccounts() throws {
        let previous = try XCTUnwrap(modelSix)
        let model = try XCTUnwrap(modelSeven)
        XCTAssertEqual(Set(model.entitiesByName.keys), Set(previous.entitiesByName.keys))

        for (name, entity) in model.entitiesByName where name != "Account" {
            XCTAssertEqual(entity.versionHash, previous.entitiesByName[name]?.versionHash, "\(name) changed")
        }

        let account = try XCTUnwrap(model.entitiesByName["Account"])
        let previousAccount = try XCTUnwrap(previous.entitiesByName["Account"])
        XCTAssertEqual(Set(account.propertiesByName.keys), Set(previousAccount.propertiesByName.keys).union(["symbol"]))

        for (name, property) in previousAccount.propertiesByName {
            XCTAssertEqual(account.propertiesByName[name]?.versionHash, property.versionHash, "Account.\(name) changed")
        }

        XCTAssertTrue(try XCTUnwrap(account.attributesByName["symbol"]).isOptional)
    }

    /// Model 8 makes goals and debts kinds of account, and links a debt's interest to its payment. Every field is
    /// optional with a default that leaves an account everyday, so older versions keep syncing what they know.
    func testModelEightOnlyAddsGoalsAndDebts() throws {
        let previous = try XCTUnwrap(modelSeven)
        let currentModel = try XCTUnwrap(modelEight)
        XCTAssertEqual(Set(currentModel.entitiesByName.keys), Set(previous.entitiesByName.keys))

        let added: [String: Set<String>] = [
            "Account": ["kind", "targetAmount", "targetDate", "repeatsMonthly", "startingBalance", "interestRate", "paymentAmount", "closedAt"],
            "Transaction": ["splitID"]
        ]

        for (name, entity) in currentModel.entitiesByName {
            let previousEntity = try XCTUnwrap(previous.entitiesByName[name])
            let newProperties = added[name] ?? []
            XCTAssertEqual(Set(entity.propertiesByName.keys), Set(previousEntity.propertiesByName.keys).union(newProperties), "\(name)")

            for (property, description) in previousEntity.propertiesByName {
                XCTAssertEqual(entity.propertiesByName[property]?.versionHash, description.versionHash, "\(name).\(property) changed")
            }

            for property in newProperties {
                XCTAssertTrue(try XCTUnwrap(entity.propertiesByName[property]).isOptional, "\(name).\(property) isn't optional")
            }

            if newProperties.isEmpty {
                XCTAssertEqual(entity.versionHash, previousEntity.versionHash, "\(name) changed")
            }
        }

        let account = try XCTUnwrap(currentModel.entitiesByName["Account"])
        XCTAssertEqual(account.attributesByName["kind"]?.defaultValue as? Int16, AccountKind.everyday.rawValue)
        XCTAssertEqual(account.attributesByName["startingBalance"]?.defaultValue as? Double, 0)
        XCTAssertEqual(account.attributesByName["repeatsMonthly"]?.defaultValue as? Bool, false)
    }

    /// Model 9 only gives accounts an optional currency, with no default: nil is the main currency, which is what
    /// every account was in before. Older versions keep syncing every other field.
    func testModelNineOnlyAddsAnOptionalCurrencyToAccounts() throws {
        try assertOnlyAddsOptionalCurrency(from: XCTUnwrap(modelEight), to: XCTUnwrap(modelNine), on: "Account")
    }

    /// Model 10 adds category groups and their budgets, and changes nothing that was there, so older versions keep
    /// syncing what they know. Every new field is optional, as CloudKit needs.
    func testModelTenOnlyAddsCategoryGroups() throws {
        let previous = try XCTUnwrap(modelNine)
        let model = try XCTUnwrap(modelTen)
        XCTAssertEqual(Set(model.entitiesByName.keys), Set(previous.entitiesByName.keys).union(["CategoryGroup", "GroupBudget", "GroupMembership"]))
        for (name, entity) in previous.entitiesByName {
            XCTAssertEqual(model.entitiesByName[name]?.versionHash, entity.versionHash, "\(name) changed")
        }
        for name in ["CategoryGroup", "GroupBudget", "GroupMembership"] {
            let entity = try XCTUnwrap(model.entitiesByName[name])
            for (property, description) in entity.propertiesByName {
                XCTAssertTrue(description.isOptional, "\(name).\(property) must be optional")
            }
        }
    }

    /// Model 11 only gives transactions when their repeat ends and the day of the month it falls on, both optional.
    func testModelElevenOnlyAddsWhenARepeatEnds() throws {
        let previous = try XCTUnwrap(modelTen)
        XCTAssertEqual(Set(currentModel.entitiesByName.keys), Set(previous.entitiesByName.keys))
        for (name, entity) in currentModel.entitiesByName where name != "Transaction" {
            XCTAssertEqual(entity.versionHash, previous.entitiesByName[name]?.versionHash, "\(name) changed")
        }

        let transaction = try XCTUnwrap(currentModel.entitiesByName["Transaction"])
        let previousTransaction = try XCTUnwrap(previous.entitiesByName["Transaction"])
        XCTAssertEqual(Set(transaction.propertiesByName.keys), Set(previousTransaction.propertiesByName.keys).union(["recurrenceEnd", "recurrenceDay"]))
        for (name, property) in previousTransaction.propertiesByName {
            XCTAssertEqual(transaction.propertiesByName[name]?.versionHash, property.versionHash, "Transaction.\(name) changed")
        }
        XCTAssertTrue(try XCTUnwrap(transaction.attributesByName["recurrenceEnd"]).isOptional)
        XCTAssertTrue(try XCTUnwrap(transaction.attributesByName["recurrenceDay"]).isOptional)
    }

    /// A model 8 store's accounts come through with no currency, so they stay in the main currency, and keep the
    /// rest of what they had.
    func testModelEightStoreKeepsItsAccountsInTheMainCurrency() throws {
        let model = try XCTUnwrap(modelEight)
        let storeURL = directory.appendingPathComponent("eight", isDirectory: true).appendingPathComponent("Main.sqlite")
        try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let context = try openStore(at: storeURL, model: model)
        let account = NSEntityDescription.insertNewObject(forEntityName: "Account", into: context)
        set(account, ["id": UUID(), "name": "Trip", "order": Int64(0), "kind": AccountKind.goal.rawValue, "targetAmount": 900.0, "startingBalance": 120.0])
        let spend = NSEntityDescription.insertNewObject(forEntityName: "Transaction", into: context)
        set(spend, ["id": UUID(), "amount": 20.0, "note": "Fee", "date": Date(timeIntervalSinceReferenceDate: 700_000_000), "income": false, "account": account, "currencyCode": "EUR"])
        try context.save()
        try close(context)

        let migrated = try openStore(at: storeURL, model: currentModel)
        defer { try? close(migrated) }

        let accounts = try migrated.fetch(NSFetchRequest<NSManagedObject>(entityName: "Account"))
        XCTAssertEqual(accounts.count, 1)
        XCTAssertNil(accounts.first?.value(forKey: "currencyCode"))
        XCTAssertEqual(accounts.first?.value(forKey: "kind") as? Int16, AccountKind.goal.rawValue)
        XCTAssertEqual(accounts.first?.value(forKey: "targetAmount") as? Double, 900)
        XCTAssertEqual(accounts.first?.value(forKey: "startingBalance") as? Double, 120)

        let transactions = try migrated.fetch(NSFetchRequest<NSManagedObject>(entityName: "Transaction"))
        XCTAssertEqual(transactions.count, 1)
        XCTAssertEqual(transactions.first?.value(forKey: "currencyCode") as? String, "EUR")
    }

    /// A model 7 store's accounts stay everyday accounts with what's in them.
    func testModelSevenStoreKeepsItsAccountsEveryday() throws {
        let model = try XCTUnwrap(modelSeven)
        let storeURL = directory.appendingPathComponent("seven", isDirectory: true).appendingPathComponent("Main.sqlite")
        try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let context = try openStore(at: storeURL, model: model)
        let account = NSEntityDescription.insertNewObject(forEntityName: "Account", into: context)
        set(account, ["id": UUID(), "name": "Savings", "order": Int64(0), "symbol": "building.columns"])
        let spend = NSEntityDescription.insertNewObject(forEntityName: "Transaction", into: context)
        set(spend, ["id": UUID(), "amount": 20.0, "note": "Fee", "date": Date(timeIntervalSinceReferenceDate: 700_000_000), "income": false, "account": account])
        try context.save()
        try close(context)

        let migrated = try openStore(at: storeURL, model: currentModel)
        defer { try? close(migrated) }

        let accounts = try migrated.fetch(NSFetchRequest<NSManagedObject>(entityName: "Account"))
        XCTAssertEqual(accounts.count, 1)
        XCTAssertEqual(accounts.first?.value(forKey: "kind") as? Int16, AccountKind.everyday.rawValue)
        XCTAssertEqual(accounts.first?.value(forKey: "startingBalance") as? Double, 0)
        XCTAssertNil(accounts.first?.value(forKey: "closedAt"))

        let transactions = try migrated.fetch(NSFetchRequest<NSManagedObject>(entityName: "Transaction"))
        XCTAssertEqual(transactions.count, 1)
        XCTAssertNil(transactions.first?.value(forKey: "splitID"))
    }

    /// A model 6 store keeps its accounts, what's in them and its transfers on the way to the current model.
    func testModelSixStoreKeepsItsAccountsWhenMigrated() throws {
        let model = try XCTUnwrap(modelSix)
        let storeURL = directory.appendingPathComponent("six", isDirectory: true).appendingPathComponent("Main.sqlite")
        try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let context = try openStore(at: storeURL, model: model)
        let account = NSEntityDescription.insertNewObject(forEntityName: "Account", into: context)
        set(account, ["id": UUID(), "name": "Card", "order": Int64(0)])
        let transferID = UUID()
        let spend = NSEntityDescription.insertNewObject(forEntityName: "Transaction", into: context)
        set(spend, ["id": UUID(), "amount": 12.5, "note": "Lunch", "date": Date(timeIntervalSinceReferenceDate: 700_000_000), "income": false, "account": account, "transferID": transferID])
        try context.save()
        try close(context)

        let migrated = try openStore(at: storeURL, model: currentModel)
        defer { try? close(migrated) }

        let accounts = try migrated.fetch(NSFetchRequest<NSManagedObject>(entityName: "Account"))
        XCTAssertEqual(accounts.count, 1)
        XCTAssertEqual(accounts.first?.value(forKey: "name") as? String, "Card")
        XCTAssertNil(accounts.first?.value(forKey: "symbol"))

        let transactions = try migrated.fetch(NSFetchRequest<NSManagedObject>(entityName: "Transaction"))
        XCTAssertEqual(transactions.count, 1)
        XCTAssertEqual((transactions.first?.value(forKey: "account") as? NSManagedObject)?.value(forKey: "name") as? String, "Card")
        XCTAssertEqual(transactions.first?.value(forKey: "transferID") as? UUID, transferID)
    }

    private func assertOnlyAddsOptionalCurrency(from previous: NSManagedObjectModel, to model: NSManagedObjectModel, on entityName: String) throws {
        XCTAssertEqual(Set(model.entitiesByName.keys), Set(previous.entitiesByName.keys))

        for (name, entity) in model.entitiesByName where name != entityName {
            XCTAssertEqual(entity.versionHash, previous.entitiesByName[name]?.versionHash, "\(name) changed")
        }

        let entity = try XCTUnwrap(model.entitiesByName[entityName])
        let previousEntity = try XCTUnwrap(previous.entitiesByName[entityName])
        XCTAssertEqual(Set(entity.propertiesByName.keys), Set(previousEntity.propertiesByName.keys).union(["currencyCode"]))

        for (name, property) in previousEntity.propertiesByName {
            XCTAssertEqual(entity.propertiesByName[name]?.versionHash, property.versionHash, "\(entityName).\(name) changed")
        }

        let currency = try XCTUnwrap(entity.attributesByName["currencyCode"])
        XCTAssertEqual(currency.attributeType, .stringAttributeType)
        XCTAssertTrue(currency.isOptional)
        XCTAssertNil(currency.defaultValue)
    }

    func testModelTwoStoreMigratesWithNoCurrencyOnAnyTransaction() throws {
        let previous = try XCTUnwrap(modelTwo)
        let storeURL = directory.appendingPathComponent("Main.sqlite")
        let expected = try writeFixture(to: storeURL, model: previous)

        try StoreSnapshot.snapshotIfMigrationNeeded(storeAt: storeURL, to: currentModel, in: StoreSnapshot.directory(forStoreAt: storeURL))
        XCTAssertEqual(try readTransactions(at: storeURL, model: currentModel, comparingAttributesOf: previous), expected)

        let context = try openStore(at: storeURL, model: currentModel)
        let request = NSFetchRequest<NSManagedObject>(entityName: "Transaction")
        XCTAssertEqual(try context.count(for: request), expected.count)
        request.predicate = NSPredicate(format: "currencyCode != nil")
        XCTAssertEqual(try context.count(for: request), 0)
        try close(context)
    }

    // The fallback for when Core Data refuses the copy (DIME-IOS-P). The copy must open as the same store.
    func testSQLiteCopyOfAStoreHoldsTheSameTransactions() throws {
        let model = try XCTUnwrap(earlierModels.first)
        let storeURL = directory.appendingPathComponent("Main.sqlite")
        let copyURL = directory.appendingPathComponent("Copy.sqlite")
        let expected = try writeFixture(to: storeURL, model: model)

        try StoreSnapshot.copyWithSQLite(from: storeURL, to: copyURL)

        XCTAssertEqual(try readTransactions(at: copyURL, model: model), expected)
        XCTAssertTrue(StoreSnapshot.needsMigration(storeAt: copyURL, to: currentModel))
    }

    // A store no shipped model matches, one written by a newer build, say, is still copied before the
    // migration, by SQLite (DIME-IOS-97). It used to throw with no copy kept.
    func testStoreFromAnUnknownModelIsStillSnapshottedBySQLite() throws {
        let model = try XCTUnwrap(earlierModels.first)
        let storeURL = directory.appendingPathComponent("Main.sqlite")
        let expected = try writeFixture(to: storeURL, model: model)
        var reported: Error?

        let snapshot = try XCTUnwrap(StoreSnapshot.snapshotIfMigrationNeeded(storeAt: storeURL, to: currentModel, sourceModels: [], in: StoreSnapshot.directory(forStoreAt: storeURL)) { reported = $0 })

        guard case StoreSnapshot.SnapshotError.unknownSourceModel = try XCTUnwrap(reported) else {
            return XCTFail("Expected the SQLite copy to be reported as one for an unknown model, got \(String(describing: reported))")
        }
        XCTAssertEqual(StoreSnapshot.list(in: StoreSnapshot.directory(forStoreAt: storeURL)).map(\.lastPathComponent), [snapshot.lastPathComponent])
        XCTAssertEqual(try readTransactions(at: snapshot, model: model), expected)
    }

    func testSQLiteCopyOfAMissingStoreThrows() {
        let storeURL = directory.appendingPathComponent("Missing.sqlite")
        let copyURL = directory.appendingPathComponent("Copy.sqlite")

        XCTAssertThrowsError(try StoreSnapshot.copyWithSQLite(from: storeURL, to: copyURL))
    }

    func testStoreOnTheCurrentModelIsNotSnapshotted() throws {
        let storeURL = directory.appendingPathComponent("Main.sqlite")
        _ = try writeFixture(to: storeURL, model: currentModel)

        XCTAssertNil(try StoreSnapshot.snapshotIfMigrationNeeded(storeAt: storeURL, to: currentModel, in: StoreSnapshot.directory(forStoreAt: storeURL)))
        XCTAssertTrue(StoreSnapshot.list(in: StoreSnapshot.directory(forStoreAt: storeURL)).isEmpty)
    }

    func testMissingStoreIsNotSnapshotted() throws {
        let storeURL = directory.appendingPathComponent("Main.sqlite")

        XCTAssertNil(try StoreSnapshot.snapshotIfMigrationNeeded(storeAt: storeURL, to: currentModel, in: StoreSnapshot.directory(forStoreAt: storeURL)))
    }

    func testOnlyTheNewestSnapshotsAreKept() throws {
        let model = try XCTUnwrap(earlierModels.first)
        let storeURL = directory.appendingPathComponent("Main.sqlite")
        let snapshots = StoreSnapshot.directory(forStoreAt: storeURL)
        _ = try writeFixture(to: storeURL, model: model)

        for day in 1 ... 5 {
            try StoreSnapshot.snapshotIfMigrationNeeded(storeAt: storeURL, to: currentModel, in: snapshots, at: Date(timeIntervalSince1970: TimeInterval(day * 86400)))
        }

        XCTAssertEqual(StoreSnapshot.list(in: snapshots).map(\.lastPathComponent), ["Main-432000.sqlite", "Main-345600.sqlite", "Main-259200.sqlite"])
    }

    // MARK: - Helpers

    private func openStore(at url: URL, model: NSManagedObjectModel) throws -> NSManagedObjectContext {
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url, options: [
            NSMigratePersistentStoresAutomaticallyOption: true,
            NSInferMappingModelAutomaticallyOption: true,
            NSPersistentHistoryTrackingKey: true as NSNumber
        ])

        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        return context
    }

    private func close(_ context: NSManagedObjectContext) throws {
        let coordinator = try XCTUnwrap(context.persistentStoreCoordinator)

        for store in coordinator.persistentStores {
            try coordinator.remove(store)
        }
    }

    // Older models lack some attributes, so only the ones the model has are set.
    private func set(_ object: NSManagedObject, _ values: [String: Any?]) {
        for (key, value) in values where object.entity.propertiesByName[key] != nil {
            object.setValue(value, forKey: key)
        }
    }

    private func writeFixture(to url: URL, model: NSManagedObjectModel) throws -> [UUID: TransactionValues] {
        let context = try openStore(at: url, model: model)
        let calendar = Calendar(identifier: .gregorian)
        let start = Date(timeIntervalSinceReferenceDate: 700_000_000.123)

        let categories = [("Food", "🍜", "#FF0000", false), ("Travel", "✈️", "#00FF00", false), ("Salary", "💰", "#0000FF", true)].enumerated().map { order, item in
            let category = NSEntityDescription.insertNewObject(forEntityName: "Category", into: context)
            set(category, ["id": UUID(), "name": item.0, "emoji": item.1, "colour": item.2, "income": item.3, "order": Int64(order), "dateCreated": start])
            return category
        }

        var expected: [UUID: TransactionValues] = [:]

        for index in 0 ..< 60 {
            let id = UUID()
            let category = categories[index % categories.count]
            let date = start.addingTimeInterval(TimeInterval(index) * 3_600 * 7)
            let amount = [0.1 + 0.2, 1_234_567.89, 0, 4.5, 1e-7, 99_999_999.99][index % 6]
            let note = index % 5 == 0 ? nil : "Café ☕️ \(index) – \"quoted\""
            let day = calendar.startOfDay(for: date)
            let month = calendar.date(from: calendar.dateComponents([.year, .month], from: date))

            let transaction = NSEntityDescription.insertNewObject(forEntityName: "Transaction", into: context)
            set(transaction, [
                "id": id, "amount": amount, "note": note, "date": date, "day": day, "month": month,
                "income": category.value(forKey: "name") as? String == "Salary",
                "onceRecurring": index % 7 == 0, "recurringType": Int16(index % 4), "recurringCoefficient": Int16(1),
                "category": category
            ])

            expected[id] = TransactionValues(
                amount: amount, note: note, date: date, day: day, month: month, recurringType: Int16(index % 4),
                categoryName: category.value(forKey: "name") as? String,
                income: value(transaction, "income") as? Bool,
                onceRecurring: value(transaction, "onceRecurring") as? Bool,
                recurringCoefficient: value(transaction, "recurringCoefficient") as? Int16,
                currencyCode: nil
            )
        }

        let budget = NSEntityDescription.insertNewObject(forEntityName: "Budget", into: context)
        set(budget, ["id": UUID(), "amount": 420.5, "dateCreated": start, "startDate": start, "type": Int16(2), "green": true, "category": categories[0]])

        try context.save()
        try close(context)
        return expected
    }

    private func value(_ object: NSManagedObject, _ key: String) -> Any? {
        object.entity.propertiesByName[key] == nil ? nil : object.value(forKey: key)
    }

    // Attributes added after `source` get their default on migration, so only the ones it had are compared.
    // The currency is always read, so migrated rows are checked to have none.
    private func readTransactions(at url: URL, model: NSManagedObjectModel, comparingAttributesOf source: NSManagedObjectModel? = nil) throws -> [UUID: TransactionValues] {
        let context = try openStore(at: url, model: model)
        defer { try? close(context) }

        let sourceProperties = (source ?? model).entitiesByName["Transaction"]?.propertiesByName ?? [:]
        let transactions = try context.fetch(NSFetchRequest<NSManagedObject>(entityName: "Transaction"))
        var values: [UUID: TransactionValues] = [:]

        for transaction in transactions {
            func compared(_ key: String) -> Any? {
                sourceProperties[key] == nil ? nil : value(transaction, key)
            }

            let id = try XCTUnwrap(transaction.value(forKey: "id") as? UUID)
            values[id] = TransactionValues(
                amount: compared("amount") as? Double,
                note: compared("note") as? String,
                date: compared("date") as? Date,
                day: compared("day") as? Date,
                month: compared("month") as? Date,
                recurringType: compared("recurringType") as? Int16,
                categoryName: (compared("category") as? NSManagedObject)?.value(forKey: "name") as? String,
                income: compared("income") as? Bool,
                onceRecurring: compared("onceRecurring") as? Bool,
                recurringCoefficient: compared("recurringCoefficient") as? Int16,
                currencyCode: value(transaction, "currencyCode") as? String
            )
        }

        return values
    }
}
