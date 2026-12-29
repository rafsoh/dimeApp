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

    private func still(_ name: String) {
        Thread.sleep(forTimeInterval: 1.6)
        print("UITEST still \(name) \(Date().timeIntervalSince1970)")
        Thread.sleep(forTimeInterval: 0.6)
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
        print("UITEST missing \(text)")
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
        if tap("New"), tap("New Category") {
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
            print("UITEST missing \(label)")
            return false
        }
        button.tap()
        return true
    }

    /// Making a group: New Group, tick, Group, name.
    func testMakeGroup() {
        launch(["-screenshotTab", "Settings", "-settingsPage", "categories"])
        still("group-0-before")
        guard tap("New") else { return }
        still("group-1-new-menu")
        guard tap("New Group") else { return }
        still("group-2-picking")
        tap("Food")
        tap("Coffee")
        still("group-3-ticked")
        guard tapButton("Make Group") else { return }
        still("group-4-name")
        app.typeText("Eating out")
        still("group-5-named")
        if tapButton("Save") || tapButton("Create") || tapButton("Add") {
            still("group-6-made")
        }
    }

    /// Changing a group: its sheet, taking one out, adding, the row menus and Reorder.
    func testChangeGroup() {
        launch(["-screenshotTab", "Settings", "-settingsPage", "categories", "-demoGroups"])
        still("groups-list")
        if tap("Eating & drinking") {
            still("groups-sheet")
            if tapButton("Add Categories") {
                still("groups-add")
                _ = tapButton("Cancel")
            } else {
                tap("Close")
            }
            Thread.sleep(forTimeInterval: 1)
        }
        if let row = element("Coffee") {
            row.press(forDuration: 1)
            still("groups-category-menu")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap()
            Thread.sleep(forTimeInterval: 1)
        }
        if tap("Reorder") {
            still("groups-reorder")
        }
    }

    func testGroupsElsewhere() {
        launch(["-screenshotAdd", "-demoGroups"])
        if tap("Choose category") || tap("Category") {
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

        launch(["-screenshotTab", "Budget", "-demoGroups"])
        still("groups-plan")
        if tap("Eating & drinking") {
            still("groups-budget")
        }
    }
}
