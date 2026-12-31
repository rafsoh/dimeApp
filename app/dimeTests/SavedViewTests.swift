//
//  SavedViewTests.swift
//  dimeTests
//
//  The Mac's saved views: how they're stored, what happens when two Macs change them, and their order.
//

import XCTest

final class SavedViewTests: XCTestCase {
    private func view(_ name: String, id: UUID = UUID(), position: Double = 0, changedAt: Double = 0, isDeleted: Bool = false) -> SavedView {
        SavedView(id: id, name: name, emoji: "🍜", page: .log, span: 2, position: position, changedAt: changedAt, isDeleted: isDeleted)
    }

    func testKeepsEverythingWhenStored() throws {
        var saved = view("Eating Out")
        saved.page = .insights
        saved.accounts = ["main"]
        saved.categories = [.category(UUID()), .group(UUID()), .uncategorised, .uncategorisedExpenses, .uncategorisedIncome]
        saved.tags = ["japan2027"]
        (saved.minimum, saved.maximum, saved.weekdays) = (5, 20.5, [1, 7])
        (saved.firstDay, saved.lastDay) = ("2026-12-10", "2026-12-24")
        XCTAssertEqual(try JSONDecoder().decode(SavedView.self, from: JSONEncoder().encode(saved)), saved)
    }

    func testReadsAViewSavedBeforeThereWereTags() throws {
        let saved = view("Eating Out")
        let stored = try JSONEncoder().encode(saved)
        XCTAssertFalse(String(decoding: stored, as: UTF8.self).contains("tags"))
        XCTAssertNil(try JSONDecoder().decode(SavedView.self, from: stored).tags)
    }

    func testKeepsAKindOfCategoryItDoesNotKnow() {
        XCTAssertEqual(SavedView.CategoryReference(text: "tag:7"), .unknown("tag:7"))
        XCTAssertEqual(SavedView.CategoryReference(text: "tag:7").text, "tag:7")
        XCTAssertEqual(SavedView.CategoryReference(text: "category:nonsense"), .unknown("category:nonsense"))
    }

    func testADayIsTheSameInEveryTimeZoneAndCalendar() throws {
        for (identifier, zone) in [(Calendar.Identifier.gregorian, "Asia/Singapore"), (.buddhist, "America/Los_Angeles"), (.gregorian, "Europe/London")] {
            var calendar = Calendar(identifier: identifier)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let day = try XCTUnwrap(SavedView.day(from: "2026-12-30", calendar: calendar))
            XCTAssertEqual(calendar.startOfDay(for: day), day)
            XCTAssertEqual(SavedView.text(for: day, calendar: calendar), "2026-12-30")
        }
        XCTAssertNil(SavedView.day(from: nil, calendar: .current))
        XCTAssertNil(SavedView.day(from: "December", calendar: .current))
    }

    func testTheLatestVersionOfEachWins() {
        let (a, b) = (UUID(), UUID())
        let merged = SavedView.merged(here: [view("New", id: a, changedAt: 5), view("Old", id: b, changedAt: 1)],
                                      iCloud: [view("Old", id: a, changedAt: 2), view("New", id: b, changedAt: 3)])
        XCTAssertEqual(merged.all.map(\.name), ["New", "New"])
        XCTAssertEqual(merged.toSend.map(\.id), [a])
    }

    func testViewsOnlyOneSideHasAreKept() {
        let (here, there) = (view("Here", changedAt: 1), view("There", changedAt: 1))
        let merged = SavedView.merged(here: [here], iCloud: [there])
        XCTAssertEqual(Set(merged.all.map(\.name)), ["Here", "There"])
        XCTAssertEqual(merged.toSend, [here])
    }

    func testICloudStaysWhenBothHaveTheSameDate() {
        let id = UUID()
        let merged = SavedView.merged(here: [view("Here", id: id, changedAt: 4)], iCloud: [view("There", id: id, changedAt: 4)])
        XCTAssertEqual(merged.all.map(\.name), ["There"])
        XCTAssertTrue(merged.toSend.isEmpty)
    }

    func testDeletingReachesTheOtherMac() {
        let id = UUID()
        let merged = SavedView.merged(here: [view("Trip", id: id, changedAt: 1)], iCloud: [view("Trip", id: id, changedAt: 2, isDeleted: true)])
        XCTAssertTrue(SavedView.shown(merged.all).isEmpty)
        XCTAssertTrue(merged.toSend.isEmpty)
    }

    func testMovingChangesOnlyTheViewMoved() {
        let others = [view("A", position: 0), view("B", position: 1), view("C", position: 2)]
        XCTAssertEqual(SavedView.position(at: 0, in: others), -1)
        XCTAssertEqual(SavedView.position(at: 1, in: others), 0.5)
        XCTAssertEqual(SavedView.position(at: 3, in: others), 3)
        XCTAssertEqual(SavedView.position(at: 0, in: []), 0)
        XCTAssertEqual(SavedView.shown([others[2], others[0], others[1]]).map(\.name), ["A", "B", "C"])
    }

    func testAChangeIsDatedAfterTheLastOneWhateverTheClockSays() {
        XCTAssertEqual(view("A", changedAt: 100).changed(now: Date(timeIntervalSince1970: 50)).changedAt, 101)
        XCTAssertEqual(view("A", changedAt: 100).changed(now: Date(timeIntervalSince1970: 500)).changedAt, 500)
    }
}
