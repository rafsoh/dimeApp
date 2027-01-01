import XCTest

/// Opens the Log's filters under it, picks some, drags the gap and shuts them again. Prints `UITEST still` lines, so
/// a pull request's `@uitest` screenshot line saves a picture of each step.
final class LogFiltersUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "varied", "-demoTags", "-skipOnboarding", "-screenshotTab", "Log"]
        app.launch()
        Thread.sleep(forTimeInterval: 3)
    }

    override func tearDown() {
        app?.terminate()
        app = nil
        super.tearDown()
    }

    private func still(_ name: String) {
        Thread.sleep(forTimeInterval: 1.4)
        print("UITEST still \(name) \(Date().timeIntervalSince1970)")
        Thread.sleep(forTimeInterval: 0.6)
    }

    private func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    func testFilteringTheLog() {
        XCTAssertTrue(button("Filter").waitForExistence(timeout: 10))
        button("Filter").tap()
        XCTAssertTrue(button("Expense").waitForExistence(timeout: 5), "The filters didn't open")
        // The Log's dates stay in reach above them.
        XCTAssertTrue(button("Time frame").waitForExistence(timeout: 3))
        still("open")

        XCTAssertTrue(button("Food").waitForExistence(timeout: 3))
        button("Food").tap()
        XCTAssertTrue(button("Clear Filters").waitForExistence(timeout: 3))
        still("picked")

        let done = button("Done")
        XCTAssertTrue(done.isHittable)
        let title = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "transactions")).firstMatch
        if title.exists, title.isHittable {
            let start = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -240)))
            still("tall")
        }

        done.tap()
        XCTAssertTrue(button("Expense").waitForNonExistence(timeout: 5), "The filters didn't close")
        still("closed")

        // Shutting them keeps what was picked, and the dates.
        XCTAssertTrue(button("Time frame").exists)
        button("Time frame").tap()
        still("dates")
    }

    /// The amount being typed has to stay above the keyboard.
    func testTypingAnAmount() {
        XCTAssertTrue(button("Filter").waitForExistence(timeout: 10))
        button("Filter").tap()
        XCTAssertTrue(button("Expense").waitForExistence(timeout: 5), "The filters didn't open")

        let field = app.textFields["Minimum amount"]
        for _ in 0 ..< 12 where !(field.exists && field.isHittable) {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.9))
            start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.72)))
        }
        XCTAssertTrue(field.isHittable, "The amount wasn't reached")
        field.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 10), "The keyboard didn't open")
        still("typing")
        XCTAssertLessThanOrEqual(field.frame.maxY, keyboard.frame.minY, "The keyboard covers the amount")
        let dates = button("Time frame").frame
        let title = app.staticTexts["Filter"].firstMatch.frame
        print("UITEST typing: dates \(dates), title \(title), field \(field.frame), keyboard \(keyboard.frame)")
        // The date bar is 12 points above the Log's edge, and the filters 16 below it.
        XCTAssertGreaterThanOrEqual(title.minY - dates.maxY, 28, "The Log's edge cuts off the date bar")

        field.typeText("50")
        XCTAssertTrue(button("Clear Filters").waitForExistence(timeout: 3))
        still("typed")
        XCTAssertLessThanOrEqual(field.frame.maxY, keyboard.frame.minY, "The amount slipped under the keyboard")
        XCTAssertFalse(button("Food").exists, "Only the amount fits above the keyboard")

        // The rest comes back with the keyboard gone, and the amount stays.
        let header = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "transactions")).firstMatch
        let start = header.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 80)))
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5), "The keyboard didn't close")
        still("typed-closed")
        XCTAssertEqual(field.value as? String, "50")
        XCTAssertTrue(button("Food").exists)
    }

    /// Goes between long and short totals, to record how the top of the Log moves.
    func testChangingFiltersMovesTheTotalOnce() {
        XCTAssertTrue(button("Filter").waitForExistence(timeout: 10))
        button("Filter").tap()
        XCTAssertTrue(button("Food").waitForExistence(timeout: 5))
        button("Time frame").tap()
        XCTAssertTrue(button("All Time").waitForExistence(timeout: 3))
        button("All Time").tap()
        button("Food").tap()
        still("one")
        for name in ["Groceries", "Transport", "Groceries", "Transport", "Groceries"] {
            button(name).tap()
            still("toggled-\(name)")
        }
    }

    /// Between totals with a different number of digits, in large text, so the total has to change size and back.
    func testTotalChangesSizeOnce() {
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        app.launch()
        XCTAssertTrue(button("Filter").waitForExistence(timeout: 15))
        button("Filter").tap()
        XCTAssertTrue(button("Coffee").waitForExistence(timeout: 5))
        button("Time frame").tap()
        XCTAssertTrue(button("All Time").waitForExistence(timeout: 3))
        button("All Time").tap()
        button("Coffee").tap()
        still("short")
        for name in ["long", "short-again", "long-again"] {
            button("Food").tap()
            still(name)
        }
    }

    /// From the Log's filters to the same ones in Insights, then another picked there.
    func testSeeingTheFiltersInInsights() {
        XCTAssertTrue(button("Filter").waitForExistence(timeout: 10))
        button("Filter").tap()
        XCTAssertTrue(button("Food").waitForExistence(timeout: 5))
        button("Food").tap()
        button("Done").tap()

        XCTAssertTrue(button("See in Insights").waitForExistence(timeout: 5))
        still("log")
        button("See in Insights").tap()
        let title = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Spent · Food")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 6), "Insights didn't open on the Log's filters")
        still("insights")

        button("Filter").tap()
        XCTAssertTrue(button("Groceries").waitForExistence(timeout: 5))
        button("Groceries").tap()
        still("stacked")
        button("Clear Filters").tap()
        button("Done").tap()
        XCTAssertTrue(app.staticTexts["Net worth"].waitForExistence(timeout: 6) || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Net worth")).firstMatch.exists)
        still("cleared")
    }
}

/// Balances in the Log: taps them to show and hide some in a sheet, and takes every one away and back. Prints
/// `UITEST still` lines, as above.
final class LogBalancesUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "varied", "-demoTags", "-skipOnboarding", "-screenshotTab", "Log", "-demoBalances"]
        app.launch()
        Thread.sleep(forTimeInterval: 3)
    }

    override func tearDown() {
        app?.terminate()
        app = nil
        super.tearDown()
    }

    private func still(_ name: String) {
        Thread.sleep(forTimeInterval: 1.4)
        print("UITEST still \(name) \(Date().timeIntervalSince1970)")
        Thread.sleep(forTimeInterval: 0.6)
    }

    private func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// The lines are one button, which reads every name and balance in it.
    private func balances(with text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", text, "hidden")).firstMatch
    }

    func testShowingAndHidingBalances() {
        let lines = balances(with: "Main")
        XCTAssertTrue(lines.waitForExistence(timeout: 10))
        XCTAssertFalse(lines.label.contains("Savings"), "Only Main and the newest account show at first")
        still("first")

        lines.tap()
        XCTAssertTrue(button("Savings").waitForExistence(timeout: 5), "Tapping the lines didn't open the accounts")
        still("sheet")
        button("Savings").tap()
        still("sheet-shown")
        button("Close").tap()
        XCTAssertTrue(balances(with: "Savings").waitForExistence(timeout: 5))
        still("shown")

        // Every one, then none: "hidden" is still there to tap.
        balances(with: "Savings").tap()
        XCTAssertTrue(button("Select All").waitForExistence(timeout: 5))
        button("Select All").tap()
        XCTAssertTrue(button("Deselect All").waitForExistence(timeout: 3))
        button("Deselect All").tap()
        button("Close").tap()
        let none = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@ AND NOT (label CONTAINS %@)", " hidden", "Main")).firstMatch
        XCTAssertTrue(none.waitForExistence(timeout: 5))
        still("none")

        none.tap()
        XCTAssertTrue(button("Main").waitForExistence(timeout: 5))
        button("Main").tap()
        button("Close").tap()
        XCTAssertTrue(balances(with: "Main").waitForExistence(timeout: 5), "It didn't come back")
    }
}
