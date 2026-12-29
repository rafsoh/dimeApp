//
//  CurrencyUITests.swift
//  DimeMacUITests
//
//  Picks a transaction's currency with the mouse and the keyboard, and undoes and redoes changing it.
//

import XCTest

final class CurrencyUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "empty", "-macDemo", "-macWindowSize", "1280x800"]
        app.launch()
        app.activate()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
    }

    override func tearDown() { app.terminate() }

    private func text(_ identifier: String) -> String {
        let element = app.staticTexts[identifier]
        return (element.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? element.label
    }

    private func expectCurrency(_ name: String, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(3)
        while !text("currencyName").hasPrefix(name) && Date() < deadline { usleep(100_000) }
        XCTAssertTrue(text("currencyName").hasPrefix(name), "Shows \(text("currencyName")), not \(name)", line: line)
    }

    private func closeEditor(saving: Bool) {
        app.typeKey(saving ? .return : .escape, modifierFlags: [])
        XCTAssertTrue(app.textFields["amount"].waitForNonExistence(timeout: 3))
    }

    /// Opens the selected transaction, as Return in the Log does.
    private func openSelected() {
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.textFields["amount"].waitForExistence(timeout: 3))
    }

    func testPickingChangingAndUndoingACurrency() {
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(app.textFields["amount"].waitForExistence(timeout: 3))
        app.typeText("20.50")

        // With the mouse, then search and Return.
        app.buttons["currency"].click()
        XCTAssertTrue(app.descendants(matching: .any)["floatingPanel"].firstMatch.waitForExistence(timeout: 2), "Clicking the currency did nothing")
        app.typeText("euro")
        app.typeKey(.return, modifierFlags: [])
        expectCurrency("Euro")
        XCTAssertEqual(app.textFields["amount"].value as? String, "20.50")
        closeEditor(saving: true)

        // With the keyboard, on the saved one. Yen has no decimals.
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.upArrow, modifierFlags: [])
        openSelected()
        expectCurrency("Euro")
        app.typeKey("c", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.descendants(matching: .any)["floatingPanel"].firstMatch.waitForExistence(timeout: 2), "⇧⌘C did nothing")
        app.typeText("JPY")
        app.typeKey(.return, modifierFlags: [])
        expectCurrency("Japanese Yen")
        XCTAssertEqual(app.textFields["amount"].value as? String, "20")
        closeEditor(saving: true)

        app.typeKey("z", modifierFlags: .command)
        openSelected()
        expectCurrency("Euro")
        XCTAssertEqual(app.textFields["amount"].value as? String, "20.5")
        closeEditor(saving: false)

        app.typeKey("z", modifierFlags: [.command, .shift])
        openSelected()
        expectCurrency("Japanese Yen")
        closeEditor(saving: false)
    }

    func testEscapeClosesOnlyTheCurrencyList() {
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(app.textFields["amount"].waitForExistence(timeout: 3))
        app.buttons["currency"].click()
        XCTAssertTrue(app.descendants(matching: .any)["floatingPanel"].firstMatch.waitForExistence(timeout: 2))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.descendants(matching: .any)["floatingPanel"].firstMatch.waitForNonExistence(timeout: 2))
        XCTAssertTrue(app.textFields["amount"].exists, "Esc closed the whole sheet")
    }
}
