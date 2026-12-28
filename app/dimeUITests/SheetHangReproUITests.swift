import XCTest

/// Opens and closes the add and edit transaction sheets again and again, timing each, to reproduce DIME-IOS-6D:
/// a fatal hang on iOS 17 that starts as one of these sheets is presented. Only run by the iOS 17 repro workflow.
final class SheetHangReproUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    override func tearDown() {
        app?.terminate()
        app = nil
        super.tearDown()
    }

    private func launch() {
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "varied", "-skipOnboarding", "-uiTestProbe"]
        app.launch()
    }

    private var pad: XCUIElement { app.buttons["0"].firstMatch }

    /// Waits for the number pad, and logs how long the sheet took.
    @discardableResult
    private func timeSheet(_ name: String, round: Int, open: () -> Void) -> Bool {
        let start = Date()
        open()
        let opened = pad.waitForExistence(timeout: 20)
        let seconds = Date().timeIntervalSince(start)
        print(String(format: "UITEST REPRO %@ round %d: %@ after %.2fs", name, round, opened ? "open" : "NOT OPEN", seconds))
        if !opened {
            for line in app.debugDescription.split(separator: "\n").prefix(60) {
                print("UITEST REPRO screen: \(line)")
            }
            XCTFail("\(name) round \(round): the sheet didn't open within 20s")
            return false
        }
        if seconds > 3 {
            print("UITEST REPRO SLOW \(name) round \(round)")
        }
        return true
    }

    private func close() {
        let close = app.buttons["Close"].firstMatch
        if close.waitForExistence(timeout: 5) {
            close.tap()
        } else {
            app.swipeDown()
        }
        _ = pad.waitForNonExistence(timeout: 10)
        sleep(1)
    }

    func testAddSheetRepeatedly() {
        launch()
        let add = app.buttons["Add New Transaction"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 30), "no add button")
        sleep(2)

        for round in 1 ... 12 {
            guard timeSheet("add", round: round, open: { add.tap() }) else { return }
            // Typing into the note brings up the system keyboard, as people do before saving.
            close()
        }
    }

    func testEditSheetRepeatedly() {
        launch()
        sleep(3)

        for round in 1 ... 12 {
            let rows = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", ", "))
            guard let row = rows.allElementsBoundByIndex.first(where: { $0.isHittable && $0.elementType == .button }) ?? rows.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
                XCTFail("no transaction row")
                return
            }
            guard timeSheet("edit", round: round, open: { row.tap() }) else { return }
            close()
        }
    }
}

private extension XCUIElement {
    func waitForNonExistence(timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while exists && Date() < end {
            Thread.sleep(forTimeInterval: 0.2)
        }
        return !exists
    }
}
