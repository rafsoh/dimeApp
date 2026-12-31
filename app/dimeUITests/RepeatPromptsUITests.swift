import XCTest

/// Editing or deleting any payment of a repeat says what happens to the others, whether it's the last one logged,
/// one before it, or the next one in Upcoming.
///
/// `-demoRepeat` adds a car loan every four weeks: two past payments, one two days ago, and the next in Upcoming.
/// Each prompt also prints `UITEST still <name> <time>`, which a pull request's `@uitest` screenshot line saves
/// from its recording (see .github/scripts/pr_screenshots.py).
final class RepeatPromptsUITests: XCTestCase {
    private var app: XCUIApplication!

    /// The loan's rows, from the top of the log.
    private enum Payment: Int {
        case next, last, past
    }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    override func tearDown() {
        app?.terminate()
        app = nil
        super.tearDown()
    }

    private func launch() {
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "minimal", "-demoRepeat", "-skipOnboarding", "-uiTestProbe", "-screenshotTab", "Log"]
        app.launch()
    }

    private func still(_ name: String) {
        sleep(1)
        print("UITEST still \(name) \(Date().timeIntervalSince1970)")
        sleep(1)
    }

    private var rows: [XCUIElement] {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Car loan,")).allElementsBoundByIndex
            .sorted { $0.frame.minY < $1.frame.minY }
    }

    private func open(_ payment: Payment, file: StaticString = #filePath, line: UInt = #line) {
        let first = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Car loan,")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 30), "The loan isn't listed", file: file, line: line)
        sleep(2)
        let listed = rows
        guard listed.count > payment.rawValue else {
            for row in app.debugDescription.split(separator: "\n") { print("UITEST rows: \(row)") }
            return XCTFail("Only \(listed.count) of the loan's payments are listed", file: file, line: line)
        }
        let row = listed[payment.rawValue]
        for _ in 0 ..< 4 where !row.isHittable || row.frame.maxY > app.frame.maxY - 160 { app.swipeUp(velocity: .slow) }
        row.tap()
        // On iPad and the unfolded Duo, a tap shows the payment beside the log, and Edit there opens the sheet.
        if !app.buttons["1"].firstMatch.waitForExistence(timeout: 5), app.buttons["Edit"].firstMatch.exists {
            app.buttons["Edit"].firstMatch.tap()
        }
        XCTAssertTrue(app.buttons["1"].firstMatch.waitForExistence(timeout: 10), "The sheet didn't open", file: file, line: line)
    }

    private func check(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(label) isn't shown", file: file, line: line)
    }

    /// The sheet's own button: on iPad there's another beside the log, under the sheet.
    private func tapDelete(file: StaticString = #filePath, line: UInt = #line) {
        guard let button = app.buttons.matching(NSPredicate(format: "label == %@", "delete transaction")).allElementsBoundByIndex.first(where: { $0.isHittable }) else {
            return XCTFail("There's no delete button", file: file, line: line)
        }
        button.tap()
    }

    private func changeAmountAndSave() {
        app.buttons["1"].firstMatch.tap()
        app.buttons["submit"].firstMatch.tap()
    }

    func testChangingTheLastPaymentAsksAboutLaterOnes() {
        launch()
        open(.last)
        changeAmountAndSave()
        check("Change Later Payments Too?")
        check("Keep Later Payments")
        still("edit")
        app.buttons["Keep Later Payments"].firstMatch.tap()
        XCTAssertTrue(app.buttons["1"].firstMatch.waitForNonExistence(timeout: 8), "The sheet didn't close")
    }

    func testChangingAPastPaymentSaysTheRepeatGoesOn() {
        launch()
        open(.past)
        check("Only this payment changes. It still repeats")
        still("edit-past")
        tapDelete()
        check("Only this payment is deleted. It still repeats")
        still("delete-past")
    }

    func testDeletingTheLastPaymentAsksAboutLaterOnes() {
        launch()
        open(.last)
        tapDelete()
        check("It repeats. Past payments stay")
        check("Delete and Stop Recurring")
        still("delete")
        app.buttons["Delete and Keep Recurring"].firstMatch.tap()
        XCTAssertTrue(app.buttons["1"].firstMatch.waitForNonExistence(timeout: 8), "The sheet didn't close")
    }

    func testDeletingTheNextPaymentAsksAboutLaterOnes() {
        launch()
        open(.next)
        tapDelete()
        check("Delete and Keep Recurring")
        check("Stop Recurring")
        still("delete-next")
    }

    func testPickingAnEnd() {
        launch()
        open(.last)
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "button to edit recurring duration")).firstMatch.tap()
        let custom = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Custom")).firstMatch
        XCTAssertTrue(custom.waitForExistence(timeout: 5), "The repeat menu didn't open")
        still("menu")
        custom.tap()
        let end = app.buttons["repeatEnd"].firstMatch
        XCTAssertTrue(end.waitForExistence(timeout: 5), "There's no end date")
        check("7 payments")
        still("picker")
        end.tap()
        still("picker-calendar")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["Never"].firstMatch.tap()
        XCTAssertEqual(end.value as? String, "Never")
        still("picker-never")
        app.buttons["Save"].firstMatch.tap()
        check("This payment and later ones change.")
        still("edit-repeat")
    }
}
