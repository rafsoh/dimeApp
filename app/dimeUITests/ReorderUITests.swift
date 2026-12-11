import XCTest

/// Holding a budget, goal or Quick Add template and dragging it moves it to a new spot, and the cards around it
/// make room. Holding without dragging still opens a budget's menu.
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
        app.launchArguments = ["-demoData", "varied", "-skipOnboarding"] + arguments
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
        launch(["-planSection", "goals"])
        Thread.sleep(forTimeInterval: 2)

        // Concert tickets and Investing are reached, so they're under Done.
        let concert = card("Concert tickets")
        let investing = card("Investing")
        let first = comesBefore(concert, investing) ? concert : investing
        let second = first == concert ? investing : concert
        let firstLabel = first.label

        drag(first, onto: second, name: "done")

        let moved = app.buttons.matching(NSPredicate(format: "label == %@", firstLabel)).firstMatch
        XCTAssertTrue(comesBefore(second, moved), "The reached goal didn't move")
    }

    func testDraggingABudgetAndItsMenu() {
        launch(["-planSection", "budgets"])
        Thread.sleep(forTimeInterval: 2)

        let food = card("Food")
        let shopping = card("Shopping")
        XCTAssertTrue(comesBefore(food, shopping))
        still("budgets-before", at: Date())

        drag(food, onto: shopping, name: "budgets")
        XCTAssertTrue(comesBefore(card("Shopping"), card("Food")), "Food didn't move after Shopping")

        // Holding without moving opens its menu, as before.
        card("Groceries").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 5), "Holding a budget didn't open its menu")
        still("budgets-menu", at: Date())
    }
}
