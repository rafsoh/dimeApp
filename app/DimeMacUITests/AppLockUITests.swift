//
//  AppLockUITests.swift
//  DimeMacUITests
//
//  While Dime is locked, nothing behind the lock can be read, clicked or opened from the menus. Unlocking itself needs
//  a person's finger or password, so it's checked by hand.
//

import XCTest

final class AppLockUITests: XCTestCase {
    private var app: XCUIApplication!

    override func tearDown() {
        // Also closes the system's password prompt.
        app.terminate()
    }

    private func launch(_ extra: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "empty", "-macDemo", "-macPage", "plan", "-appLockEnabled", "YES"] + extra
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
    }

    func testLockedShowsNothing() {
        launch([])
        XCTAssertTrue(app.buttons["unlockDime"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Edit Overall Budget…"].exists)
        XCTAssertFalse(app.buttons["Hide Sidebar"].exists)
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = "app-lock"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testUnlockedShowsThePage() {
        launch(["-appLockUnlocked"])
        XCTAssertFalse(app.buttons["unlockDime"].firstMatch.waitForExistence(timeout: 1))
        XCTAssertTrue(app.buttons["Hide Sidebar"].firstMatch.waitForExistence(timeout: 3))
    }
}
