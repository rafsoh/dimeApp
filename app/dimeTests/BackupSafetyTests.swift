//
//  BackupSafetyTests.swift
//  dimeTests
//
//  What the Mac relies on: no restore is offered for entries deleted on another device, and the backup being
//  restored outlives the fresh one made first.
//

import CoreData
@testable import dime
import XCTest

final class BackupSafetyTests: XCTestCase {
    private var directory: URL!
    private var saved: [String: Any] = [:]
    private let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")!
    private let keys = [DataController.lastBulkDeletionKey, DataController.deletedSinceBackupKey, "handledRestoreSuggestion"] // The Mac puts its own prefix before these.

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // This device deleted nothing itself, as when an iPhone's deletions arrive through iCloud.
        for key in keys {
            saved[key] = defaults.object(forKey: key)
            defaults.removeObject(forKey: key)
        }
    }

    override func tearDownWithError() throws {
        for key in keys { defaults.set(saved[key], forKey: key) }
        try? FileManager.default.removeItem(at: directory)
    }

    /// A manager whose newest backup has far more transactions than the store.
    private func managerAfterDeletionsElsewhere() throws -> BackupManager {
        let count = try XCTUnwrap(DataController.shared.readableTransactionCount())
        let name = "backup-\(Int(Date.now.timeIntervalSince1970) - 3_600)-\(count * 3 + 20).json"
        try Data("{}".utf8).write(to: directory.appendingPathComponent(name))
        return BackupManager(dataController: .shared, store: BackupStore(directory: directory))
    }

    // Why the Mac turns offers off: the check can't tell another device's deletions from a loss.
    func testDeletionsOnAnotherDeviceLookLikeALoss() throws {
        let manager = try managerAfterDeletionsElsewhere()
        manager.checkForMissingData()
        XCTAssertNotNil(manager.suggestedRestore)
    }

    func testNothingIsOfferedWithOffersOff() throws {
        let manager = try managerAfterDeletionsElsewhere()
        manager.offersRestores = false
        manager.checkForMissingData()
        XCTAssertNil(manager.suggestedRestore)
        XCTAssertNil(manager.unrecoverableLoss)
    }

    // Restoring waits on this gate, so a first sync that's still running can't have its entries added twice.
    func testRestoringWaitsForAFirstSync() {
        var gate = RecurringGenerationGate(isSyncEnabled: true)
        XCTAssertFalse(gate.isOpen)
        gate.syncEventFinished(isImport: false, succeeded: true, isNetworkError: false)
        XCTAssertFalse(gate.isOpen, "Finishing setup isn't having the data")
        gate.syncEventFinished(isImport: true, succeeded: false, isNetworkError: true)
        XCTAssertFalse(gate.isOpen, "A download that failed on the network isn't having the data")
        gate.syncEventFinished(isImport: true, succeeded: true, isNetworkError: false)
        XCTAssertTrue(gate.isOpen)
    }

    /// Backs up a repeating entry, lets `meanwhile` happen to it, restores, then runs the pass that logs what's due.
    private func liveSchedulesAndRows(repeatingFrom date: Date, meanwhile: (Transaction) throws -> Void) throws -> (live: Int, rowsAdded: Int, stopped: Int) {
        let data = DataController.shared
        let context = data.container.viewContext
        let note = "Rent \(UUID().uuidString)"
        let rows: () throws -> [Transaction] = {
            let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
            request.predicate = NSPredicate(format: "note == %@", note)
            return try context.fetch(request)
        }
        defer {
            for row in (try? rows()) ?? [] { context.delete(row) }
            try? context.save()
        }

        // Repeating is set by hand, so nothing is logged before the backup.
        let rent = data.insertTransaction(note: note, category: nil, income: false, amount: 900, currencyCode: "USD", date: date)
        rent.onceRecurring = true
        rent.recurringType = 3
        rent.recurringCoefficient = 1
        try context.save()
        let store = BackupStore(directory: directory)
        let backup = try store.write(from: context)

        try meanwhile(rent)
        let before = try rows().count
        let restored = try store.restore(backup, into: context)
        try context.save()
        data.updateRecurringTransactions()

        let after = try rows()
        return (after.filter { $0.recurringType > 0 }.count, after.count - before, restored.stoppedRepeating)
    }

    private func monthsAgo(_ count: Int) throws -> Date {
        let day = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -3, to: .now))
        return try XCTUnwrap(Calendar.current.date(byAdding: .month, value: -count, to: day))
    }

    // The schedule had moved on to a newer entry, so the old one must not start a second.
    func testRestoringADeletedRepeatingEntryLogsNothingExtra() throws {
        let result = try liveSchedulesAndRows(repeatingFrom: monthsAgo(3)) { rent in
            DataController.shared.updateRecurringTransactions()
            XCTAssertEqual(rent.recurringType, 0)
            DataController.shared.delete(rent)
        }
        XCTAssertEqual(result.rowsAdded, 1)
        XCTAssertEqual(result.live, 1)
        XCTAssertEqual(result.stopped, 1)
    }

    func testRestoringACancelledRepeatingEntryLogsNothingExtra() throws {
        let result = try liveSchedulesAndRows(repeatingFrom: monthsAgo(3)) { DataController.shared.delete($0) }
        XCTAssertEqual(result.rowsAdded, 1)
        XCTAssertEqual(result.live, 0)
        XCTAssertEqual(result.stopped, 1)
    }

    func testRestoringAScheduleThatIsNotDueKeepsIt() throws {
        let result = try liveSchedulesAndRows(repeatingFrom: monthsAgo(0)) { DataController.shared.delete($0) }
        XCTAssertEqual(result.rowsAdded, 1)
        XCTAssertEqual(result.live, 1)
        XCTAssertEqual(result.stopped, 0)
    }

    // MARK: Whether everything from iCloud is here

    /// Signed in, set up and quiet, with a store that an earlier launch already filled.
    private var settled: RestoreReadiness {
        RestoreReadiness(isSyncEnabled: true, isMirroring: true, importState: .imported, hasSetUpThisLaunch: true, isGateOpen: true)
    }

    func testRestoringIsAllowedOnceSyncHasSettled() {
        XCTAssertEqual(settled.answer, .ready, "CloudKit often runs no import when nothing changed")

        var fresh = RestoreReadiness(isSyncEnabled: true, isMirroring: true, importState: .incomplete, hasSetUpThisLaunch: true)
        XCTAssertEqual(fresh.answer, .waiting)
        fresh.hasImportedThisLaunch = true
        XCTAssertEqual(fresh.answer, .ready)
    }

    // Turning sync off doesn't make a half-filled store whole.
    func testTurningSyncOffDoesNotHideAnIncompleteStore() {
        func answer(_ state: RestoreReadiness.ImportState, syncEnabled: Bool) -> RestoreReadiness.Answer {
            RestoreReadiness(isSyncEnabled: syncEnabled, isMirroring: false, importState: state, isGateOpen: true).answer
        }
        XCTAssertEqual(answer(.incomplete, syncEnabled: false), .mayDuplicate)
        XCTAssertEqual(answer(.imported, syncEnabled: false), .ready)
        XCTAssertEqual(answer(.never, syncEnabled: false), .ready)

        // Signed out of iCloud with sync on. One that never synced has nothing on its way.
        XCTAssertEqual(answer(.incomplete, syncEnabled: true), .waiting)
        XCTAssertEqual(answer(.imported, syncEnabled: true), .waiting)
        XCTAssertEqual(answer(.never, syncEnabled: true), .ready)
    }

    func testRestoringWaitsWhileTheStoreMayBeIncomplete() {
        func answer(_ change: (inout RestoreReadiness) -> Void) -> RestoreReadiness.Answer {
            var readiness = settled
            change(&readiness)
            return readiness.answer
        }
        XCTAssertEqual(answer { $0.hasImportedThisLaunch = true; $0.hasIncomingProblem = true }, .waiting)
        XCTAssertEqual(answer { $0.hasImportedThisLaunch = true; $0.isReceiving = true }, .waiting)
        XCTAssertEqual(answer { $0.importState = .incomplete }, .waiting, "The minute ran out on a store this account never filled")
        XCTAssertEqual(answer { $0.isGateOpen = false }, .waiting)
        XCTAssertEqual(answer { $0.hasSetUpThisLaunch = false }, .waiting)
    }

    func testTheBackupBeingRestoredIsNotPruned() throws {
        let store = BackupStore(directory: directory)
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = DataController.shared.container.persistentStoreCoordinator
        let now = Date.now
        // Many from one old day: the oldest of them is neither recent, the newest of its day nor the fullest.
        for minute in 0 ..< 10 {
            let seconds = Int(now.timeIntervalSince1970) - 40 * 86_400 + minute * 60
            try Data("{}".utf8).write(to: directory.appendingPathComponent("backup-\(seconds)-\(minute).json"))
        }
        let chosen = try XCTUnwrap(store.list().last)
        let keepsChosen = { store.list().contains { $0.url.lastPathComponent == chosen.url.lastPathComponent } }

        try store.write(from: context, at: now, keeping: chosen.url)
        XCTAssertTrue(keepsChosen())
        // Without being kept on purpose, it goes, so the check above means something.
        try store.write(from: context, at: now.addingTimeInterval(60))
        XCTAssertFalse(keepsChosen())
    }
}
