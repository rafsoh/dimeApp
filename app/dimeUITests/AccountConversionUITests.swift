import XCTest

/// An account made a debt in Settings › Accounts stays listed there, under Debts, where it can be opened, made an
/// everyday account again or deleted.
///
/// `-accountsConvert` adds a Savings account and asks to make it a debt, as holding its row does: XCUITest waits
/// minutes for a held row's menu to settle.
///
/// Prints `UITEST still <name> <time>` on each screen, for a pull request's `@uitest` line (see
/// .github/scripts/pr_screenshots.py).
final class AccountConversionUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "minimal", "-accountsConvert", "-skipOnboarding", "-uiTestProbe", "-screenshotTab", "Settings", "-settingsPage", "accounts"]
        app.launch()

        confirm("Make It a Debt", timeout: 30)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Savings disappeared once it was a debt")
        XCTAssertTrue(debtsHeader.waitForExistence(timeout: 5), "There's no Debts section")
        XCTAssertFalse(button("Add Savings").exists, "Savings is suggested though a debt has its name")
    }

    override func tearDown() {
        app?.terminate()
        app = nil
        super.tearDown()
    }

    func testADebtStaysListedAndCanBeSwitchedBack() {
        still("listed")

        row.tap()
        XCTAssertTrue(button("Pay").waitForExistence(timeout: 10), "The debt's sheet didn't open")
        still("detail")

        button("More").tap()
        let item = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Make It an Everyday Account")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "The debt's menu has no way back")
        item.tap()
        confirm("Make It an Everyday Account")

        XCTAssertTrue(button("Pay").waitForNonExistence(timeout: 10), "The debt's sheet stayed open")
        XCTAssertTrue(debtsHeader.waitForNonExistence(timeout: 10), "Savings is still under Debts")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Savings isn't back with the accounts")
        still("back")
    }

    func testADebtCanBeDeletedFromItsRow() {
        sleep(1)
        row.swipeLeft()
        let swipe = button("Delete Debt")
        XCTAssertTrue(swipe.waitForExistence(timeout: 5), "Swiping the debt offers no delete")
        swipe.tap()

        let delete = button("Delete")
        XCTAssertTrue(delete.waitForExistence(timeout: 10), "Deleting the debt didn't ask first")
        still("delete")
        delete.tap()

        XCTAssertTrue(row.waitForNonExistence(timeout: 10), "The debt is still listed")
        XCTAssertTrue(button("Add Savings").waitForExistence(timeout: 10), "Savings is still taken")
    }

    // MARK: Steps

    private func confirm(_ label: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(button("Cancel").waitForExistence(timeout: timeout), "\(label) didn't ask first", file: file, line: line)
        sleep(1)
        button(label).tap()
        XCTAssertTrue(button("Cancel").waitForNonExistence(timeout: 10), "\(label) didn't close", file: file, line: line)
    }

    private var row: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Savings")).firstMatch
    }

    private var debtsHeader: XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Debts")).firstMatch
    }

    private func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func still(_ name: String) {
        sleep(1)
        print("UITEST still \(name) \(Date().timeIntervalSince1970)")
        sleep(1)
    }
}
