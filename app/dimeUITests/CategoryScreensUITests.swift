import XCTest

/// Walks through every screen that shows categories today and prints `UITEST still <name> <time>` at each one,
/// so a pull request's `@uitest` screenshot lines save them (see .github/scripts/pr_screenshots.py). These are
/// reference shots for the subcategories design, not checks: a missing button is reported and skipped.
final class CategoryScreensUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    override func tearDown() {
        app?.terminate()
        app = nil
        super.tearDown()
    }

    private func launch(_ arguments: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "varied", "-skipOnboarding", "-uiTestProbe"] + arguments
        app.launch()
        Thread.sleep(forTimeInterval: 3)
    }

    /// Opens Settings › Categories. An iPad starts on Settings' first page beside the list, so it's picked there.
    private func launchCategories(_ arguments: [String] = []) {
        launch(["-screenshotTab", "Settings", "-settingsPage", "categories"] + arguments)
        if UIDevice.current.userInterfaceIdiom == .pad { tap("Categories") }
        Thread.sleep(forTimeInterval: 1)
    }

    private func still(_ name: String) {
        Thread.sleep(forTimeInterval: 1.6)
        print("UITEST still \(name) \(Date().timeIntervalSince1970)")
        Thread.sleep(forTimeInterval: 0.6)
    }

    /// Set by the group tests, whose steps must all work: a missing one fails the test.
    private var strict = false

    private func missing(_ label: String) {
        print("UITEST missing \(label)")
        if strict { XCTFail("Couldn't find \(label)") }
    }

    /// The first element of any kind whose label contains `text`.
    private func element(_ text: String, timeout: TimeInterval = 6) -> XCUIElement? {
        let predicate = NSPredicate(format: "label CONTAINS[c] %@", text)
        for query in [app.buttons, app.cells, app.staticTexts, app.otherElements] {
            let match = query.matching(predicate).firstMatch
            if match.waitForExistence(timeout: timeout / 4) && match.isHittable {
                return match
            }
        }
        missing(text)
        return nil
    }

    @discardableResult
    private func tap(_ text: String) -> Bool {
        guard let match = element(text) else { return false }
        match.tap()
        return true
    }

    func testEntryAndPicker() {
        launch(["-screenshotAdd"])
        still("entry")
        if tap("Choose category") || tap("Category") {
            still("picker")
            app.swipeUp()
            still("picker-large")
        }
    }

    func testSettingsCategories() {
        launch(["-screenshotTab", "Settings", "-settingsPage", "categories"])
        still("categories")
        if tap("Reorder") {
            still("categories-reorder")
            tap("Done")
        }
        if tap("Food") {
            still("edit-category")
            tap("Close")
            Thread.sleep(forTimeInterval: 1)
        }
        if tapButton("New"), tapButton("New Category") {
            still("new-category")
            tap("Close")
            Thread.sleep(forTimeInterval: 1)
        }
        if let coffee = element("Coffee") {
            coffee.swipeLeft()
            still("categories-swipe")
            let delete = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "trash")).firstMatch
            if delete.waitForExistence(timeout: 3) {
                delete.tap()
                still("delete-category")
            }
        }
    }

    func testLogFilter() {
        launch(["-screenshotTab", "Log"])
        still("log")
        if tap("Filter") {
            still("log-filter")
            app.swipeUp()
            still("log-filter-more")
        }
    }

    func testInsightsCategories() {
        launch(["-screenshotTab", "Insights"])
        still("insights")
        app.swipeUp()
        still("insights-categories")
        app.swipeUp()
        still("insights-categories-more")
        if tap("Groceries") {
            still("insights-groceries")
        }
    }

    func testPlanBudget() {
        launch(["-screenshotTab", "Budget"])
        still("plan")
        if tap("Food") {
            still("budget-food")
        }
    }

    // MARK: - Groups

    private func tapButton(_ label: String) -> Bool {
        let button = app.buttons[label].firstMatch
        guard button.waitForExistence(timeout: 4) else {
            missing(label)
            return false
        }
        button.tap()
        return true
    }

    /// Making a group: New Group, tick, Group, name.
    func testMakeGroup() {
        strict = true
        launchCategories()
        still("group-0-before")
        guard tapButton("New") else { return }
        still("group-1-new-menu")
        guard tapButton("New Group") else { return }
        still("group-2-picking")
        tap("Food")
        tap("Coffee")
        still("group-3-ticked")
        guard tapButton("Make Group") else { return }
        still("group-4-name")
        app.typeText("Eating out")
        // Back to the ticks and in again: they're still ticked, and the name is kept.
        guard tapButton("Choose Categories") else { return }
        still("group-4b-back")
        guard tapButton("Make Group") else { return }
        still("group-5-named")
        // The page's own Make Group button is still under the sheet, so pick the one that can be tapped.
        guard let confirm = app.buttons.matching(identifier: "Make Group").allElementsBoundByIndex.last(where: \.isHittable) else {
            return missing("Make Group on the sheet")
        }
        confirm.tap()
        still("group-6-made")
        XCTAssertNotNil(element("Eating out, group"), "The new group isn't in the list")
    }

    /// Changing a group: its sheet, taking one out, adding, the row menus and Reorder.
    func testChangeGroup() {
        strict = true
        launchCategories(["-demoGroups"])
        still("groups-list")
        // Hold and drag, without Reorder: Shopping goes in under the group's name, then Coffee comes out to the end.
        if let row = element("Shopping"), let top = element("Food") {
            row.press(forDuration: 0.6, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.5)
            still("groups-dragged-in")
        }
        if let row = element("Coffee"), let end = element("Health") {
            row.press(forDuration: 0.6, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
            still("groups-dragged-out")
        }
        app.terminate()

        launchCategories(["-demoGroups"])
        if tap("Eating & drinking") {
            still("groups-sheet")
            if tapButton("Choose Categories") {
                still("groups-update")
                for name in ["Food", "Groceries", "Coffee"] { tap(name) }
                still("groups-update-empty")
                XCTAssertTrue(app.buttons["Delete Group"].exists, "Nothing ticked should offer Delete")
                tap("Transport")
                still("groups-update-refilled")
                _ = tapButton("Cancel")
            } else {
                tap("Close")
            }
            Thread.sleep(forTimeInterval: 1)
        }
        if let row = element("Eating & drinking, group") {
            row.press(forDuration: 1)
            still("groups-group-menu")
        }
        app.terminate()

        launchCategories(["-demoGroups"])
        if let row = element("Coffee") {
            row.press(forDuration: 1)
            still("groups-category-menu")
        }
        app.terminate()

        launchCategories(["-demoGroups"])
        if tap("Reorder") {
            still("groups-reorder")
        }
    }

    func testGroupsElsewhere() {
        strict = true
        launch(["-screenshotAdd", "-demoGroups"])
        if tap("Category") {
            still("groups-picker")
            app.swipeUp()
            still("groups-picker-large")
        }
        app.terminate()

        launch(["-screenshotTab", "Log", "-demoGroups"])
        if tap("Filter") {
            still("groups-log-filter")
        }
        app.terminate()

        launch(["-screenshotTab", "Insights", "-demoGroups"])
        app.swipeUp()
        still("groups-insights")
        if tap("Eating & drinking") {
            still("groups-insights-group")
            app.swipeUp()
            still("groups-insights-group-more")
        }
        app.terminate()

        launch(["-screenshotTab", "Budget", "-planSection", "budgets", "-demoGroups"])
        still("groups-plan")
        if tap("Eating & drinking") {
            still("groups-budget")
        }
    }
}
