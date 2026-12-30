//
//  SavingsClickUITests.swift
//  DimeMacUITests
//
//  Makes, edits, moves money in and out of, and deletes a goal and a debt, by clicking. Runs against the
//  in-memory demo store.
//

import XCTest

final class SavingsClickUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "empty", "-macDemo", "-macPage", "accounts", "-macWindowSize", "1280x800"]
        app.launch()
        app.activate()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        sleep(1)
    }

    override func tearDown() {
        app.terminate()
    }

    private var sheet: XCUIElement { app.sheets.firstMatch }

    private func card(_ name: String) -> XCUIElement {
        app.buttons.matching(identifier: "savings-\(name)").firstMatch
    }

    private func type(_ text: String, into identifier: String) {
        let field = sheet.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 2), identifier)
        field.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(text)
    }

    private func press(_ button: String) {
        let button = sheet.buttons[button].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 2))
        XCTAssertTrue(button.isEnabled)
        button.click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 3), "The sheet stayed open")
    }

    private func menu(_ item: String, on card: XCUIElement) {
        card.rightClick()
        XCTAssertTrue(app.menuItems[item].firstMatch.waitForExistence(timeout: 2))
        // The Edit menu has a Delete too, which isn't on screen.
        app.menuItems.matching(identifier: item).allElementsBoundByIndex.first { $0.isHittable }?.click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 2))
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func openNew(_ kind: String) {
        app.buttons["newAccount"].firstMatch.click()
        let item = app.buttons["menu-\(kind)"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 2))
        item.click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 2))
    }

    /// Opens the row in place, then its editor.
    private func edit(_ card: XCUIElement) {
        card.click()
        let edit = app.buttons["editAccount"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 2), "Clicking the row didn't open it")
        edit.click()
        XCTAssertTrue(sheet.waitForExistence(timeout: 2))
    }

    func testGoalFromStartToFinish() {
        openNew("Goal")
        XCTAssertFalse(sheet.buttons["Add Goal"].isEnabled)
        type("Test boat", into: "savingsName")
        type("1000", into: "savingsAmount")
        screenshot("goal-new")
        press("Add Goal")

        let goal = card("Test boat")
        XCTAssertTrue(goal.waitForExistence(timeout: 2))
        menu("Add Money", on: goal)
        XCTAssertFalse(sheet.buttons["Add Money"].isEnabled)
        type("250", into: "moneyAmount")
        screenshot("goal-add-money")
        press("Add Money")
        XCTAssertTrue(goal.label.contains("$250.00"), goal.label)

        menu("Take Out", on: goal)
        type("50", into: "moneyAmount")
        press("Take Out")
        XCTAssertTrue(goal.label.contains("$200.00"), goal.label)

        edit(goal)
        type("400", into: "savingsAmount")
        screenshot("goal-edit")
        press("Save")
        XCTAssertTrue(goal.label.contains("of $400"), goal.label)
        screenshot("goals")

        menu("Delete", on: goal)
        screenshot("goal-delete")
        press("Delete Goal")
        XCTAssertTrue(goal.waitForNonExistence(timeout: 2))
    }

    func testDebtPaymentAndCharge() {
        openNew("Debt")
        type("Test loan", into: "savingsName")
        type("1000", into: "savingsAmount")
        screenshot("debt-new")
        press("Add Debt")

        let debt = card("Test loan")
        XCTAssertTrue(debt.waitForExistence(timeout: 2))
        menu("Record Payment", on: debt)
        type("400", into: "moneyAmount")
        press("Record Payment")
        XCTAssertTrue(debt.label.contains("$600.00"), debt.label)

        menu("Add Charge", on: debt)
        type("100", into: "moneyAmount")
        press("Add Charge")
        XCTAssertTrue(debt.label.contains("$700.00"), debt.label)

        // Renaming leaves what's owed alone.
        edit(debt)
        type("Test card", into: "savingsName")
        press("Save")
        let renamed = card("Test card")
        XCTAssertTrue(renamed.waitForExistence(timeout: 2))
        XCTAssertTrue(renamed.label.contains("$700.00"), renamed.label)

        menu("Delete", on: renamed)
        press("Delete Debt")
        XCTAssertTrue(renamed.waitForNonExistence(timeout: 2))
    }
}
