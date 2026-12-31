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
