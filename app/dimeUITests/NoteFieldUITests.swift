import XCTest

/// The note's text field on a new transaction: typing tags, picking one, and closing the keyboard.
///
/// It prints `UITEST still <name> <time>` at each step, which a pull request's `@uitest` screenshot line saves
/// from its recording (see .github/scripts/pr_screenshots.py).
final class NoteFieldUITests: XCTestCase {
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

    private func still(_ name: String) {
        sleep(1)
        print("UITEST still \(name) \(Date().timeIntervalSince1970)")
        sleep(1)
    }

    func testTypingALongNoteWithTags() {
        app = XCUIApplication()
        app.launchArguments = ["-demoData", "varied", "-demoTags", "-skipOnboarding", "-screenshotAdd", "-screenshotSuggestions", "none", "-demoColourScheme", "2"]
        app.launch()

        let note = app.textFields["Note"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 30), "There's no note field")
        sleep(2)
        note.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "The keyboard didn't open")

        // Wider than the field, so it scrolls.
        note.typeText("#osaka and a very late dinner in #kyoto")
        XCTAssertEqual(note.value as? String, "#osaka and a very late dinner in #kyoto")
        still("long")

        // A suggestion takes the place of the word being typed, and typing carries on after it.
        note.typeText(" #jap")
        let japan = app.buttons.matching(NSPredicate(format: "label == %@", "Tag, japan")).firstMatch
        XCTAssertTrue(japan.waitForExistence(timeout: 5), "#japan isn't suggested")
        japan.tap()
        note.typeText("x")
        XCTAssertEqual(note.value as? String, "#osaka and a very late dinner in #kyoto #japan x")
        still("picked")

        note.typeText("\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10), "Done didn't close the keyboard")
        XCTAssertEqual(note.value as? String, "#osaka and a very late dinner in #kyoto #japan x")
        still("closed")
    }
}
