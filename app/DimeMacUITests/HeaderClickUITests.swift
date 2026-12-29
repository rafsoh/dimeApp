//
//  HeaderClickUITests.swift
//  DimeMacUITests
//
//  Really clicks every control in each page's title row, with the sidebar shown and hidden, at the smallest and a
//  wide window, and in full screen. Screenshots can't catch a control that draws fine but doesn't take clicks, which
//  is how the Insights and Plan headers went dead with the sidebar hidden.
//

import XCTest

class HeaderClickUITests: XCTestCase {
    var app: XCUIApplication!

    /// Extra launch arguments; the reproduction below adds the old window's toolbar.
    var extraArguments: [String] { [] }

    override func setUp() {
        // The reproduction keeps going, to list every control that's dead.
        continueAfterFailure = !extraArguments.isEmpty
    }

    override func tearDown() {
        app?.terminate()
    }

    private func launch(width: Int, height: Int = 640) {
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "empty", "-macDemo", "-macWindowSize", "\(width)x\(height)"] + extraArguments
        app.launch()
        app.activate()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        // Let the size from -macWindowSize settle, and the sidebar respond to it.
        sleep(1)
    }

    private func go(to page: Int) {
        app.typeKey(String(page), modifierFlags: .command)
    }

    private func hideSidebarIfShown() {
        let hide = app.buttons["Hide Sidebar"]
        if hide.exists && hide.isHittable {
            hide.click()
            XCTAssertTrue(app.buttons["Show Sidebar"].waitForExistence(timeout: 2), "Hide Sidebar didn't hide it")
        }
    }

    private func dismissMenusAndPopovers() {
        let cancel = app.sheets.firstMatch.buttons["Cancel"]
        if cancel.exists { cancel.click() } else { app.typeKey(.escape, modifierFlags: []) }
        usleep(400_000)
    }

    /// Clicks the element and checks that something visible happened, so a click the title bar swallowed fails.
    private func click(_ element: XCUIElement, _ name: String, expecting check: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 2), "\(name) isn't there", file: file, line: line)
        XCTAssertTrue(element.isHittable, "\(name) can't be clicked", file: file, line: line)
        element.click()
        let deadline = Date().addingTimeInterval(2)
        var happened = check()
        while !happened && Date() < deadline {
            usleep(100_000)
            happened = check()
        }
        XCTAssertTrue(happened, "Clicking \(name) did nothing", file: file, line: line)
        print("CLICKED: \(name) — worked")
    }

    private var periodLabel: String {
        let label = app.staticTexts.matching(identifier: "periodLabel").firstMatch
        return (label.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? label.label
    }

    private func checkPeriodControls(page: String) {
        let before = app.buttons["periodButton"].label
        click(app.buttons["previousPeriod"], "\(page): previous period") { app.buttons["periodButton"].label != before }
        click(app.buttons["nextPeriod"], "\(page): next period") { app.buttons["periodButton"].label == before }
        click(app.buttons["periodButton"], "\(page): period panel") { app.descendants(matching: .any)["floatingPanel"].firstMatch.exists }
        dismissMenusAndPopovers()
    }

    private func checkEveryHeader() {
        // Log
        go(to: 1)
        checkPeriodControls(page: "Log")
        click(app.buttons["Filter"], "Log: filter") { app.buttons["menu-All accounts"].exists }
        dismissMenusAndPopovers()
        let details = app.buttons.matching(NSPredicate(format: "label IN %@", ["Show Details", "Hide Details"])).firstMatch
        let detailsBefore = details.label
        click(details, "Log: details") { details.label != detailsBefore }
        details.click()
        let search = app.textFields.firstMatch
        click(search, "Log: search") { true }
        app.typeText("q")
        XCTAssertEqual(search.value as? String, "q", "Clicking search didn't put the cursor in it")
        app.typeKey(.escape, modifierFlags: [])
        click(app.buttons["newTransaction"], "Log: New") { app.sheets.firstMatch.exists }
        dismissMenusAndPopovers()

        // Insights
        go(to: 2)
        checkPeriodControls(page: "Insights")
        click(app.buttons["accountScope"], "Insights: account") { app.buttons["menu-All accounts"].exists }
        dismissMenusAndPopovers()
        click(app.buttons["Share as CSV"], "Insights: share") { app.menus.firstMatch.exists || app.popovers.firstMatch.exists }
        dismissMenusAndPopovers()

        // Plan
        go(to: 3)
        click(app.buttons["newBudget"], "Plan: New Budget") { app.sheets.firstMatch.exists }
        dismissMenusAndPopovers()
        click(app.buttons["Goals & debts"], "Plan: Goals & debts tab") { app.buttons["newGoalOrDebt"].exists }
        click(app.buttons["Budgets"], "Plan: Budgets tab") { app.buttons["newBudget"].exists }

        // Accounts
        go(to: 4)
        click(app.buttons["adjustBalance"], "Accounts: Adjust Balance") { app.sheets.firstMatch.exists }
        dismissMenusAndPopovers()
        click(app.buttons["newAccount"], "Accounts: New Account") { app.sheets.firstMatch.exists }
        dismissMenusAndPopovers()
    }

    func testHeadersTakeClicksWithSidebarHiddenAtSmallestWidth() {
        launch(width: 700)
        hideSidebarIfShown()
        checkEveryHeader()
    }

    func testHeadersTakeClicksWithSidebarHiddenWide() {
        launch(width: 1280)
        hideSidebarIfShown()
        checkEveryHeader()
    }

    func testHeadersTakeClicksWithSidebarShownWide() {
        launch(width: 1280)
        checkEveryHeader()
    }

    func testHeadersTakeClicksInFullScreen() {
        launch(width: 1000)
        app.typeKey("f", modifierFlags: [.command, .control])
        sleep(2)
        hideSidebarIfShown()
        checkEveryHeader()
        app.typeKey("f", modifierFlags: [.command, .control])
        sleep(2)
    }

    /// The window still drags by its title row.
    func testWindowDragsByTitleRow() {
        launch(width: 900)
        hideSidebarIfShown()
        let window = app.windows.firstMatch
        let before = window.frame
        // The empty space between the title and the controls.
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(CGVector(dx: 300, dy: 12))
        let end = start.withOffset(CGVector(dx: 60, dy: 40))
        start.press(forDuration: 0.2, thenDragTo: end)
        sleep(1)
        XCTAssertNotEqual(window.frame.origin, before.origin, "Dragging the title row didn't move the window")
    }

    /// Switching between week, month and year, or clicking through periods, never moves anything in the Log's bar.
    func testLogBarDoesNotShiftBetweenPeriods() {
        launch(width: 1100)
        go(to: 1)
        func frames() -> [CGRect] {
            ["previousPeriod", "periodButton", "nextPeriod", "Filter", "newTransaction"].map { app.buttons[$0].frame }
        }
        let month = frames()
        for span in ["Week", "Year", "Month"] {
            app.buttons["periodButton"].click()
            XCTAssertTrue(app.descendants(matching: .any)["floatingPanel"].firstMatch.waitForExistence(timeout: 2))
            app.descendants(matching: .any)["floatingPanel"].firstMatch.buttons[span].click()
            dismissMenusAndPopovers()
            XCTAssertEqual(frames(), month, "The bar moved after switching to \(span)")
            for _ in 0..<3 {
                app.buttons["previousPeriod"].click()
                XCTAssertEqual(frames(), month, "The bar moved while stepping through \(span)s")
            }
            app.buttons["nextPeriod"].click()
        }
    }
}

/// The same clicks against the old window, which had an empty toolbar, to show that toolbar was the cause. Only
/// runs when asked: `TEST_RUNNER_DIME_LEGACY_REPRO=1`.
final class LegacyToolbarReproductionUITests: HeaderClickUITests {
    override var extraArguments: [String] { ["-legacyToolbar"] }

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DIME_LEGACY_REPRO"] == "1", "Reproduction only")
    }
}
