//
//  MenuUITests.swift
//  DimeMacUITests
//
//  Drives Dime's own menus and calendar in New Transaction the way a Mac menu is used.
//

import XCTest

final class MenuUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "empty", "-macDemo", "-macWindowSize", "1280x800"]
        app.launch()
        app.activate()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(app.textFields["amount"].waitForExistence(timeout: 3))
    }

    override func tearDown() { app.terminate() }

    private var panel: XCUIElement { app.descendants(matching: .any)["floatingPanel"].firstMatch }
    private func field(_ value: String) -> XCUIElement {
        app.sheets.firstMatch.buttons.matching(NSPredicate(format: "value == %@", value)).firstMatch
    }

    func testKeysTypingAndEscape() {
        field("Never").click()
        XCTAssertTrue(panel.waitForExistence(timeout: 2))
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(field("Daily").waitForExistence(timeout: 2), "Down and Return didn't choose Daily")

        field("Daily").click()
        app.typeText("mo")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(field("Monthly").waitForExistence(timeout: 2), "Typing didn't select Monthly")

        field("Monthly").click()
        app.typeKey(.home, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(panel.waitForNonExistence(timeout: 2))
        XCTAssertTrue(field("Monthly").exists, "Esc changed the choice or closed the sheet")
    }

    func testClickingPressingAndClickingAway() {
        field("Never").click()
        app.buttons["menu-Weekly"].click()
        XCTAssertTrue(field("Weekly").waitForExistence(timeout: 2), "Clicking an item didn't choose it")

        // Press, drag two rows down from the field's own height, let go.
        let repeats = field("Weekly")
        let start = repeats.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        // The field, the gap, the menu's inset, then half a row: the first item, Never.
        start.press(forDuration: 0.6, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 14 + 6 + 4 + 14)))
        XCTAssertTrue(field("Never").waitForExistence(timeout: 2), "Press, drag and release didn't choose")

        field("Never").click()
        XCTAssertTrue(panel.waitForExistence(timeout: 2))
        app.textFields["amount"].click()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 2), "Clicking away didn't close the menu")
    }

    func testCalendarKeysAndTypedTime() {
        let date = app.buttons["date"]
        date.click()
        XCTAssertTrue(panel.waitForExistence(timeout: 2))
        app.typeKey(.leftArrow, modifierFlags: [])
        let time = app.textFields["time"]
        time.doubleClick()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("9:05 am")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(panel.waitForNonExistence(timeout: 2))
        let label = date.value as? String ?? ""
        XCTAssertTrue(label.hasPrefix("Yesterday") && label.contains("9:05"), "The date reads \(label)")
    }
}
