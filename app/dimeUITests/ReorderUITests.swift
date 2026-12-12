import XCTest

/// Holding a budget, goal or Quick Add template and dragging it moves it to a new spot, and the cards around it
/// make room. Holding the overall budget, which stays put, still opens its menu.
///
/// Each drag also prints `UITEST still <name> <time>` for moments worth a full-size screenshot, which a pull
/// request's `@uitest` screenshot line saves from its recording (see .github/scripts/pr_screenshots.py).
final class ReorderUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    override func tearDown() {
        app?.terminate()
        app = nil
        super.tearDown()
    }

    private func launch(_ arguments: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "varied", "-skipOnboarding", "-uiTestProbe"] + arguments
        app.launch()
    }

    /// The card whose label has `name` in it, once it's on screen.
    private func card(_ name: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let match = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 20), "\(name) isn't showing", file: file, line: line)
        return match
    }

    /// Reading order: top to bottom, then left to right within a row.
    private func comesBefore(_ first: XCUIElement, _ second: XCUIElement) -> Bool {
        let a = first.frame, b = second.frame
        if abs(a.minY - b.minY) > 4 {
            return a.minY < b.minY
        }
        return a.minX < b.minX
    }

    /// Where two cards are, and which buttons are on screen, for reading a failure from the log.
    private func report(_ moment: String, _ first: XCUIElement, _ second: XCUIElement) {
        print("UITEST \(moment): \(first.label) at \(first.frame); \(second.label) at \(second.frame)")
    }

    private func still(_ name: String, at date: Date) {
        print("UITEST still \(name) \(date.timeIntervalSince1970)")
    }

    /// Holds `source`, drags it onto `target` and holds it there a moment, then lets go.
    private func drag(_ source: XCUIElement, onto target: XCUIElement, name: String) {
        let hold: TimeInterval = 2.5
        let start = source.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))

        start.press(forDuration: 1.0, thenDragTo: end, withVelocity: XCUIGestureVelocity(300), thenHoldForDuration: hold)
        // The press returns once the finger lifts: the middle of the hold is the card up under the finger, with
        // the others moved aside.
        still("\(name)-held", at: Date().addingTimeInterval(-hold / 2))
        Thread.sleep(forTimeInterval: 1.5)
        still("\(name)-dropped", at: Date())
    }

    func testDraggingAGoal() {
        launch(["-planSection", "goals"])
        Thread.sleep(forTimeInterval: 2)

        let trip = card("Japan trip")
        let laptop = card("New laptop")
        XCTAssertTrue(comesBefore(trip, laptop), "Japan trip should start before New laptop")
        still("goals-before", at: Date())

        drag(trip, onto: laptop, name: "goals")

        XCTAssertTrue(comesBefore(card("New laptop"), card("Japan trip")), "Japan trip didn't move after New laptop")
    }

    func testDraggingAReachedGoal() {
        launch(["-planSection", "goals", "-demoSecondReachedGoal"])
        Thread.sleep(forTimeInterval: 2)

        // Both are reached, so they're under Done, Concert tickets first.
        let concert = card("Concert tickets")
        let headphones = card("Headphones")
        report("done before", concert, headphones)
        XCTAssertTrue(comesBefore(concert, headphones), "Concert tickets should start before Headphones")

        drag(concert, onto: headphones, name: "done")

        report("done after", card("Concert tickets"), card("Headphones"))
        XCTAssertTrue(comesBefore(card("Headphones"), card("Concert tickets")), "The reached goal didn't move")
    }

    func testDraggingABudgetAndItsMenu() {
        launch(["-planSection", "budgets"])
        Thread.sleep(forTimeInterval: 2)

        // The overall budget stays put, so holding it still opens its menu.
        card("Overall").press(forDuration: 1.2)
        let menuShown = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Edit")).firstMatch.waitForExistence(timeout: 5)
        print("UITEST overall budget menu on hold: \(menuShown); trace: \(trace)")
        XCTAssertTrue(menuShown, "Holding the overall budget didn't open its menu")
        still("budgets-menu", at: Date())
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap()
        Thread.sleep(forTimeInterval: 1)

        let food = card("Food")
        let shopping = card("Shopping")
        report("budgets before", food, shopping)
        XCTAssertTrue(comesBefore(food, shopping))
        still("budgets-before", at: Date())

        drag(food, onto: shopping, name: "budgets")
        report("budgets after", card("Food"), card("Shopping"))
        print("UITEST budget drag trace: \(trace)")
        XCTAssertTrue(comesBefore(card("Shopping"), card("Food")), "Food didn't move after Shopping")
    }

    private var trace: String {
        app.staticTexts["reorderTrace"].firstMatch.label
    }
}
