import XCTest

/// On iPad, sheets float as a card, and the number pads in the add/edit, budget and goal sheets used to take the
/// keyboard's height, which ran past the sheet's bottom and cut off the pad's last row. Each sheet's pad has to fit,
/// in portrait and in landscape.
///
/// Each sheet also prints `UITEST still <name> <time>` in both orientations, which a pull request's `@uitest`
/// screenshot line saves from its recording (see .github/scripts/pr_screenshots.py). The recording keeps the
/// simulator's portrait frame, so landscape stills come out on their side.
final class IPadSheetUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = true
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Sheets only float on iPad.")
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        app?.terminate()
        app = nil
        super.tearDown()
    }

    func testAddSheet() {
        check("add", ["-screenshotAdd"])
    }

    func testEditSheet() {
        check("edit", ["-editNewestTransaction"])
    }

    func testBudgetSheet() {
        // The Plan page reopens on the section it last showed, so ask for budgets: the goal sheet's shots leave it on goals.
        check("budget", ["-planSection", "budgets", "-accountsBudget", "amount"])
    }

    func testGoalSheet() {
        check("goal", ["-planSection", "goals", "-planEditor", "new", "-editorFill", "-editorField", "amount"])
    }

    /// Opens the sheet in portrait, then turns to landscape, and checks the pad's keys are all on screen each time.
    private func check(_ name: String, _ arguments: [String]) {
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "varied", "-skipOnboarding", "-uiTestProbe"] + arguments
        app.launch()

        let zero = app.buttons["0"].firstMatch
        guard zero.waitForExistence(timeout: 30) else {
            // What was on screen instead, for reading the failure from the log.
            // One UITEST line per element: the screenshot step only keeps lines that start that way.
            for line in app.debugDescription.split(separator: "\n") {
                print("UITEST \(name) without a pad: \(line)")
            }
            XCTFail("\(name): the number pad didn't open")
            return
        }
        sleep(2)
        checkPad(name, orientation: "portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        checkPad(name, orientation: "landscape")
    }

    /// The top and bottom rows' keys are hittable and on screen. Whether the sheet cuts the bottom row off shows in
    /// the stills, which is what this mostly takes.
    private func checkPad(_ name: String, orientation: String) {
        print("UITEST still \(name)-\(orientation) \(Date().timeIntervalSince1970)")

        let one = app.buttons["1"].firstMatch
        let zero = app.buttons["0"].firstMatch
        let window = app.windows.firstMatch.frame
        print("UITEST \(name) \(orientation): window \(window); 1 at \(one.frame); 0 at \(zero.frame)")

        XCTAssertTrue(one.isHittable, "\(name) \(orientation): the 1 key isn't on screen")
        XCTAssertTrue(zero.isHittable, "\(name) \(orientation): the 0 key isn't on screen")
        XCTAssertLessThanOrEqual(zero.frame.maxY, window.maxY, "\(name) \(orientation): the 0 key runs off the screen")
    }
}
