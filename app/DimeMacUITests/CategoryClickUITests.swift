//
//  CategoryClickUITests.swift
//  DimeMacUITests
//
//  Adds, edits, reorders and deletes categories in Settings, and adds a category and an account from inside the
//  New Transaction sheet, by clicking. Runs against the in-memory demo store.
//

import XCTest

final class CategoryClickUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "empty", "-macDemo", "YES", "-macWindowSize", "700x640"]
        app.launch()
        app.activate()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        sleep(1)
    }

    override func tearDown() {
        app.terminate()
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func row(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "category-\(name)").firstMatch
    }

    private func pickEmoji(_ search: String, in sheet: XCUIElement) {
        sheet.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Choose Emoji' OR label BEGINSWITH 'Emoji,'")).firstMatch.click()
        XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 2))
        app.typeText(search)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.popovers.firstMatch.waitForNonExistence(timeout: 2))
    }

    private func typeName(_ name: String) {
        let field = app.textFields["categoryName"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 2))
        field.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(name)
    }

    func testCategoriesInSettings() {
        app.typeKey(",", modifierFlags: .command)
        let tab = app.buttons["Categories"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 3))
        XCTAssertTrue(tab.isHittable)
        tab.click()
        XCTAssertTrue(row("Food").waitForExistence(timeout: 2))
        screenshot("categories")

        // Add
        app.buttons["newCategory"].click()
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 2))
        XCTAssertFalse(sheet.buttons["Add"].isEnabled)
        let height = sheet.frame.height
        sheet.buttons["Income"].click()
        XCTAssertEqual(sheet.frame.height, height, accuracy: 0.5, "Switching to Income moved the sheet")
        sheet.buttons["Expense"].click()
        pickEmoji("tooth", in: sheet)
        typeName("Dentist")
        screenshot("category-new")
        sheet.buttons["Add"].click()
        XCTAssertTrue(row("Dentist").waitForExistence(timeout: 2))

        // A repeated name is refused, and the sheet stays.
        app.buttons["newCategory"].click()
        pickEmoji("rocket", in: sheet)
        typeName("Dentist")
        sheet.buttons["Add"].click()
        XCTAssertTrue(sheet.staticTexts["Another category has this name."].waitForExistence(timeout: 2))
        screenshot("category-repeat")
        sheet.buttons["Cancel"].click()

        // Rename
        row("Food").click()
        typeName("Eating Out")
        screenshot("category-edit")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(row("Eating Out").waitForExistence(timeout: 2))

        // Drag the first below the third.
        let before = row("Eating Out").frame.minY
        row("Eating Out").press(forDuration: 0.3, thenDragTo: row("Coffee"))
        sleep(1)
        XCTAssertGreaterThan(row("Eating Out").frame.minY, before, "Dragging didn't move the category")
        screenshot("categories-reordered")

        // Delete one with transactions: it asks what happens to them.
        row("Eating Out").rightClick()
        // The Edit menu has a Delete too, which isn't on screen.
        app.menuItems.matching(identifier: "Delete").allElementsBoundByIndex.first { $0.isHittable }?.click()
        XCTAssertTrue(sheet.buttons["Delete Category"].waitForExistence(timeout: 2))
        XCTAssertTrue(sheet.buttons["Move to"].exists)
        XCTAssertTrue(sheet.buttons["Delete them"].exists)
        screenshot("category-delete")
        sheet.buttons["Delete Category"].click()
        XCTAssertTrue(row("Eating Out").waitForNonExistence(timeout: 2))
    }

    private func group(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "group-\(name)").firstMatch
    }

    func testGroupsInSettings() {
        app.typeKey(",", modifierFlags: .command)
        app.buttons["Categories"].firstMatch.click()
        XCTAssertTrue(row("Food").waitForExistence(timeout: 2))

        // Make one: it needs a name and a category.
        app.buttons["newGroup"].click()
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 2))
        app.typeText("Eating")
        XCTAssertFalse(sheet.buttons["Add"].isEnabled)
        sheet.buttons["groupCategories"].click()
        app.buttons["tick-Food"].click()
        app.buttons["tick-Coffee"].click()
        screenshot("group-new-ticking")
        app.typeKey(.escape, modifierFlags: [])
        screenshot("group-new")
        sheet.buttons["Add"].click()
        XCTAssertTrue(group("Eating").waitForExistence(timeout: 2))
        XCTAssertGreaterThan(row("Food").frame.minY, group("Eating").frame.minY)
        screenshot("groups")

        // Drag a category in, just under the group's name.
        row("Transport").press(forDuration: 0.3, thenDragTo: row("Food"))
        sleep(1)
        screenshot("groups-dragged-in")
        XCTAssertTrue(group("Eating").label.contains("3 categories"), "Dragging Transport in did nothing: \(group("Eating").label)")

        // Open it in place, and rename it.
        group("Eating").click()
        let field = app.textFields["groupName"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 2))
        screenshot("group-edit")
        field.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("Food & drink")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(group("Food & drink").waitForExistence(timeout: 2))

        // Take a category out, then ungroup: every category stays.
        row("Coffee").rightClick()
        app.menuItems["Remove from Food & drink"].click()
        XCTAssertTrue(row("Coffee").waitForExistence(timeout: 2))
        sleep(1)
        XCTAssertTrue(group("Food & drink").label.contains("2 categories"), "Removing Coffee did nothing: \(group("Food & drink").label)")
        group("Food & drink").rightClick()
        screenshot("group-menu")
        app.menuItems["Ungroup"].click()
        let confirm = app.sheets.buttons["Ungroup"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 2))
        screenshot("group-ungroup")
        confirm.click()
        XCTAssertTrue(group("Food & drink").waitForNonExistence(timeout: 2))
        XCTAssertTrue(row("Food").exists)
        XCTAssertTrue(row("Coffee").exists)
        XCTAssertTrue(row("Transport").exists)
    }

    func testAddingACategoryAndAnAccountFromTheEditorKeepsWhatWasTyped() {
        app.typeKey("n", modifierFlags: .command)
        let editor = app.sheets.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 2))
        app.typeText("42.5")

        editor.buttons["editorCategory"].click()
        screenshot("editor-category-menu")
        app.buttons["menu-New Category"].click()
        XCTAssertTrue(app.textFields["categoryName"].waitForExistence(timeout: 2))
        let sheet = app.sheets.containing(.textField, identifier: "categoryName").firstMatch
        pickEmoji("tooth", in: sheet)
        typeName("Dentist")
        screenshot("editor-new-category")
        app.buttons["Add"].firstMatch.click()
        XCTAssertTrue(app.textFields["categoryName"].waitForNonExistence(timeout: 2))
        XCTAssertEqual(editor.buttons["editorCategory"].value as? String, "Dentist", "The new category isn't selected")

        editor.buttons["editorAccount"].click()
        app.buttons["menu-New Account"].click()
        XCTAssertTrue(app.buttons["Add Account"].waitForExistence(timeout: 2))
        app.textFields["Name, such as Savings or Card"].firstMatch.click()
        app.typeText("Holiday Card")
        app.buttons["Add Account"].click()
        XCTAssertTrue(app.buttons["Add Account"].waitForNonExistence(timeout: 2))
        XCTAssertEqual(editor.buttons["editorAccount"].value as? String, "Holiday Card", "The new account isn't selected")
        XCTAssertEqual(editor.textFields["amount"].firstMatch.value as? String, "42.5", "The amount was lost")
        screenshot("editor-after")
        editor.buttons["Add Expense"].click()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 3))
    }
}
