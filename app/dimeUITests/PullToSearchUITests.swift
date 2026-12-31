import XCTest

/// Pulling the log down past the threshold opens search, and the field has to take the keyboard, as tapping the
/// magnifying glass does. The field expanded without focus for at least one person on iOS 26.
final class PullToSearchUITests: XCTestCase {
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

    private var searchField: XCUIElement {
        app.textFields["Search"].firstMatch
    }

    private var hasFocus: Bool {
        (searchField.value(forKey: "hasKeyboardFocus") as? Bool) ?? false
    }

    func testPullingTheLogFocusesSearch() {
        launch()
        let list = app.scrollViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 30), "The log didn't show")
        sleep(2)

        print("UITEST still pull-before \(Date().timeIntervalSince1970)")
        let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)

        checkFocus("pull")
    }

    /// A quick flick that lets go while the finger is still moving, as a thumb does, so the list bounces back
    /// with momentum while search opens.
    func testFlickingTheLogFocusesSearch() {
        launch()
        let list = app.scrollViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 30), "The log didn't show")
        sleep(2)

        let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        start.press(forDuration: 0, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)

        checkFocus("flick")
    }

    /// Search opened and closed once, then the list scrolled down and back up before pulling again.
    func testPullingAgainFocusesSearch() {
        launch()
        let list = app.scrollViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 30), "The log didn't show")
        sleep(2)

        let top = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        let lower = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        top.press(forDuration: 0.05, thenDragTo: lower, withVelocity: .slow, thenHoldForDuration: 0.2)
        checkFocus("pull-first", types: false)

        app.buttons["Close search"].firstMatch.tap()
        sleep(1)
        list.swipeUp()
        sleep(1)
        list.swipeDown()
        list.swipeDown()
        sleep(2)

        top.press(forDuration: 0.05, thenDragTo: lower, withVelocity: .slow, thenHoldForDuration: 0.2)
        checkFocus("pull-again")
    }

    func testTappingTheMagnifyingGlassFocusesSearch() {
        launch()
        let button = app.buttons["Search"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 30), "The search button didn't show")
        sleep(2)
        button.tap()

        checkFocus("tap")
    }

    func testTotalMenu() {
        for (name, heading, extra) in [("net", "Net total", [String]()), ("balances", "Net worth", ["-demoBalances", "-demoAccounts"])] {
            app = XCUIApplication()
            app.launchArguments = ["-demoData", "varied", "-skipOnboarding", "-uiTestProbe"] + extra
            app.launch()
            let title = app.staticTexts[heading].firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 30), "No \(heading)")
            sleep(3)
            title.press(forDuration: 1.2)
            sleep(2)
            print("UITEST still \(name)-menu \(Date().timeIntervalSince1970)")
            for option in ["Total Spent", "Total Income", "Net Total", "Balances"] {
                let row = app.buttons[option].firstMatch
                XCTAssertTrue(row.exists, "No \(option)")
                guard row.exists else { continue }
                print("UITEST \(name) \(option): row \(row.frame) selected \(row.isSelected) text \(row.staticTexts.firstMatch.exists ? "\(row.staticTexts.firstMatch.frame)" : "-")")
            }
            sleep(1)
            if name == "net" {
                app.buttons["Net Total"].firstMatch.tap()
                sleep(2)
                XCTAssertTrue(app.staticTexts["Net total"].firstMatch.exists, "Picking the checked option changed it")
                print("UITEST still net-repicked \(Date().timeIntervalSince1970)")
                sleep(1)
            }
            app.terminate()
        }
    }

    private func checkFocus(_ name: String, types: Bool = true) {
        let keyboard = app.keyboards.firstMatch.waitForExistence(timeout: 3)
        print("UITEST still \(name)-after \(Date().timeIntervalSince1970)")
        print("UITEST \(name): field exists \(searchField.exists), focus \(hasFocus), keyboard \(keyboard)")
        XCTAssertTrue(searchField.exists, "\(name): search didn't open")
        XCTAssertTrue(hasFocus, "\(name): the search field didn't take focus")
        XCTAssertTrue(keyboard, "\(name): the keyboard didn't come up")

        // Typing has to land in the field.
        if types, hasFocus {
            app.typeText("cof")
            XCTAssertEqual(searchField.value as? String, "cof", "\(name): typing didn't reach the field")
        }
    }
}
