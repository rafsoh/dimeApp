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

/// Balances in the Log: holds the lines to hide some, brings them back, and opens one account. Prints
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

    /// An account's line, which reads as its name and balance.
    private func line(_ account: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(account), ")).firstMatch
    }

    private func closeMenu() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()
        Thread.sleep(forTimeInterval: 1)
    }

    func testHidingBalances() {
        XCTAssertTrue(line("Card").waitForExistence(timeout: 10))
        still("balances")

        line("Card").press(forDuration: 1.2)
        XCTAssertTrue(button("Cash").waitForExistence(timeout: 5), "Holding the lines didn't list the accounts")
        still("menu")
        button("Cash").tap()
        still("menu-hidden")
        // It may have closed itself, on an iOS that can't keep it open.
        if button("Cash").exists { closeMenu() }

        XCTAssertTrue(line("Cash").waitForNonExistence(timeout: 5))
        XCTAssertTrue(line("Card").exists)
        XCTAssertTrue(button("1 hidden").waitForExistence(timeout: 3))
        still("hidden")

        button("1 hidden").tap()
        XCTAssertTrue(button("Cash").waitForExistence(timeout: 5))
        button("Cash").tap()
        if button("Cash").exists { closeMenu() }
        XCTAssertTrue(line("Cash").waitForExistence(timeout: 5), "It didn't come back")
        XCTAssertFalse(button("1 hidden").exists)
    }

    func testOpeningABalance() {
        XCTAssertTrue(line("Card").waitForExistence(timeout: 10))
        line("Card").tap()
        XCTAssertTrue(button("Adjust Balance").waitForExistence(timeout: 5))
        still("account")

        button("Card").tap()
        XCTAssertTrue(line("Cash").waitForExistence(timeout: 5), "Its name didn't go back to every balance")
    }
}
