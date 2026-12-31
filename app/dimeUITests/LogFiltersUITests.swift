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

/// Balances in the Log: holds a line to hide some in a sheet, brings them back, and opens one account. Prints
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

    func testHidingBalances() {
        XCTAssertTrue(line("Card").waitForExistence(timeout: 10))
        still("balances")

        line("Card").press(forDuration: 1.2)
        XCTAssertTrue(button("Cash").waitForExistence(timeout: 5), "Holding a line didn't open the accounts")
        still("sheet")
        button("Cash").tap()
        XCTAssertTrue(line("Card").exists, "Holding a line opened its account too")
        still("sheet-hidden")
        button("Close").tap()

        XCTAssertTrue(line("Cash").waitForNonExistence(timeout: 5))
        XCTAssertTrue(line("Card").exists)
        XCTAssertTrue(button("1 hidden").waitForExistence(timeout: 3))
        still("hidden")

        // Everything back, then everything away: "hidden" is still there to undo it.
        button("1 hidden").tap()
        XCTAssertTrue(button("Select All").waitForExistence(timeout: 5))
        button("Select All").tap()
        XCTAssertTrue(button("Deselect All").waitForExistence(timeout: 3))
        button("Deselect All").tap()
        still("sheet-none")
        button("Close").tap()
        let allHidden = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", " hidden")).firstMatch
        XCTAssertTrue(allHidden.waitForExistence(timeout: 5))
        XCTAssertFalse(line("Card").exists)
        still("none")

        allHidden.tap()
        XCTAssertTrue(button("Select All").waitForExistence(timeout: 5))
        button("Select All").tap()
        button("Close").tap()
        XCTAssertTrue(line("Cash").waitForExistence(timeout: 5), "They didn't come back")
        XCTAssertFalse(allHidden.exists)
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
