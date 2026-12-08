import XCTest

/// Deleting a transaction from its own sheet must close that sheet once. It used to close, open again empty
/// for the deleted transaction, then close, whether it was opened from the Log or from Insights.
final class DeleteTransactionSheetUITests: XCTestCase {
    private var app: XCUIApplication!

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
        app.launchArguments = ["-demoData", "minimal", "-uiTestProbe"] + extraArguments
        app.launch()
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

    /// Opens the row's sheet, deletes the transaction from it, and checks the sheet closed once and stayed closed.
    private func deleteFromSheet(_ note: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let transaction = visibleRow(note, timeout: 15) else {
            XCTFail("\(note) isn't listed", file: file, line: line)
            return
        }

        deleteFromSheet(opening: { transaction.tap() }, file: file, line: line)
        XCTAssertNil(visibleRow(note, timeout: 0), "\(note) is still listed after deleting", file: file, line: line)
    }

    /// Insights' cards are one button each, so a row in one is tapped where it is on the card.
    private func largestExpensesCard() -> XCUIElement? {
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Largest expenses")).firstMatch
        guard card.waitForExistence(timeout: 15) else { return nil }
        for _ in 0 ..< 6 where !card.isHittable || card.frame.maxY > app.frame.maxY - 120 {
            app.swipeUp(velocity: .slow)
        }
        return card
    }

    private func deleteFromSheet(opening open: () -> Void, file: StaticString = #filePath, line: UInt = #line) {
        let before = sheetAppearances ?? 0

        open()
        guard deleteButton.waitForExistence(timeout: 5) else {
            XCTFail("The transaction sheet didn't open", file: file, line: line)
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
        let end = start.addingTimeInterval(6)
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
        launch(["-insightsTab"])
        guard let card = largestExpensesCard() else {
            XCTFail("There's no Largest expenses card")
            logScreen()
            return
        }
        // The card reads out its rows, when the label has them.
        log("Largest expenses card at \(card.frame): \(card.label)")
        let listsRamen = card.label.contains("Ramen")

        // The first row, the largest: Ramen. Under the card's title.
        deleteFromSheet(opening: {
            card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 78)).tap()
        })

        if listsRamen {
            let after = largestExpensesCard()
            XCTAssertFalse(after?.label.contains("Ramen") ?? false, "Ramen is still on the Largest expenses card")
        }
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
