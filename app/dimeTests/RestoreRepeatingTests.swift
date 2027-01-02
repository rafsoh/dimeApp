//
//  RestoreRepeatingTests.swift
//  dimeTests
//

import CoreData
@testable import dime
import XCTest

// A restored repeating entry must not log every occurrence since the backup.
final class RestoreRepeatingTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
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

    func testRestoringAnEntryDeletedWhileItsRepeatWentOnKeepsOneRepeat() throws {
        let result = try liveSchedulesAndRows(repeatingFrom: monthsAgo(0)) { rent in
            XCTAssertNotNil(DataController.shared.deleteKeepingRecurrence(rent))
        }
        XCTAssertEqual(result.rowsAdded, 1)
        XCTAssertEqual(result.live, 1)
        XCTAssertEqual(result.stopped, 1)
    }

    func testRestoringAScheduleThatIsNotDueKeepsIt() throws {
        let result = try liveSchedulesAndRows(repeatingFrom: monthsAgo(0)) { DataController.shared.delete($0) }
        XCTAssertEqual(result.rowsAdded, 1)
        XCTAssertEqual(result.live, 1)
        XCTAssertEqual(result.stopped, 0)
    }
}
