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

    /// Only there while search is open. The field itself is always in the header, just hidden, so finding it doesn't
    /// mean search opened.
    private var closeButton: XCUIElement {
        app.buttons["Close search"].firstMatch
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
        // On a slow simulator some flicks are too short-lived to count as a pull, so search never opens. That says
        // nothing about focus, which is what this checks, so flick again.
        for flick in 1 ... 3 {
            start.press(forDuration: 0, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
            if closeButton.waitForExistence(timeout: 3) { break }
            print("UITEST flick: flick \(flick) didn't open search")
        }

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

        closeButton.tap()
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

    private func checkFocus(_ name: String, types: Bool = true) {
        guard closeButton.waitForExistence(timeout: 3) else {
            XCTFail("\(name): search didn't open")
            return
        }
        let keyboard = app.keyboards.firstMatch.waitForExistence(timeout: 3)
        print("UITEST still \(name)-after \(Date().timeIntervalSince1970)")
        print("UITEST \(name): search open, focus \(hasFocus), keyboard \(keyboard)")
        XCTAssertTrue(hasFocus, "\(name): the search field didn't take focus")
        XCTAssertTrue(keyboard, "\(name): the keyboard didn't come up")

        // Typing has to land in the field.
        if types, hasFocus {
            app.typeText("cof")
            XCTAssertEqual(searchField.value as? String, "cof", "\(name): typing didn't reach the field")
        }
    }
}
