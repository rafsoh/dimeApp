//
//  RepeatEndTests.swift
//  dimeTests
//
//  A repeat stops after its last payment, and changing or deleting one payment leaves the others as they are.
//

import CoreData
@testable import dime
import XCTest

final class RepeatEndTests: XCTestCase {
    private let data = DataController.shared
    private var note: String!
    private var calendar: Calendar { .current }
    private var context: NSManagedObjectContext { data.container.viewContext }

    override func setUpWithError() throws {
        note = "Loan \(UUID().uuidString)"
    }

    override func tearDownWithError() throws {
        for row in try rows() { context.delete(row) }
        try context.save()
    }

    // MARK: - Helpers

    private func rows() throws -> [Transaction] {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "note BEGINSWITH %@", note)
        return try context.fetch(request).filter { !$0.isDeleted }.sorted { $0.wrappedDate < $1.wrappedDate }
    }

    private func day(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day)))
    }

    private func daysFromToday(_ count: Int) throws -> Date {
        try XCTUnwrap(calendar.date(byAdding: .day, value: count, to: calendar.startOfDay(for: .now)))
    }

    /// Repeating is set by hand, so nothing is logged yet.
    @discardableResult
    private func makeLoan(on date: Date, type: Int = 1, every: Int = 1, end: Date? = nil) throws -> Transaction {
        let loan = data.insertTransaction(note: note, category: nil, income: false, amount: 100, currencyCode: "USD", date: date)
        loan.onceRecurring = true
        loan.setRecurrence(type: type, every: every, end: end.map { Recurrence.end(on: $0) })
        try context.save()
        return loan
    }

    private func assertDays(_ expected: [Date], repeating: Date?, file: StaticString = #filePath, line: UInt = #line) throws {
        let all = try rows()
        XCTAssertEqual(all.compactMap(\.day), expected, file: file, line: line)
        XCTAssertEqual(all.filter { $0.recurringType > 0 }.compactMap(\.day), [repeating].compactMap { $0 }, file: file, line: line)
    }

    // MARK: - Dates

    func testMonthEndsComeBackAfterAShortMonth() throws {
        var date = try day(2025, 1, 31)
        var days: [Int] = []
        for _ in 0 ..< 4 {
            date = try XCTUnwrap(Recurrence.date(after: date, type: 3, every: 1, monthDay: 31))
            days.append(calendar.component(.day, from: date))
        }
        XCTAssertEqual(days, [28, 31, 30, 31])
        // Moved to another day, it keeps to that one.
        XCTAssertEqual(Recurrence.monthDay(of: try day(2025, 2, 28), stored: 31), 31)
        XCTAssertEqual(Recurrence.monthDay(of: try day(2025, 2, 20), stored: 31), 20)
    }

    func testTheSummaryCountsTheFirstAndTheLast() throws {
        let summary = Recurrence.summary(from: try day(2025, 1, 5), through: Recurrence.end(on: try day(2025, 12, 5)), type: 3, every: 1)
        XCTAssertEqual(summary.count, 12)
        XCTAssertEqual(summary.last, try day(2025, 12, 5))
    }

    // MARK: - Becoming a transfer

    func testAnUpcomingPaymentBecomesATransferAndTheLoggedOneStays() throws {
        let savings = data.addAccount(named: note)
        defer {
            context.delete(savings)
            try? context.save()
        }
        let loan = try makeLoan(on: daysFromToday(-2), type: 2)

        let next = try XCTUnwrap(data.upcomingPaymentToChange(after: loan, repeats: true))
        let legs = data.saveTransfer(editing: next, from: .main, to: .account(savings), amount: 100, currencyCode: "USD", date: try daysFromToday(5), note: note, repeatType: 2)

        XCTAssertFalse(loan.isTransfer)
        XCTAssertEqual(loan.wrappedDate, try daysFromToday(-2))
        XCTAssertEqual(loan.recurringType, 0)
        XCTAssertEqual(legs.outgoing, next)
        XCTAssertEqual(legs.outgoing.wrappedDate, try daysFromToday(5))
        XCTAssertEqual(try rows().count, 3)
    }

    func testTurningOffAnUpcomingRepeatOnlyStopsIt() throws {
        let loan = try makeLoan(on: daysFromToday(-2), type: 2)
        XCTAssertNil(data.upcomingPaymentToChange(after: loan, repeats: false))
        try assertDays([daysFromToday(-2)], repeating: nil)
    }

    // MARK: - Logging

    func testNothingIsLoggedPastTheEnd() throws {
        _ = try makeLoan(on: daysFromToday(-5), end: daysFromToday(-3))
        data.updateRecurringTransactions()
        try assertDays([daysFromToday(-5), daysFromToday(-4), daysFromToday(-3)], repeating: nil)
        data.updateRecurringTransactions()
        XCTAssertEqual(try rows().count, 3)
    }

    func testTheEndGoesAlongWithTheRepeat() throws {
        let end = try daysFromToday(4)
        _ = try makeLoan(on: daysFromToday(-1), end: end)
        data.updateRecurringTransactions()
        let carrier = try XCTUnwrap(try rows().first { $0.recurringType > 0 })
        XCTAssertEqual(carrier.day, try daysFromToday(0))
        XCTAssertEqual(carrier.recurrenceEnd, Recurrence.end(on: end))
        XCTAssertEqual(carrier.paymentsLeft, 4)
        XCTAssertNil(try rows().first?.recurrenceEnd)
    }

    /// An older version on another device moves the repeat without its end.
    func testAnEndLeftBehindIsMovedBack() throws {
        let end = Recurrence.end(on: try daysFromToday(3))
        let old = try makeLoan(on: daysFromToday(-1), end: daysFromToday(3))
        old.recurringType = 0
        let newer = data.insertTransaction(note: note, category: nil, income: false, amount: 100, currencyCode: "USD", date: try daysFromToday(0))
        newer.onceRecurring = true
        newer.recurringType = 1
        newer.recurringCoefficient = 1
        try context.save()

        data.updateRecurringTransactions()
        XCTAssertEqual(newer.recurrenceEnd, end)
        XCTAssertNil(old.recurrenceEnd)
    }

    // MARK: - One payment and the others

    func testSplittingLeavesThisOneAlone() throws {
        let loan = try makeLoan(on: daysFromToday(0), type: 2, end: daysFromToday(30))
        let next = try XCTUnwrap(data.splitRecurrence(of: loan))
        next.amount = 150
        try context.save()
        try assertDays([daysFromToday(0), daysFromToday(7)], repeating: daysFromToday(7))
        XCTAssertEqual(loan.amount, 100)
        XCTAssertEqual(next.recurrenceEnd, Recurrence.end(on: try daysFromToday(30)))
    }

    func testDeletingOneKeepsTheRepeat() throws {
        data.deleteKeepingRecurrence(try makeLoan(on: daysFromToday(0), type: 2))
        try assertDays([daysFromToday(7)], repeating: daysFromToday(7))
    }

    // MARK: - Undoing a delete on the Mac

    func testARepeatThatWaitsForItsNextPaymentHasNotMovedOn() throws {
        let next = try XCTUnwrap(data.deleteKeepingRecurrence(try makeLoan(on: daysFromToday(0), type: 2)))
        let carrier = RepeatCarrier(next)
        XCTAssertFalse(carrier.hasMovedOn(in: context))
        XCTAssertEqual(carrier.current(in: context), next)
    }

    func testARepeatThatLoggedALaterPaymentHasMovedOn() throws {
        // Deleting the one from two days ago adds yesterday's, which then logs today's.
        let next = try XCTUnwrap(data.deleteKeepingRecurrence(try makeLoan(on: daysFromToday(-2))))
        let carrier = RepeatCarrier(next)
        data.updateRecurringTransactions()
        try assertDays([daysFromToday(-1), daysFromToday(0)], repeating: daysFromToday(0))
        XCTAssertTrue(carrier.hasMovedOn(in: context))
    }

    func testTheLastPaymentOfARepeatHasNotMovedOn() throws {
        let next = try XCTUnwrap(data.deleteKeepingRecurrence(try makeLoan(on: daysFromToday(0), type: 2, end: daysFromToday(8))))
        XCTAssertEqual(next.recurringType, 0)
        XCTAssertFalse(RepeatCarrier(next).hasMovedOn(in: context))
    }

    func testADeletedNextPaymentCountsUntilUndoBringsItBack() throws {
        let next = try XCTUnwrap(data.deleteKeepingRecurrence(try makeLoan(on: daysFromToday(0), type: 2)))
        let id = try XCTUnwrap(next.id)
        let carrier = RepeatCarrier(next)
        data.deleteTransaction(next)
        XCTAssertTrue(carrier.hasMovedOn(in: context))

        // Undo makes a new object with the same id.
        let restored = try makeLoan(on: daysFromToday(7), type: 2)
        restored.id = id
        try context.save()
        XCTAssertEqual(carrier.current(in: context), restored)
        XCTAssertFalse(carrier.hasMovedOn(in: context))
    }

    func testSkippingTheNextKeepsTheLoggedOne() throws {
        data.skipNextPayment(of: try makeLoan(on: daysFromToday(0), type: 2))
        try assertDays([daysFromToday(0), daysFromToday(14)], repeating: daysFromToday(14))
    }

    func testSkippingTheLastOneEndsIt() throws {
        data.skipNextPayment(of: try makeLoan(on: daysFromToday(0), type: 2, end: daysFromToday(8)))
        try assertDays([daysFromToday(0)], repeating: nil)
    }

    // MARK: - What's said about it

    func testAPastPaymentSaysWhenTheRepeatGoesOn() throws {
        let first = try makeLoan(on: daysFromToday(-2))
        data.updateRecurringTransactions()
        XCTAssertEqual(first.repeatRole(), .past(next: try daysFromToday(1)))
        let carrier = try XCTUnwrap(try rows().last)
        XCTAssertEqual(carrier.repeatRole(), .repeating)

        data.stopRecurring(carrier)
        XCTAssertEqual(first.repeatRole(), .past(next: nil))
    }

    func testATaggedPaymentStillSaysWhenTheRepeatGoesOn() throws {
        let first = try makeLoan(on: daysFromToday(-2))
        data.updateRecurringTransactions()
        first.note = note + " #japan"
        XCTAssertEqual(first.repeatRole(), .past(next: try daysFromToday(1)))
    }

    /// The ones in between when several were due at once never carried the repeat.
    func testAPaymentLoggedWhileCatchingUpSaysWhenTheRepeatGoesOn() throws {
        try makeLoan(on: daysFromToday(-28), type: 2, every: 2)
        data.updateRecurringTransactions()
        let payments = try rows()
        try assertDays([daysFromToday(-28), daysFromToday(-14), daysFromToday(0)], repeating: daysFromToday(0))
        for payment in payments.dropLast() {
            XCTAssertEqual(payment.repeatRole(), .past(next: try daysFromToday(14)))
        }
    }

    func testTheLastPaymentHasNoneAfterIt() throws {
        let loan = try makeLoan(on: daysFromToday(0), end: daysFromToday(1))
        XCTAssertEqual(loan.repeatRole(), .repeating)
        XCTAssertEqual(loan.repeatRole(upcoming: true), .last)
        let single = data.insertTransaction(note: note, category: nil, income: false, amount: 1, currencyCode: "USD", date: .now)
        XCTAssertEqual(single.repeatRole(), .none)
    }

    func testEveryRoleSaysWhatHappensToTheOthers() {
        XCTAssertEqual(RepeatNote.deleting(.repeating, isTransfer: false), RepeatNote.asks)
        XCTAssertEqual(RepeatNote.deleting(.past(next: nil), isTransfer: false), String(localized: "Only this payment is deleted."))
        XCTAssertEqual(RepeatNote.editing(.past(next: nil), repeats: false, asksOnSave: true), String(localized: "Only this payment changes."))
        XCTAssertEqual(RepeatNote.editing(.repeating, repeats: false, asksOnSave: true), RepeatNote.laterPaymentsStop)
        XCTAssertNil(RepeatNote.editing(.repeating, repeats: true, asksOnSave: true))
        XCTAssertNil(RepeatNote.editing(.none, repeats: false, asksOnSave: false))
    }

    // MARK: - The same payment logged on two devices

    /// Logs what's due from `source` as another device would, before this device's own payments reach it. The rows
    /// it logged are held back until the returned closure runs, as an iCloud import brings them in.
    private func logOnAnotherDevice(from source: Transaction, _ log: (Transaction) -> [Transaction]) throws -> () throws -> [Transaction] {
        let names = Array(source.entity.attributesByName.keys)
        let before = source.dictionaryWithValues(forKeys: names)
        let logged = log(source)
        let values = logged.map { $0.dictionaryWithValues(forKeys: names) }
        logged.forEach(context.delete)
        source.setValuesForKeys(before)
        try context.save()

        return { [context] in
            let rows = values.map { values -> Transaction in
                let row = Transaction(context: context)
                row.setValuesForKeys(values)
                return row
            }
            try context.save()
            return rows
        }
    }

    private func catchUp(_ source: Transaction) -> [Transaction] {
        var logged: [Transaction] = []
        data.updateRecurringTransaction(transaction: source) { logged.append($0) }
        return logged
    }

    /// What opening Dime or an import does, with the check for copies that follows it run at once.
    private func settle() {
        data.updateRecurringTransactions()
        data.removeRepeatedOccurrences()
    }

    func testTheCheckInTheBackgroundRemovesACopy() throws {
        let loan = try makeLoan(on: daysFromToday(-7), type: 2)
        let arrive = try logOnAnotherDevice(from: loan, catchUp)
        data.updateRecurringTransactions()
        _ = try arrive()

        // Asked twice, as imports come in bursts.
        data.checkForRepeatedOccurrences()
        data.checkForRepeatedOccurrences()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in (try? rows().count) == 2 }, object: nil)
        wait(for: [removed], timeout: 10)
        try assertDays([daysFromToday(-7), daysFromToday(0)], repeating: daysFromToday(0))
    }

    func testAPaymentLoggedOnTwoDevicesIsKeptOnce() throws {
        let loan = try makeLoan(on: daysFromToday(-7), type: 2)
        let arrive = try logOnAnotherDevice(from: loan, catchUp)
        data.updateRecurringTransactions()
        _ = try arrive()
        XCTAssertEqual(try rows().count, 3)

        settle()
        try assertDays([daysFromToday(-7), daysFromToday(0)], repeating: daysFromToday(0))
    }

    /// Whichever device's copy has the lower id, that one stays, so two devices never delete one each.
    func testEveryDeviceKeepsTheSameCopy() throws {
        for swaps in [false, true] {
            for row in try rows() { context.delete(row) }
            let loan = try makeLoan(on: daysFromToday(-1))
            let arrive = try logOnAnotherDevice(from: loan, catchUp)
            let mine = try XCTUnwrap(catchUp(loan).first)
            let theirs = try XCTUnwrap(try arrive().first)
            if swaps { (mine.id, theirs.id) = (theirs.id, mine.id) }
            try context.save()

            let ids = try [mine, theirs].map { try XCTUnwrap($0.id.flatMap(OccurrenceID.init)) }
            XCTAssertEqual(ids[0].key, ids[1].key)
            XCTAssertNotEqual(ids[0].id, ids[1].id)
            let lowest = try XCTUnwrap(ids.min { $0.order < $1.order })

            settle()
            XCTAssertEqual(try rows().last?.id, lowest.id)
        }
    }

    /// One device logged a single payment, the other caught up on three a few days later.
    func testDevicesThatCaughtUpOnDifferentDaysAgree() throws {
        for keepsTheOneBehind in [false, true] {
            for row in try rows() { context.delete(row) }
            let loan = try makeLoan(on: daysFromToday(-3), end: daysFromToday(5))
            let arrive = try logOnAnotherDevice(from: loan) { source in
                [data.splitRecurrence(of: source)].compactMap { $0 }
            }
            let mine = catchUp(loan)
            let behind = try XCTUnwrap(try arrive().first)
            let ahead = try XCTUnwrap(mine.first)
            let behindIsLower = try XCTUnwrap(behind.id.flatMap(OccurrenceID.init)).order < XCTUnwrap(ahead.id.flatMap(OccurrenceID.init)).order
            if behindIsLower != keepsTheOneBehind { (behind.id, ahead.id) = (ahead.id, behind.id) }
            try context.save()

            settle()
            try assertDays([daysFromToday(-3), daysFromToday(-2), daysFromToday(-1), daysFromToday(0)], repeating: daysFromToday(0))
            XCTAssertEqual(try rows().last?.recurrenceEnd, Recurrence.end(on: try daysFromToday(5)))
        }
    }

    /// The other device's payment arrived before the news that the one before it stopped repeating.
    func testAPaymentAlreadyHereIsNotLoggedAgain() throws {
        let loan = try makeLoan(on: daysFromToday(-2))
        _ = catchUp(loan)
        loan.setRecurrence(type: 1, every: 1, end: nil)
        try context.save()

        settle()
        try assertDays([daysFromToday(-2), daysFromToday(-1), daysFromToday(0)], repeating: daysFromToday(0))
    }

    func testAnEditedCopyIsLeftWithTheOther() throws {
        let loan = try makeLoan(on: daysFromToday(-7), type: 2)
        let arrive = try logOnAnotherDevice(from: loan, catchUp)
        let mine = try XCTUnwrap(catchUp(loan).first)
        mine.note = note + " 7/12"
        try context.save()
        _ = try arrive()

        settle()
        XCTAssertEqual(Set(try rows().filter { $0 != loan }.map(\.wrappedNote)), [note, note + " 7/12"])
    }

    /// Without a later payment, a copy that stopped may have been stopped by hand or be waiting for the next one.
    func testCopiesThatDisagreeAboutTheRepeatWait() throws {
        let loan = try makeLoan(on: daysFromToday(0), type: 2)
        let arrive = try logOnAnotherDevice(from: loan) { [data.splitRecurrence(of: $0)].compactMap { $0 } }
        let mine = try XCTUnwrap(data.splitRecurrence(of: loan))
        data.stopRecurring(mine)
        _ = try arrive()

        settle()
        XCTAssertEqual(try rows().count, 3)
    }

    func testLookalikePaymentsAreNeverRemoved() throws {
        let first = try makeLoan(on: daysFromToday(-1))
        let second = try makeLoan(on: daysFromToday(-1))
        settle()
        XCTAssertEqual(try rows().count, 4)

        // Logged by an earlier version, with ids of their own or the same id twice.
        let shared = UUID()
        for id in [UUID(), UUID(), shared, shared] {
            let old = data.insertTransaction(note: note, category: nil, income: false, amount: 100, currencyCode: "USD", date: try daysFromToday(0))
            old.onceRecurring = true
            old.id = id
        }
        try context.save()
        settle()
        XCTAssertEqual(try rows().count, 8)
        XCTAssertFalse(first.isGone || second.isGone)
        XCTAssertNil(OccurrenceID(UUID()))
        XCTAssertNil(OccurrenceID(DataController.occurrenceTransferID(of: UUID(), on: .now)))
    }

    // MARK: - Backups

    /// A version that doesn't know about ends would go on forever, so it has to refuse the file.
    func testABackupKeepsTheEndAndNeedsTheNewVersion() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let end = Recurrence.end(on: try daysFromToday(60))
        let loan = try makeLoan(on: daysFromToday(0), type: 3, end: daysFromToday(60))
        let store = BackupStore(directory: directory)
        let backup = try store.write(from: context)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: backup.url)) as? [String: Any])
        XCTAssertEqual(json["version"] as? Int, 6)

        data.delete(loan)
        XCTAssertEqual(try rows().count, 0)
        _ = try store.restore(backup, into: context)
        XCTAssertEqual(try rows().first?.recurrenceEnd, end)
    }
}
