import CoreData
@testable import dime
import XCTest

final class SyncReliabilityTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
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
        XCTAssertEqual(firstRun.map(\.id), [SyncIdentity.nextOccurrence(after: id), SyncIdentity.nextOccurrence(after: SyncIdentity.nextOccurrence(after: id))])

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
        XCTAssertEqual(records.first?.category?.id, category.id)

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
        return container
    }
}
