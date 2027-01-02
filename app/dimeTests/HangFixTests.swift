//
//  HangFixTests.swift
//  dimeTests
//

@testable import dime
import XCTest

final class WidgetReloaderTests: XCTestCase {
    /// DIME-IOS-92: WidgetKit's reload blocked the main thread for over 10 seconds.
    func testReloadsOffTheMainThreadAndCoalescesBursts() {
        let reloaded = expectation(description: "reloaded")
        let lock = NSLock()
        var onMain: [Bool] = []

        let reloader = WidgetReloader(coalescingDelay: 0.1) {
            lock.lock()
            onMain.append(Thread.isMainThread)
            lock.unlock()
            reloaded.fulfill()
        }

        XCTAssertTrue(Thread.isMainThread)
        for _ in 0 ..< 20 {
            reloader.reloadAll()
        }

        wait(for: [reloaded], timeout: 2)
        // Long enough for a second reload, were there to be one.
        Thread.sleep(forTimeInterval: reloader.coalescingDelay * 3)

        lock.lock()
        defer { lock.unlock() }
        XCTAssertEqual(onMain, [false])
    }

    func testFlushRunsAWaitingReloadAtOnce() {
        let reloaded = expectation(description: "reloaded")
        let reloader = WidgetReloader(coalescingDelay: 30) {
            reloaded.fulfill()
        }

        reloader.reloadAll()
        reloader.flush()

        wait(for: [reloaded], timeout: 5)
    }

    func testFlushWithNothingWaitingDoesNothing() {
        let reloaded = expectation(description: "reloaded")
        reloaded.isInverted = true
        let reloader = WidgetReloader(coalescingDelay: 0.05) {
            reloaded.fulfill()
        }

        reloader.flush()

        wait(for: [reloaded], timeout: 0.3)
    }
}

final class UpcomingOrderTests: XCTestCase {
    private struct Item: Equatable {
        let name: String
        let date: Date
    }

    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func item(_ name: String, days: Double) -> Item {
        Item(name: name, date: now.addingTimeInterval(days * 86_400))
    }

    /// DIME-IOS-98: the sort worked out each one's next date on every comparison.
    func testAsksForEachDateOnceAndSortsLatestFirst() {
        let items = (0 ..< 200).map { item("\($0)", days: Double(($0 * 37) % 200)) }
        var asked = 0

        let ordered = UpcomingOrder.ordered(items, before: nil) { item -> Date in
            asked += 1
            return item.date
        }

        XCTAssertEqual(asked, items.count)
        XCTAssertEqual(ordered, items.sorted { $0.date > $1.date })
    }

    func testLimitedModeKeepsOnlyThoseBeforeTheCutoff() {
        let cutoff = now.addingTimeInterval(14 * 86_400)
        let items = [item("soon", days: 1), item("at cutoff", days: 14), item("later", days: 30), item("next week", days: 7)]

        let ordered = UpcomingOrder.ordered(items, before: cutoff, date: \.date)

        XCTAssertEqual(ordered.map(\.name), ["next week", "soon"])
    }
}

final class SharedFormatterTests: XCTestCase {
    func testBudgetAmountsMatchAFreshFormatter() {
        func fresh(_ value: Double, digits: Int) -> String? {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.minimumFractionDigits = digits
            formatter.maximumFractionDigits = digits
            return formatter.string(from: NSNumber(value: value))
        }
        let cents = BudgetFormatter(layout: CurrencyLayout.of("USD"), showCents: true)
        let whole = BudgetFormatter(layout: CurrencyLayout.of("USD"), showCents: false)

        XCTAssertEqual(cents.number(12.5), fresh(12.5, digits: 2))
        XCTAssertEqual(cents.number(-12.5), fresh(12.5, digits: 2))
        XCTAssertEqual(cents.number(12, trimWhole: true), fresh(12, digits: 0))
        XCTAssertEqual(cents.number(1234.5), fresh(1234.5, digits: 0))
        XCTAssertEqual(whole.number(12.5), fresh(12.5, digits: 0))
    }

    func testDueDaysMatchAFreshFormatter() {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.formattingContext = .beginningOfSentence

        for days in [0, 1, 3, 30, 3] {
            XCTAssertEqual(RecurringPayment.due(inDays: days), formatter.localizedString(from: DateComponents(day: days)))
        }
    }
}
