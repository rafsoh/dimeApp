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
