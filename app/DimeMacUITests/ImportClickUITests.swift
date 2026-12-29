//
//  ImportClickUITests.swift
//  DimeMacUITests
//
//  Imports a small sample into the in-memory demo store by clicking through every step, then again to see that
//  nothing is added twice.
//

import XCTest

final class ImportClickUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        // Data is the fifth tab.
        app.launchArguments = ["-demoData", "empty", "-macDemo", "-macImportSample", "-macSettingsTab", "4"]
        app.launch()
        app.activate()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        app.typeKey(",", modifierFlags: .command)
    }

    override func tearDown() {
        app.terminate()
    }

    private var next: XCUIElement { app.buttons["importNext"].firstMatch }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Opens the sample and goes on to the review.
    private func openAndReview(shots: Bool) {
        let button = app.buttons["Import CSV…"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 3))
        button.click()
        for step in ["columns", "categories", "accounts"] {
            XCTAssertTrue(next.waitForExistence(timeout: 3))
            XCTAssertTrue(next.isEnabled, "Stuck on \(step)")
            if shots { screenshot("import-\(step)") }
            next.click()
        }
    }

    func testImportingTwiceAddsNothingTheSecondTime() {
        openAndReview(shots: true)
        XCTAssertTrue(app.buttons["Import 3"].waitForExistence(timeout: 2) || next.label == "Import 3", next.label)
        screenshot("import-review")
        next.click()
        XCTAssertTrue(app.staticTexts["Import complete"].waitForExistence(timeout: 5))
        screenshot("import-done")
        next.click()
        XCTAssertTrue(next.waitForNonExistence(timeout: 3))

        openAndReview(shots: false)
        XCTAssertFalse(next.isEnabled, "The same file can be imported twice without turning Skip duplicates off")
        screenshot("import-duplicates")
    }
}
