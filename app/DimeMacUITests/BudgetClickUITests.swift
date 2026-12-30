//
//  BudgetClickUITests.swift
//  DimeMacUITests
//
//  Makes, edits and deletes the overall budget and a category's by clicking, in the smallest window with the
//  sidebar hidden. Runs against the in-memory demo store.
//

import XCTest

final class BudgetClickUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "empty", "-macDemo", "-macWindowSize", "700x640"]
        app.launch()
        app.activate()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        sleep(1)
        app.typeKey("3", modifierFlags: .command)
        let hide = app.buttons["Hide Sidebar"]
        if hide.exists && hide.isHittable { hide.click() }
    }

    override func tearDown() {
        app.terminate()
    }

    private var sheet: XCUIElement { app.sheets.firstMatch }

    private func waitForSheetToClose() {
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 3), "The budget sheet stayed open")
    }

    private func typeAmount(_ amount: String) {
        let field = sheet.descendants(matching: .any).matching(identifier: "budgetAmount").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 2))
        field.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(amount)
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Deletes the overall budget if the demo has one, so the test starts without.
    private func deleteOverallIfThere() {
        let edit = app.buttons["Edit Overall Budget"]
        guard edit.waitForExistence(timeout: 1) else { return }
        edit.click()
        deleteFromSheet()
    }

    private func deleteFromSheet() {
        XCTAssertTrue(sheet.buttons["Delete Budget"].waitForExistence(timeout: 2))
        sheet.buttons["Delete Budget"].click()
        // The question's button has the same name as the one that asked it, and is over it.
        let named = app.buttons.matching(NSPredicate(format: "label == %@ OR title == %@", "Delete Budget", "Delete Budget"))
        let deadline = Date().addingTimeInterval(2)
        while named.count < 2, Date() < deadline { usleep(100_000) }
        XCTAssertGreaterThan(named.count, 1, "Deleting didn't ask first")
        named.allElementsBoundByIndex.last { $0.isHittable }?.click()
        waitForSheetToClose()
    }

    func testOverallBudgetCanBeMadeEditedAndDeleted() {
        deleteOverallIfThere()

        let set = app.buttons["Set Overall Budget"]
        XCTAssertTrue(set.waitForExistence(timeout: 2))
        XCTAssertTrue(set.isHittable)
        set.click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 2))
        XCTAssertFalse(sheet.buttons["Add Budget"].isEnabled, "A budget without an amount can be added")
        // Letters are refused, so there's still no amount.
        typeAmount("abc")
        XCTAssertFalse(sheet.buttons["Add Budget"].isEnabled)
        typeAmount("2500")
        screenshot("budget-new-overall")
        sheet.buttons["Add Budget"].click()
        waitForSheetToClose()

        let edit = app.buttons["Edit Overall Budget"]
        XCTAssertTrue(edit.waitForExistence(timeout: 2))
        screenshot("plan-overall")
        edit.click()
        typeAmount("1800")
        screenshot("budget-edit-overall")
        sheet.buttons["Save"].click()
        waitForSheetToClose()

        edit.click()
        deleteFromSheet()
        XCTAssertTrue(set.waitForExistence(timeout: 2))
        screenshot("plan-no-overall")
    }

    func testCategoryBudgetRowOpensAndCancels() {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Food,")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 2))
        XCTAssertTrue(row.isHittable)
        row.click()
        let edit = app.buttons["editBudget"]
        XCTAssertTrue(edit.waitForExistence(timeout: 2), "The budget didn't open in place")
        screenshot("plan-open")
        edit.click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 2))
        let height = sheet.frame.height
        screenshot("budget-edit-category")
        // Nothing moves as the period changes.
        for period in ["Every day", "Every week", "Every year", "Every month"] {
            sheet.buttons.matching(identifier: "budgetPeriod").firstMatch.click()
            app.menuItems[period].click()
            XCTAssertEqual(sheet.frame.height, height, accuracy: 0.5, "\(period) changed the sheet's height")
            screenshot("budget-\(period.lowercased().replacingOccurrences(of: " ", with: "-"))")
        }
        sheet.buttons["Cancel"].click()
        waitForSheetToClose()
        XCTAssertTrue(row.exists)
    }
}
