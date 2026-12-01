import CoreData
@testable import dime
import XCTest

final class SyncReliabilityTests: XCTestCase {
    private var directory: URL!
    private var containers: [NSPersistentContainer] = []

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        // Deleting a database SQLite still has open logs "vnode unlinked while in use" and can fail later tests.
        for container in containers {
            let coordinator = container.persistentStoreCoordinator
            for store in coordinator.persistentStores {
                try? coordinator.remove(store)
            }
        }
        containers.removeAll()
        try FileManager.default.removeItem(at: directory)
    }

    func testOnlyRepeatedUUIDsAreCollapsedInTotals() throws {
        let context = try makeContainer(named: "Duplicates").viewContext
        let id = UUID()
        let records = [id, id, UUID(), nil, nil].map { identifier in
            let transaction = Transaction(context: context)
            transaction.id = identifier
            transaction.amount = 5
            return transaction
        }

        XCTAssertEqual(records.oneCopyPerTransactionID().count, 4)
        XCTAssertEqual(records.total(using: .current()).value, 20)
    }

    func testInsightsGroupsCopiesOfOneCategoryAndIncludesBothInDrillDown() throws {
        let context = try makeContainer(named: "Categories").viewContext
        let id = UUID()
        let records = [id, id, UUID()].map { identifier in
            let category = Category(context: context)
            category.id = identifier
            category.name = "Rent"
            let transaction = Transaction(context: context)
            transaction.id = UUID()
            transaction.category = category
            transaction.amount = 10
            return transaction
        }
        try context.save()

        let totals = InsightsCategoryTotal.make(from: records)
        XCTAssertEqual(totals.map(\.amount), [20, 10])
        let request = Transaction.identifiersOnlyRequest
        request.predicate = try XCTUnwrap(totals.first).slice.predicate
        XCTAssertEqual(try context.count(for: request), 2)
    }

    func testLegacyBackupRestorePreservesMultiplicityAndCanBeRetried() throws {
        let source = try makeContainer(named: "Legacy").viewContext
        let knownID = UUID()
        func addTransaction(in context: NSManagedObjectContext, id: UUID?) {
            let transaction = Transaction(context: context)
            transaction.id = id
            transaction.date = Date(timeIntervalSinceReferenceDate: 123_456)
            transaction.amount = 5
            transaction.note = "Identical entries"
        }
        addTransaction(in: source, id: knownID)
        addTransaction(in: source, id: nil)
        addTransaction(in: source, id: nil)
        try source.save()
        let backupStore = BackupStore(directory: directory)
        let backup = try backupStore.write(from: source)
        let target = try makeContainer(named: "Restored").viewContext
        addTransaction(in: target, id: knownID)
        try target.save()

        XCTAssertEqual(try backupStore.restore(backup, into: target).transactions, 2)
        try target.save()
        XCTAssertEqual(try backupStore.restore(backup, into: target).transactions, 0)
        XCTAssertEqual(try target.count(for: Transaction.identifiersOnlyRequest), 3)
    }

    func testRecurringCatchUpReusesAnOccurrenceAlreadyGeneratedByAnotherDevice() throws {
        let controller = DataController.shared
        let context = controller.container.viewContext
        let start = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -2, to: Calendar.current.startOfDay(for: .now)))
        let source = Transaction(context: context)
        let id = UUID()
        source.id = id
        source.day = start
        source.date = start
        source.recurringType = 1
        source.recurringCoefficient = 1

        var firstRun: [Transaction] = []
        defer {
            for transaction in firstRun + [source] { context.delete(transaction) }
            try? context.save()
        }
        XCTAssertTrue(controller.updateRecurringTransaction(transaction: source) { firstRun.append($0) })
        XCTAssertEqual(firstRun.map { $0.id as UUID? }, [SyncIdentity.nextOccurrence(after: id), SyncIdentity.nextOccurrence(after: SyncIdentity.nextOccurrence(after: id))])

        source.recurringType = 1
        var replay: [Transaction] = []
        XCTAssertTrue(controller.updateRecurringTransaction(transaction: source) { occurrence in
            replay.append(occurrence)
            firstRun.append(occurrence)
        })
        XCTAssertTrue(replay.isEmpty)
    }

    func testCheckpointRejectsAnotherAccountAndPreservesCorruptBytes() throws {
        let url = directory.appendingPathComponent("checkpoint.json")
        var ledger = try LocalSyncLedger.open(at: url, account: "first")
        ledger.engineState = Data([1, 2, 3])
        try ledger.write(to: url)
        XCTAssertThrowsError(try LocalSyncLedger.open(at: url, account: "second"))
        XCTAssertEqual(try LocalSyncLedger.open(at: url, account: "first").engineState, Data([1, 2, 3]))

        try Data([0]).write(to: url)
        XCTAssertThrowsError(try LocalSyncLedger.open(at: url, account: "first"))
        XCTAssertEqual(try Data(contentsOf: url), Data([0]))
    }

    @available(iOS 17.0, *)
    func testDelayedLinksReplayedImportsAndLostZonePreserveLocalRecords() throws {
        let source = try makeContainer(named: "Source")
        let category = Category(context: source.viewContext)
        category.id = UUID()
        category.name = "Rent"
        let transaction = Transaction(context: source.viewContext)
        transaction.id = UUID()
        transaction.category = category
        transaction.amount = 20
        try source.viewContext.save()

        var ledger = LocalSyncLedger(account: "account")
        let snapshot = try LocalSyncStore(container: source).reconcile(ledger).uploads
        let transactionCopy = try copy(of: .transaction, from: snapshot)
        let categoryCopy = try copy(of: .category, from: snapshot)
        let target = try makeContainer(named: "Target")
        let syncStore = LocalSyncStore(container: target)

        ledger.receive(transactionCopy)
        XCTAssertEqual(try syncStore.reconcile(ledger).ledger.inbox.count, 1)
        XCTAssertEqual(try target.viewContext.count(for: Transaction.identifiersOnlyRequest), 0)

        ledger.receive(categoryCopy)
        let imported = try syncStore.reconcile(ledger)
        XCTAssertTrue(imported.ledger.inbox.isEmpty)
        // Simulate a process quitting after the SQLite save and before the checkpoint is committed.
        let replayed = try syncStore.reconcile(ledger)
        XCTAssertTrue(replayed.ledger.inbox.isEmpty)
        XCTAssertTrue(replayed.uploads.isEmpty)
        let records = try target.viewContext.fetch(Transaction.identifiersOnlyRequest)
        XCTAssertEqual(records.count, 1)
        let importedCategoryID: UUID? = records.first?.category?.id
        let sourceCategoryID: UUID? = category.id
        XCTAssertEqual(importedCategoryID, sourceCategoryID)

        ledger = replayed.ledger
        ledger.serverZoneRemoved()
        XCTAssertEqual(try syncStore.reconcile(ledger).uploads.count, 2)
        XCTAssertEqual(try target.viewContext.count(for: Transaction.identifiersOnlyRequest), 1)
    }

    @available(iOS 17.0, *)
    func testConcurrentEditsRemainInTheirRespectiveCopies() throws {
        let container = try makeContainer(named: "Conflict")
        let transaction = Transaction(context: container.viewContext)
        transaction.id = UUID()
        transaction.amount = 10
        try container.viewContext.save()
        let store = LocalSyncStore(container: container)
        var ledger = LocalSyncLedger(account: "account")
        let base = try copy(of: .transaction, from: store.reconcile(ledger).uploads)
        ledger.acknowledge(base)

        transaction.amount = 20
        try container.viewContext.save()
        var remoteAttributes = base.record.attributes
        remoteAttributes["amount"] = .number(30)
        let remote = LocalSyncRecord(key: base.record.key, attributes: remoteAttributes, links: [:])
        ledger.receive(.init(record: remote, systemFields: Data()))

        let result = try store.reconcile(ledger)
        XCTAssertEqual(result.ledger.inbox[remote.key.name]?.record, remote)
        XCTAssertTrue(result.uploads.isEmpty)
        XCTAssertEqual(transaction.amount, 20)

        ledger = result.ledger
        ledger.serverZoneRemoved()
        XCTAssertEqual(ledger.detached?[remote.key.name], remote)
        XCTAssertEqual(try store.reconcile(ledger).uploads.first?.attributes["amount"], .number(20))
    }

    @available(iOS 17.0, *)
    func testMigrationPreparationKeepsTheSourceAndCopiesWALRows() throws {
        let source = try makeContainer(named: "Source")
        let transaction = Transaction(context: source.viewContext)
        transaction.id = UUID()
        transaction.amount = 25
        try source.viewContext.save()

        let sourceURL = try XCTUnwrap(source.persistentStoreDescriptions.first?.url)
        let copyURL = try LocalSyncStore.verifiedShadowCopy(of: sourceURL, in: directory)
        let model = try XCTUnwrap(StoreSnapshot.sourceModel(forStoreAt: copyURL))

        XCTAssertNotEqual(copyURL, sourceURL)
        XCTAssertEqual(StoreSnapshot.recordCounts(storeAt: copyURL, model: model)?["transactions"], 1)
        XCTAssertEqual(try source.viewContext.count(for: Transaction.identifiersOnlyRequest), 1)
    }

    // MARK: Copies with one id

    func testDeletingATransactionDeletesItsHiddenCopies() throws {
        let controller = DataController.shared
        let context = controller.container.viewContext
        let id = UUID()
        let shown = Transaction(context: context)
        shown.id = id
        shown.amount = 12
        let hidden = Transaction(context: context)
        hidden.id = id
        hidden.amount = 12
        controller.save()

        controller.deleteTransaction(shown)

        XCTAssertEqual(try controller.transactionIDs(in: context, among: [id]), [])
    }

    func testEditingATransactionReplacesItsHiddenCopies() throws {
        let controller = DataController.shared
        let context = controller.container.viewContext
        let id = UUID()
        let edited = Transaction(context: context)
        edited.id = id
        edited.amount = 12
        let stale = Transaction(context: context)
        stale.id = id
        stale.amount = 12
        controller.save()
        defer { controller.delete(edited) }

        edited.amount = 40
        controller.save()

        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", id as NSUUID)
        let remaining = try context.fetch(request)
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining.first?.amount, 40)
    }

    func testRenamingACategoryIgnoresCaseButNotItsOwnCopies() throws {
        let controller = DataController.shared
        let context = controller.container.viewContext
        func category(_ name: String, _ emoji: String, id: UUID = UUID()) -> dime.Category {
            let category = dime.Category(context: context)
            category.id = id
            category.name = name
            category.emoji = emoji
            category.income = false
            return category
        }

        let rentID = UUID()
        let groceries = category("Zz Groceries", "🧺")
        let rent = category("Zz Rent", "🗝️", id: rentID)
        let rentCopy = category("Zz Rent", "🗝️", id: rentID)
        controller.save()
        defer {
            [groceries, rent, rentCopy].forEach(context.delete)
            controller.save()
        }

        XCTAssertEqual(controller.categoryCheckEdit(name: "zz groceries ", emoji: "🗝️", toEdit: rent).error, .duplicateName)
        XCTAssertEqual(controller.categoryCheck(name: "ZZ RENT", emoji: "🪴", income: false).error, .duplicateName)
        XCTAssertEqual(controller.categoryCheckEdit(name: "Zz Rent", emoji: "🗝️", toEdit: rent).error, CategoryError.none)
    }

    // MARK: Local-first sync

    func testFieldsChangedOnDifferentDevicesAreMerged() {
        let key = LocalSyncRecord.Key(kind: .transaction, id: UUID())
        let base = LocalSyncRecord(key: key, attributes: ["amount": .number(10), "note": .string("Lunch")], links: [:])
        let local = LocalSyncRecord(key: key, attributes: ["amount": .number(10), "note": .string("Team lunch")], links: [:])
        let remote = LocalSyncRecord(key: key, attributes: ["amount": .number(30), "note": .string("Lunch")], links: [:])

        let merged = LocalSyncRecord.merge(base: base, local: local, remote: remote)
        XCTAssertEqual(merged?.attributes, ["amount": .number(30), "note": .string("Team lunch")])

        // The same field changed both ways is a conflict.
        let otherAmount = LocalSyncRecord(key: key, attributes: ["amount": .number(20), "note": .string("Lunch")], links: [:])
        XCTAssertNil(LocalSyncRecord.merge(base: base, local: otherAmount, remote: remote))

        // Without a base, a field only one side has is kept rather than cleared.
        let older = LocalSyncRecord(key: key, attributes: ["amount": .number(10)], links: [:])
        XCTAssertEqual(LocalSyncRecord.merge(base: nil, local: local, remote: older)?.attributes, local.attributes)
    }

    @available(iOS 17.0, *)
    func testAnEditFromEachDeviceIsAppliedAndUploaded() throws {
        let container = try makeContainer(named: "Merge")
        let transaction = Transaction(context: container.viewContext)
        transaction.id = UUID()
        transaction.amount = 10
        transaction.note = "Lunch"
        try container.viewContext.save()
        let store = LocalSyncStore(container: container)
        var ledger = LocalSyncLedger(account: "account")
        let base = try copy(of: .transaction, from: store.reconcile(ledger).uploads)
        ledger.acknowledge(base)

        transaction.note = "Team lunch"
        try container.viewContext.save()
        var remoteAttributes = base.record.attributes
        remoteAttributes["amount"] = .number(30)
        ledger.receive(.init(record: LocalSyncRecord(key: base.record.key, attributes: remoteAttributes, links: [:]), systemFields: Data()))

        let result = try store.reconcile(ledger)
        XCTAssertTrue(result.ledger.inbox.isEmpty)
        container.viewContext.refreshAllObjects()
        XCTAssertEqual(transaction.amount, 30)
        XCTAssertEqual(transaction.note, "Team lunch")
        XCTAssertEqual(result.uploads.first?.attributes["amount"], .number(30))
        XCTAssertEqual(result.uploads.first?.attributes["note"], .string("Team lunch"))
    }

    @available(iOS 17.0, *)
    func testARecordThatCantBeAppliedIsHeldWhileOthersSync() throws {
        let container = try makeContainer(named: "Rejected")
        let store = LocalSyncStore(container: container)
        var ledger = LocalSyncLedger(account: "account")
        // Category.income is an optional Boolean with no default, so it's often unset.
        let category = LocalSyncRecord(key: .init(kind: .category, id: UUID()), attributes: ["name": .string("Rent"), "order": .integer(0)], links: [:])
        let fromANewerBuild = LocalSyncRecord(key: .init(kind: .transaction, id: UUID()),
                                              attributes: ["amount": .number(5), "fieldFromANewerBuild": .string("x")], links: [:])
        ledger.receive(.init(record: category, systemFields: Data()))
        ledger.receive(.init(record: fromANewerBuild, systemFields: Data()))

        let result = try store.reconcile(ledger)

        XCTAssertEqual(result.rejectedIncomingCount, 1)
        XCTAssertEqual(Array(result.ledger.inbox.keys), [fromANewerBuild.key.name])
        let categories: NSFetchRequest<dime.Category> = dime.Category.fetchRequest()
        XCTAssertEqual(try container.viewContext.count(for: categories), 1)
        XCTAssertEqual(try container.viewContext.count(for: Transaction.identifiersOnlyRequest), 0)
    }

    @available(iOS 17.0, *)
    func testDeletingICloudDataInSettingsStopsUploadsButKeepsLocalData() throws {
        let container = try makeContainer(named: "Purged")
        let transaction = Transaction(context: container.viewContext)
        transaction.id = UUID()
        transaction.amount = 8
        try container.viewContext.save()
        let store = LocalSyncStore(container: container)
        var ledger = LocalSyncLedger(account: "account")
        ledger.acknowledge(try copy(of: .transaction, from: store.reconcile(ledger).uploads))

        ledger.serverZoneDeletedByPerson()
        XCTAssertTrue(ledger.isUploadPaused)
        XCTAssertTrue(try store.reconcile(ledger).uploads.isEmpty)
        XCTAssertEqual(try container.viewContext.count(for: Transaction.identifiersOnlyRequest), 1)

        ledger.resumeUploads()
        XCTAssertEqual(try store.reconcile(ledger).uploads.count, 1)
    }

    @available(iOS 17.0, *)
    func testARecordThisBuildCantReadIsNeverUploadedOver() throws {
        let container = try makeContainer(named: "Unreadable")
        let transaction = Transaction(context: container.viewContext)
        transaction.id = UUID()
        transaction.amount = 8
        try container.viewContext.save()
        let store = LocalSyncStore(container: container)
        var ledger = LocalSyncLedger(account: "account")
        let local = try copy(of: .transaction, from: store.reconcile(ledger).uploads)

        ledger.keepUnreadable(.init(recordType: "DimeLocalRecord", payload: Data("{\"format\":2}".utf8), systemFields: Data()), named: local.record.key.name)
        XCTAssertTrue(try store.reconcile(ledger).uploads.isEmpty)

        // Once a readable copy arrives, the record syncs again.
        ledger.receive(local)
        XCTAssertNil(ledger.unreadable?[local.record.key.name])
    }

    @available(iOS 17.0, *)
    func testARowWithoutAnIDKeepsTheIDItWasUploadedUnder() throws {
        let container = try makeContainer(named: "Legacy")
        let transaction = Transaction(context: container.viewContext)
        transaction.amount = 3
        try container.viewContext.save()

        let uploaded = try copy(of: .transaction, from: LocalSyncStore(container: container).reconcile(LocalSyncLedger(account: "account")).uploads)

        container.viewContext.refreshAllObjects()
        let storedID: UUID? = transaction.id
        XCTAssertEqual(storedID, uploaded.record.key.id)
        let again = try copy(of: .transaction, from: LocalSyncStore(container: container).reconcile(LocalSyncLedger(account: "account")).uploads)
        XCTAssertEqual(again.record.key, uploaded.record.key)
    }

    private func copy(of kind: LocalSyncRecord.Kind, from records: [LocalSyncRecord]) throws -> LocalSyncLedger.ServerCopy {
        let record = try XCTUnwrap(records.first(where: { $0.key.kind == kind }))
        return LocalSyncLedger.ServerCopy(record: record, systemFields: Data())
    }

    private func makeContainer(named name: String) throws -> NSPersistentContainer {
        let container = NSPersistentContainer(name: "MainModel", managedObjectModel: DataController.shared.container.managedObjectModel)
        let description = NSPersistentStoreDescription(url: directory.appendingPathComponent("\(name).sqlite"))
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        container.persistentStoreDescriptions = [description]

        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }
        container.viewContext.automaticallyMergesChangesFromParent = true
        containers.append(container)
        return container
    }
}
