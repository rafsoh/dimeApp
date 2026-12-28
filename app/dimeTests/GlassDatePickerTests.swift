//
//  GlassDatePickerTests.swift
//  dimeTests
//

@testable import dime
import XCTest

final class GlassDatePickerTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private func contains(_ weeks: [Date], _ date: Date) -> Bool {
        weeks.contains { week in
            let end = calendar.date(byAdding: .day, value: 7, to: week)!
            return week <= date && date < end
        }
    }

    /// A reporter couldn't add an entry from August 2021 in late December 2026: the calendar stopped five years back.
    func testDefaultReachIncludesDatesMoreThanFiveYearsAgo() {
        let now = day(2026, 12, 27)
        let weeks = GlassDatePicker.weekStarts(selection: now, range: nil, calendar: calendar, now: now)

        XCTAssertTrue(contains(weeks, day(2021, 8, 15)))
        XCTAssertTrue(contains(weeks, day(2000, 1, 1)))
        XCTAssertTrue(contains(weeks, now))
        XCTAssertTrue(contains(weeks, day(2028, 12, 1)))
    }

    func testDefaultReachCountsBackFromAnOldChosenDay() {
        let now = day(2026, 12, 27)
        let chosen = day(1990, 6, 1)
        let weeks = GlassDatePicker.weekStarts(selection: chosen, range: nil, calendar: calendar, now: now)

        XCTAssertTrue(contains(weeks, chosen))
        XCTAssertTrue(contains(weeks, day(1961, 1, 1)))
        XCTAssertTrue(contains(weeks, now))
    }

    func testWeeksAreConsecutiveWeekStarts() {
        let now = day(2026, 12, 27)
        let weeks = GlassDatePicker.weekStarts(selection: now, range: nil, calendar: calendar, now: now)

        for (previous, next) in zip(weeks, weeks.dropFirst()) {
            XCTAssertEqual(calendar.dateComponents([.day], from: previous, to: next).day, 7)
        }
        XCTAssertTrue(weeks.allSatisfy { calendar.component(.weekday, from: $0) == 2 })
    }

    func testRangeStillBoundsTheWeeks() {
        let now = day(2026, 12, 27)
        let range = day(2026, 1, 1) ... day(2026, 12, 27)
        let weeks = GlassDatePicker.weekStarts(selection: now, range: range, calendar: calendar, now: now)

        XCTAssertFalse(contains(weeks, day(2025, 12, 1)))
        XCTAssertTrue(contains(weeks, day(2026, 1, 1)))
        XCTAssertTrue(contains(weeks, now))
        XCTAssertFalse(contains(weeks, day(2027, 1, 10)))
    }
}
