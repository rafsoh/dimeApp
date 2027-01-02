import XCTest

/// Swipes between the tabs, and checks that what already swipes sideways on a page still does. Prints `UITEST still`
/// lines for a pull request's `@uitest` line (see .github/scripts/pr_screenshots.py).
final class TabSwipeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "The iPad has a sidebar instead.")
    }

    override func tearDown() {
        app?.terminate()
        app = nil
        super.tearDown()
    }

    private func launch(_ arguments: String...) {
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "varied", "-skipOnboarding"] + arguments
        app.launch()
        XCTAssertTrue(tab("Log").waitForExistence(timeout: 30), "No tabs")
        Thread.sleep(forTimeInterval: 2)
    }

    /// "Log tab" in the bottom tab bar, "Log" in the Duo's side bar.
    private func tab(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label IN {%@, %@}", name, "\(name) tab")).firstMatch
    }

    private func assertOn(_ name: String, _ message: String, line: UInt = #line) {
        let selected = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: tab(name))
        let result = XCTWaiter().wait(for: [selected], timeout: 4)
        guard result != .completed else { return }
        let selectedNow = selectedTabNames()
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "assertOn \(name)"
        shot.lifetime = .keepAlways
        add(shot)
        Thread.sleep(forTimeInterval: 10)
        let selectedLater = selectedTabNames()
        XCTFail("\(message). Selected tabs: \(selectedNow). Screenshot attached. 10 seconds later: \(selectedLater)", line: line)
    }

    /// Which of Log, Insights, Plan and Settings read as selected.
    private func selectedTabNames() -> String {
        let names = ["Log", "Insights", "Plan", "Settings"].filter { tab($0).exists && tab($0).isSelected }
        return names.isEmpty ? "none" : names.joined(separator: ", ")
    }

    private func drag(from start: CGVector, to end: CGVector) {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: start)
            .press(forDuration: 0.03, thenDragTo: window.coordinate(withNormalizedOffset: end), withVelocity: .fast, thenHoldForDuration: 0)
    }

    private func still(_ name: String) {
        Thread.sleep(forTimeInterval: 1.2)
        print("UITEST still \(name) \(Date().timeIntervalSince1970)")
        Thread.sleep(forTimeInterval: 0.6)
    }

    func testSwipingThroughTheTabs() {
        launch()
        still("log")
        // Along the top of the page, clear of the transactions and the chart.
        drag(from: CGVector(dx: 0.7, dy: 0.2), to: CGVector(dx: 0.15, dy: 0.2))
        assertOn("Insights", "Swiping the Log's total didn't open Insights")
        still("insights")
        drag(from: CGVector(dx: 0.7, dy: 0.1), to: CGVector(dx: 0.15, dy: 0.1))
        assertOn("Plan", "Swiping Insights didn't open Plan")
        still("plan")
        drag(from: CGVector(dx: 0.7, dy: 0.5), to: CGVector(dx: 0.15, dy: 0.5))
        assertOn("Settings", "Swiping Plan didn't open Settings")
        still("settings")
        drag(from: CGVector(dx: 0.15, dy: 0.5), to: CGVector(dx: 0.7, dy: 0.5))
        assertOn("Plan", "Swiping back from Settings didn't open Plan")
        // And the pages still work.
        tab("Log").tap()
        assertOn("Log", "The tab bar stopped working")
        still("back")
    }

    func testAnUprightSwipeScrolls() {
        launch()
        drag(from: CGVector(dx: 0.5, dy: 0.75), to: CGVector(dx: 0.4, dy: 0.3))
        Thread.sleep(forTimeInterval: 1)
        assertOn("Log", "Scrolling changed the tab")
    }

    private func row() throws -> XCUIElement {
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Transaction made at'")).allElementsBoundByIndex
        return try XCTUnwrap(rows.first { $0.isHittable && $0.frame.midY < app.windows.firstMatch.frame.height * 0.75 }, "No transaction in view")
    }

    /// A slow pull on a transaction opens its delete button, and past that asks or deletes, as it always has.
    func testPullingATransactionDeletesIt() throws {
        launch()
        let row = try row()
        let same = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", row.label))
        let before = same.count
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -row.frame.width * 0.65, dy: 0)), withVelocity: 180, thenHoldForDuration: 0.3)
        Thread.sleep(forTimeInterval: 1.5)
        assertOn("Log", "Pulling a transaction changed the tab")
        // A repeating one offers to stop it.
        let asks = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Delete' OR label == 'Stop Recurring'")).firstMatch.exists
        XCTAssertTrue(asks || same.count < before, "Pulling a transaction no longer deletes it")
        still("pulled")
    }

    func testFlickingATransactionOpensTheNextTab() throws {
        launch()
        let row = try row()
        let name = row.label
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        start.press(forDuration: 0.01, thenDragTo: start.withOffset(CGVector(dx: -row.frame.width * 0.6, dy: 0)), withVelocity: 1600, thenHoldForDuration: 0)
        assertOn("Insights", "Flicking a transaction didn't open Insights")
        tab("Log").tap()
        assertOn("Log", "The tab bar stopped working")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).firstMatch.waitForExistence(timeout: 3), "The flick deleted the transaction")
    }

    func testSwipingTheChartDoesNotChangeTheTab() {
        launch("-screenshotTab", "Insights")
        let chart = app.collectionViews.firstMatch
        guard chart.waitForExistence(timeout: 10) else { return XCTFail("No chart to swipe") }
        let middle = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        middle.press(forDuration: 0.03, thenDragTo: middle.withOffset(CGVector(dx: -180, dy: 0)))
        Thread.sleep(forTimeInterval: 1)
        assertOn("Insights", "Swiping the chart changed the tab")
        still("chart")
    }

    func testAPushedPageKeepsItsSwipe() {
        launch("-screenshotTab", "Settings")
        let appearance = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Appearance'")).firstMatch
        XCTAssertTrue(appearance.waitForExistence(timeout: 5))
        appearance.tap()
        let haptics = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Haptics'")).firstMatch
        XCTAssertTrue(haptics.waitForExistence(timeout: 5), "Appearance didn't open")
        haptics.tap()
        XCTAssertTrue(app.staticTexts["Haptic Feedback"].firstMatch.waitForExistence(timeout: 5), "Haptics didn't open")
        drag(from: CGVector(dx: 0.6, dy: 0.85), to: CGVector(dx: 0.85, dy: 0.85))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(tab("Plan").exists && tab("Plan").isSelected, "Swiping a pushed page changed the tab")
    }

    /// On the Duo the tabs are at the very bottom of the side bar, and the + is above them.
    func testTheAddButtonIsAboveTheSideBarsTabs() throws {
        launch()
        try XCTSkipIf(app.buttons["Log tab"].exists, "Only the Duo has a side bar.")
        let add = app.buttons["Add New Transaction"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5), "No + on the Log")
        print("UITEST bar: + \(add.frame), Log \(tab("Log").frame), Settings \(tab("Settings").frame)")
        XCTAssertLessThanOrEqual(add.frame.maxY, tab("Log").frame.minY, "The + isn't above the tabs")
        add.tap()
        XCTAssertTrue(app.buttons["0"].firstMatch.waitForExistence(timeout: 10), "A new transaction didn't open")
    }

    /// The Log's filters put their own buttons where the Duo's + is.
    func testTheAddButtonMakesWayForTheFilters() throws {
        launch()
        try XCTSkipIf(app.buttons["Log tab"].exists, "Only the Duo has a side bar.")
        let add = app.buttons["Add New Transaction"].firstMatch, filter = app.buttons["Filter"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5), "No + on the Log")
        filter.tap()
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5), "The filters didn't open")
        XCTAssertTrue(add.waitForNonExistence(timeout: 5), "The + is in the way of the filters' buttons")
        app.buttons["Food"].firstMatch.tap()
        let clear = app.buttons["Clear Filters"].firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 5), "Nothing to clear the filters with")
        still("filters")
        for button in [clear, done] {
            XCTAssertGreaterThan(button.frame.minX, app.windows.firstMatch.frame.width * 0.8, "\(button.label) isn't in the side bar")
        }
        clear.tap()
        XCTAssertTrue(clear.waitForNonExistence(timeout: 5), "The filters weren't cleared")
        // Another tab shuts them, and has its + again.
        tab("Insights").tap()
        XCTAssertTrue(add.waitForExistence(timeout: 5), "The other tab has no +")
        tab("Log").tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "The filters stayed open")
        let adds = app.buttons.matching(NSPredicate(format: "label == %@", "Add New Transaction"))
        XCTAssertEqual(adds.count, 1, "The Log has more than one +")
        filter.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 5), "The filters didn't open again")
        done.tap()
        XCTAssertTrue(add.waitForExistence(timeout: 5), "The + didn't come back")
    }

    /// Not a check, as a simulator's frame rate says little: prints how each swipe went (see TabFrameMeter).
    func testHowSmoothlySwipesGo() {
        launch("-measureTabs")
        // Looking for the results reads every view on the main thread, so not while it's measuring.
        Thread.sleep(forTimeInterval: 50)
        let results = app.staticTexts["tabFrames"]
        XCTAssertTrue(results.waitForExistence(timeout: 120), "The swipes weren't measured")
        for line in results.label.split(separator: "\n") { print("UITEST frames \(line)") }
    }
}
