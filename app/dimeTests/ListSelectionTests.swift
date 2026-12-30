//
//  ListSelectionTests.swift
//  dimeTests
//
//  The Mac Log's selection: clicks, arrow keys, Select All, and what's selected after a delete.
//

import XCTest

final class ListSelectionTests: XCTestCase {
    private let rows = ["a", "b", "c", "d", "e"]

    func testClickSelectsOne() {
        var selection = ListSelection<String>()
        selection.click("b", in: rows)
        selection.click("d", in: rows)
        XCTAssertEqual(selection.selected, ["d"])
        XCTAssertEqual(selection.anchor, "d")
    }

    func testCommandClickTogglesAndShiftClickSelectsARun() {
        var selection = ListSelection<String>()
        selection.click("b", in: rows)
        selection.click("d", in: rows, command: true)
        XCTAssertEqual(selection.selected, ["b", "d"])
        selection.click("b", in: rows, command: true)
        XCTAssertEqual(selection.selected, ["d"])

        selection.click("b", in: rows)
        selection.click("e", in: rows, shift: true)
        XCTAssertEqual(selection.selected, ["b", "c", "d", "e"])
        // The anchor stays put, so a second Shift-click re-draws the run from it.
        selection.click("a", in: rows, shift: true)
        XCTAssertEqual(selection.selected, ["a", "b"])
    }

    func testArrowsMoveAndStopAtTheEnds() {
        var selection = ListSelection<String>()
        XCTAssertEqual(selection.move(.down, in: rows), "a")
        XCTAssertEqual(selection.move(.up, in: rows), "a")
        selection.move(.last, in: rows)
        XCTAssertEqual(selection.move(.down, in: rows), "e")
        XCTAssertEqual(selection.selected, ["e"])

        var fromNothing = ListSelection<String>()
        XCTAssertEqual(fromNothing.move(.up, in: rows), "e")
        XCTAssertNil(fromNothing.move(.down, in: []))
    }

    func testShiftArrowsGrowAndShrinkFromTheAnchor() {
        var selection = ListSelection<String>()
        selection.click("c", in: rows)
        selection.move(.down, in: rows, extend: true)
        selection.move(.down, in: rows, extend: true)
        XCTAssertEqual(selection.selected, ["c", "d", "e"])
        selection.move(.up, in: rows, extend: true)
        XCTAssertEqual(selection.selected, ["c", "d"])
        selection.move(.up, in: rows, extend: true)
        selection.move(.up, in: rows, extend: true)
        XCTAssertEqual(selection.selected, ["b", "c"])
        // A plain arrow collapses to one row again.
        selection.move(.down, in: rows)
        XCTAssertEqual(selection.selected, ["c"])
    }

    func testPagesClamp() {
        var selection = ListSelection<String>()
        XCTAssertEqual(selection.move(.pageDown(3), in: rows), "c")
        XCTAssertEqual(selection.move(.pageDown(3), in: rows), "e")
        XCTAssertEqual(selection.move(.pageUp(10), in: rows), "a")
    }

    func testSelectAll() {
        var selection = ListSelection<String>()
        selection.selectAll(rows)
        XCTAssertEqual(selection.selected, Set(rows))
        XCTAssertEqual(selection.anchor, "a")
    }

    func testSurvivorIsBelowTheSelectionThenAbove() {
        var selection = ListSelection<String>()
        selection.click("b", in: rows)
        selection.click("c", in: rows, shift: true)
        XCTAssertEqual(selection.survivor(in: rows), "d")
        selection.click("e", in: rows)
        XCTAssertEqual(selection.survivor(in: rows), "d")
        selection.selectAll(rows)
        XCTAssertNil(selection.survivor(in: rows))
        // Rows between selected ones don't count: the next one is below the last selected.
        selection.click("a", in: rows)
        selection.click("c", in: rows, command: true)
        XCTAssertEqual(selection.survivor(in: rows), "d")
    }

    func testKeepOnlyVisibleRows() {
        var selection = ListSelection<String>()
        selection.click("b", in: rows)
        selection.click("d", in: rows, command: true)
        XCTAssertFalse(selection.keep(only: rows))
        XCTAssertTrue(selection.keep(only: ["a", "b", "c"]))
        XCTAssertEqual(selection.selected, ["b"])
        XCTAssertNil(selection.cursor)
    }

    func testDayHeadingTakesAllOfADayThenLetsGo() {
        var selection = ListSelection<String>()
        selection.click("a", in: rows)
        selection.toggle(all: ["c", "d"])
        XCTAssertEqual(selection.selected, ["a", "c", "d"])
        selection.click("d", in: rows, command: true)
        selection.toggle(all: ["c", "d"])
        XCTAssertEqual(selection.selected, ["a", "c", "d"])
        selection.toggle(all: ["c", "d"])
        XCTAssertEqual(selection.selected, ["a"])
    }

    func testDraggingGrowsAndShrinksTheRun() {
        var selection = ListSelection<String>()
        selection.drag(from: "b", to: "d", in: rows)
        XCTAssertEqual(selection.selected, ["b", "c", "d"])
        selection.drag(from: "b", to: "a", in: rows)
        XCTAssertEqual(selection.selected, ["a", "b"])
        selection.drag(from: "b", to: "c", in: rows, keeping: ["e"])
        XCTAssertEqual(selection.selected, ["b", "c", "e"])
        // Shift-arrow carries on from where the drag ended.
        selection.move(.down, in: rows, extend: true)
        XCTAssertEqual(selection.selected, ["b", "c", "d"])
    }
}
