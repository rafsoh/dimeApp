import XCTest

/// On iPad and iPhone Duo, the + button for a new transaction hides in Settings and on its pages, and
/// comes back on every other tab.
///
/// Prints `UITEST still <name> <time>` on each screen, for a pull request's `@uitest` line (see
/// .github/scripts/pr_screenshots.py).
final class SettingsAddButtonUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
    }

    override func tearDown() {
        app?.terminate()
        app = nil
        super.tearDown()
    }

    func testAddButtonHidesInSettings() throws {
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "varied", "-skipOnboarding", "-uiTestProbe"]
        app.launch()

        // "Settings tab" is the bottom tab bar's, "Settings" the iPad sidebar's and the Duo's side bar's.
        let anySettings = app.buttons.matching(NSPredicate(format: "label IN {'Settings', 'Settings tab'}")).firstMatch
        XCTAssertTrue(anySettings.waitForExistence(timeout: 30), "No tabs")
        try XCTSkipIf(app.buttons["Settings tab"].exists, "The bottom tab bar keeps its + on every tab.")

        XCTAssertTrue(addButton.waitForExistence(timeout: 10), "No + on the log")
        still("log")

        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(addButton.waitForNonExistence(timeout: 5), "The + is still there in Settings")
        still("settings")

        let accounts = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Accounts'")).firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 5))
        accounts.tap()
        XCTAssertTrue(app.buttons["New Account"].firstMatch.waitForExistence(timeout: 5), "Accounts didn't open")
        XCTAssertFalse(addButton.exists, "The + is there on a Settings page")
        still("accounts")

        app.buttons["Insights"].firstMatch.tap()
        XCTAssertTrue(addButton.waitForExistence(timeout: 5), "The + didn't come back after Settings")
        still("insights")

        if UIDevice.current.userInterfaceIdiom == .pad {
            // ⌘N works in Settings too, without the button.
            app.buttons["Settings"].firstMatch.tap()
            XCTAssertTrue(addButton.waitForNonExistence(timeout: 5))
            app.typeKey("n", modifierFlags: .command)
        } else {
            addButton.tap()
        }
        XCTAssertTrue(app.buttons["0"].firstMatch.waitForExistence(timeout: 10), "A new transaction didn't open")
    }

    /// "New Transaction" on iPad, "Add New Transaction" in the Duo's side bar.
    private var addButton: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ENDSWITH 'New Transaction'")).firstMatch
    }

    private func still(_ name: String) {
        Thread.sleep(forTimeInterval: 1.6)
        print("UITEST still \(name) \(Date().timeIntervalSince1970)")
        Thread.sleep(forTimeInterval: 0.6)
    }
}
