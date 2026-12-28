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
        launch(["-screenshotTab", "Settings"])
        still("settings")
        guard tap("Categories") else { return }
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
        if tap("New") {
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
        if tap("Food") {
            still("insights-food")
        }
    }

    func testPlanBudget() {
        launch(["-screenshotTab", "Budget"])
        still("plan")
        if tap("Food") {
            still("budget-food")
        }
    }
}
