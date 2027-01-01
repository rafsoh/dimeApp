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
    private let readCopiesKey = "backups.importedSnapshots"
    private let copyBackupsKey = "backups.fromPreMigrationCopies"
    // The Mac puts its own prefix before these.
    private let keys = [DataController.lastBulkDeletionKey, DataController.deletedSinceBackupKey, "handledRestoreSuggestion",
                        DataController.deletedSinceCopyKey, "backups.importedSnapshots", "backups.fromPreMigrationCopies"]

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

    // MARK: Pre-migration copies

    private let earlierUpdate = 1_700_000_000
    private let latestUpdate = 1_701_000_000

    @discardableResult
    private func addBackup(at seconds: Int, count: Int) throws -> String {
        let name = "backup-\(seconds)-\(count).json"
        try Data("{}".utf8).write(to: directory.appendingPathComponent(name))
        return name
    }

    private func copyName(at seconds: Int) -> String {
        "Main-\(seconds).sqlite"
    }

    /// What the check offers with a newer backup that matches the store, so only the copy check can offer anything.
    private func offeredCopy() throws -> String? {
        let count = try XCTUnwrap(DataController.shared.readableTransactionCount())
        try addBackup(at: latestUpdate + 3_600, count: count)
        let manager = BackupManager(dataController: .shared, store: BackupStore(directory: directory))
        manager.checkForMissingData()
        return manager.suggestedRestore?.backup.url.lastPathComponent
    }

    private var farMore: Int {
        (DataController.shared.readableTransactionCount() ?? 0) * 3 + 20
    }

    func testTheLatestCopyIsOfferedAfterALoss() throws {
        let copy = try addBackup(at: latestUpdate, count: farMore)
        defaults.set([copyName(at: earlierUpdate), copyName(at: latestUpdate)], forKey: readCopiesKey)
        defaults.set([copy], forKey: copyBackupsKey)

        XCTAssertEqual(try offeredCopy(), copy)
    }

    // A copy with no transactions writes no backup, but making it still reset the count of deletes. The store was
    // then compared with an earlier update's copy, and what the person had deleted read as missing (DIME-IOS-6A).
    func testAnEmptyLatestCopyDoesNotBringBackAnEarlierOne() throws {
        let earlier = try addBackup(at: earlierUpdate, count: farMore)
        defaults.set([copyName(at: earlierUpdate), copyName(at: latestUpdate)], forKey: readCopiesKey)
        defaults.set([earlier], forKey: copyBackupsKey)
        defaults.set(0, forKey: DataController.deletedSinceCopyKey)

        XCTAssertNil(try offeredCopy())
        XCTAssertTrue(BackupStore(directory: directory).list().contains { $0.url.lastPathComponent == earlier }, "It can still be restored from Settings")
    }

    // Pruning keeps the fullest backup, so an earlier update's copy can outlive the latest one's.
    func testAPrunedLatestCopyDoesNotBringBackAnEarlierOne() throws {
        let count = try XCTUnwrap(DataController.shared.readableTransactionCount())
        let earlier = try addBackup(at: earlierUpdate, count: farMore)
        let pruned = "backup-\(latestUpdate)-\(count).json"
        defaults.set([copyName(at: earlierUpdate), copyName(at: latestUpdate)], forKey: readCopiesKey)
        defaults.set([earlier, pruned], forKey: copyBackupsKey)

        XCTAssertNil(try offeredCopy())
    }

    // The newest backup is still compared when the latest copy was empty.
    func testAnEmptyLatestCopyLeavesTheNewestBackupCheckAlone() throws {
        let earlier = try addBackup(at: earlierUpdate, count: farMore)
        defaults.set([copyName(at: earlierUpdate), copyName(at: latestUpdate)], forKey: readCopiesKey)
        defaults.set([earlier], forKey: copyBackupsKey)

        let manager = BackupManager(dataController: .shared, store: BackupStore(directory: directory))
        manager.checkForMissingData()
        XCTAssertEqual(manager.suggestedRestore?.backup.url.lastPathComponent, earlier)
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
