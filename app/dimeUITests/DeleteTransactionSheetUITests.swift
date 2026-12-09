import XCTest

/// Deleting a transaction from its own sheet must close that sheet once. It used to close, open again empty
/// for the deleted transaction, then close, whether it was opened from the Log or from Insights.
final class DeleteTransactionSheetUITests: XCTestCase {
    private var app: XCUIApplication!
    private var launchedAt = Date()

    override func setUp() {
        super.setUp()
        // Each check reports on its own, and the log shows what the screen held after a failure.
        continueAfterFailure = true
    }

    override func tearDown() {
        app?.terminate()
        app = nil
        super.tearDown()
    }

    private func launch(_ extraArguments: [String] = []) {
        app = XCUIApplication()
        // A seeded in-memory store (see DemoDataset), and the count of transaction sheets shown (UITestProbe).
        // The first test on a fresh simulator is Dime's first launch, whose welcome flow would cover the screen:
        // the regular iPhone's UI tests run on one that nothing has opened Dime on yet.
        app.launchArguments = ["-demoData", "minimal", "-uiTestProbe", "-skipOnboarding"] + extraArguments
        app.launch()
        launchedAt = Date()
    }

    private func rows(_ note: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", note + ","))
    }

    /// The row on screen: a tab that isn't showing can keep its rows in the tree.
    private func visibleRow(_ note: String, timeout: TimeInterval) -> XCUIElement? {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            let matches = rows(note).allElementsBoundByIndex
            if let row = matches.first(where: { $0.isHittable }) {
                return row
            }
        } while Date() < end
        return nil
    }

    private var deleteButton: XCUIElement {
        app.buttons["delete transaction"].firstMatch
    }

    private var sheetAppearances: Int? {
        let label = app.staticTexts["transactionSheetAppearances"].firstMatch
        guard label.waitForExistence(timeout: 5) else { return nil }
        return Int(label.label)
    }

    /// A UITestProbeLabel value, if it's on screen.
    private func probe(_ identifier: String) -> String? {
        let label = app.staticTexts[identifier].firstMatch
        return label.exists ? label.label : nil
    }

    private var loggedUnansweredScreen = false

    /// Opens the row's sheet, deletes the transaction from it, and checks the sheet closed once and stayed closed.
    private func deleteFromSheet(_ note: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let transaction = visibleRow(note, timeout: 15) else {
            XCTFail("\(note) isn't listed", file: file, line: line)
            return
        }

        settle(transaction)
        deleteFromSheet(opening: { transaction.tap() }, file: file, line: line)
        XCTAssertNil(visibleRow(note, timeout: 0), "\(note) is still listed after deleting", file: file, line: line)
    }

    /// Waits for the app to have been up two seconds and for the row to stay where it is. A tap as soon as the
    /// row could be hit after launch opened nothing most often; taps after this wait still sometimes do (see
    /// `deleteFromSheet(opening:)`).
    private func settle(_ row: XCUIElement) {
        let wait = 2 - Date().timeIntervalSince(launchedAt)
        if wait > 0 {
            Thread.sleep(forTimeInterval: wait)
        }

        var frame = row.frame
        for _ in 0 ..< 10 {
            Thread.sleep(forTimeInterval: 0.3)
            let now = row.frame
            if now == frame { break }
            frame = now
        }
    }

    /// The Insights tab's Largest expenses card.
    private var largestExpensesCard: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Largest expenses")).firstMatch
    }

    /// Whether the row is on screen clear of the header and of the floating bars at the bottom, where a tap would
    /// land on them instead.
    private func isClearlyVisible(_ note: String) -> Bool {
        let bottom = app.frame.maxY - 160
        return rows(note).allElementsBoundByIndex.contains { row in
            row.isHittable && row.frame.minY > 120 && row.frame.maxY < bottom
        }
    }

    /// Waits for `-insightsScroll largest` to bring the row into view, clear of the bars, rather than swiping a
    /// set number of times. If the row still isn't clear, it drags the page in its margin, beside `card`, outside
    /// the cards' buttons, a little at a time so the row can't be skipped over.
    private func scroll(toRow note: String, beside card: XCUIElement) -> Bool {
        let end = Date().addingTimeInterval(10)
        while !isClearlyVisible(note), Date() < end {
            Thread.sleep(forTimeInterval: 0.5)
        }

        let height = app.frame.height
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let x = max(4, card.frame.minX / 2)
        for _ in 0 ..< 12 where !isClearlyVisible(note) {
            log("Dragging the page: Largest expenses card at \(card.frame)")
            let start = origin.withOffset(CGVector(dx: x, dy: height * 0.7))
            start.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: x, dy: height * 0.4)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }

        // A tap while the page still moves only stops it.
        var frame = card.frame
        for _ in 0 ..< 10 {
            Thread.sleep(forTimeInterval: 0.3)
            let now = card.frame
            if now == frame { break }
            frame = now
        }
        return isClearlyVisible(note)
    }

    private func deleteFromSheet(opening open: () -> Void, file: StaticString = #filePath, line: UInt = #line) {
        let before = sheetAppearances ?? 0
        let rowTapsBefore = probe("transactionRowTaps").flatMap { Int($0) }

        var tappedAfter = Date().timeIntervalSince(launchedAt)
        open()
        // On the runners a tap on a row now and then opens nothing at all: no sheet appears, the row is where it
        // was, and a second tap opens it. These tests are about what deleting does, so a tap that showed no sheet
        // is made again, and logged so it can still be counted. A sheet that never opens still fails.
        if !deleteButton.waitForExistence(timeout: 6), sheetAppearances == before {
            // Row taps tells whether the row's tap gesture answered; the sheet's item, whether it was then set.
            let taps = "row taps \(rowTapsBefore.map(String.init) ?? "?") -> \(probe("transactionRowTaps") ?? "unreadable")"
            let item = "sheet item \(probe("transactionToEdit") ?? "unreadable")"
            log(String(format: "UNANSWERED TAP: tapped %.1fs after launch, no sheet appeared (%@, %@); tapping again", tappedAfter, taps, item))
            if !loggedUnansweredScreen {
                loggedUnansweredScreen = true
                logScreen()
            }
            tappedAfter = Date().timeIntervalSince(launchedAt)
            open()
        }
        guard deleteButton.waitForExistence(timeout: 10) else {
            XCTFail("The transaction sheet didn't open", file: file, line: line)
            log(String(format: "tapped %.1fs after launch; sheets shown %ld -> %@", tappedAfter, before, sheetAppearances.map(String.init) ?? "unreadable"))
            logScreen()
            return
        }

        deleteButton.tap()
        let confirm = app.buttons["Delete"].firstMatch
        guard confirm.waitForExistence(timeout: 5) else {
            XCTFail("The delete confirmation didn't open", file: file, line: line)
            logScreen()
            return
        }
        confirm.tap()

        // Watch for a while: the sheet must go away and not come back.
        var closed = false
        var reopened = false
        var timeline: [String] = []
        var lastState: Bool?
        let start = Date()
        let end = start.addingTimeInterval(8)
        while Date() < end {
            let isOpen = deleteButton.exists
            if isOpen != lastState {
                timeline.append(String(format: "%.2fs %@", Date().timeIntervalSince(start), isOpen ? "open" : "closed"))
                lastState = isOpen
            }
            if !isOpen {
                closed = true
            } else if closed {
                reopened = true
            }
        }

        let stillOpen = deleteButton.exists
        let after = sheetAppearances
        log("sheet after deleting: \(timeline.joined(separator: ", ")); appearances \(before) -> \(after.map(String.init) ?? "unreadable")")

        XCTAssertTrue(closed, "The transaction sheet didn't close after deleting", file: file, line: line)
        XCTAssertFalse(reopened, "The transaction sheet opened again after deleting", file: file, line: line)
        XCTAssertFalse(stillOpen, "A transaction sheet is still open after deleting", file: file, line: line)
        XCTAssertEqual(after, before + 1, "The transaction sheet appeared \((after ?? 0) - before) times for one tap", file: file, line: line)

        if !closed || reopened || stillOpen || after != before + 1 {
            logScreen()
        }
    }

    /// Lines CI prints from the test log (see ios.yml).
    private func log(_ message: String) {
        for line in message.split(separator: "\n", omittingEmptySubsequences: false) {
            print("UITEST \(name): \(line)")
        }
    }

    private func logScreen() {
        log(app.debugDescription)
    }

    func testDeletingFromTheLogClosesTheSheetOnce() {
        launch(["-screenshotTab", "Log"])
        deleteFromSheet("Lunch with Sam")
    }

    func testDeletingFromInsightsClosesTheSheetOnce() {
        launch(["-insightsTab", "-insightsScroll", "largest"])
        // The Largest expenses card's rows are elements of their own inside it.
        let card = largestExpensesCard
        guard card.waitForExistence(timeout: 15) else {
            XCTFail("There's no Largest expenses card")
            logScreen()
            return
        }
        let scrolled = scroll(toRow: "Ramen", beside: card)
        log("Largest expenses card at \(card.frame); Ramen clear of the bars: \(scrolled)")
        if !scrolled {
            logScreen()
        }
        deleteFromSheet("Ramen")
    }

    func testDeletingFromInsightsLargestClosesTheSheetOnce() {
        // The Largest Expenses sheet, which opens its rows' transactions in a sheet of its own.
        launch(["-insightsSheet", "largest"])
        deleteFromSheet("Lunch with Sam")
    }

    func testDeletingTwiceInARowFromTheLog() {
        launch(["-screenshotTab", "Log"])
        deleteFromSheet("Lunch with Sam")
        deleteFromSheet("Ramen")
    }
}
