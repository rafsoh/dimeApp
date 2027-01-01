//
//  PeriodsTests.swift
//  dimeTests
//
//  The Mac's quarters and picked dates, and the chart columns they're split into.
//

import XCTest

final class PeriodsTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        // Has daylight saving, so a day isn't always 24 hours.
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    func testPickedDaysAreWholeAndCanBePickedInEitherOrder() {
        let range = DayRange(day(2026, 12, 17, hour: 9), day(2026, 12, 3, hour: 22), calendar: calendar)
        XCTAssertEqual(range, DayRange(day(2026, 12, 3), day(2026, 12, 17), calendar: calendar))
        XCTAssertEqual(range.length(calendar), 15)
        XCTAssertEqual(range.interval(calendar: calendar), DateInterval(start: day(2026, 12, 3), end: day(2026, 12, 18)))
    }

    func testOneDayCanBePicked() {
        let range = DayRange(day(2026, 12, 3), day(2026, 12, 3), calendar: calendar)
        XCTAssertEqual(range.interval(calendar: calendar), DateInterval(start: day(2026, 12, 3), end: day(2026, 12, 4)))
    }

    // Each one before ends where the next starts, so nothing is counted twice or missed, across the clocks changing.
    func testPickedDaysStepByTheirOwnLength() {
        let range = DayRange(day(2026, 11, 5), day(2026, 11, 14), calendar: calendar)
        XCTAssertEqual(range.interval(offset: -1, calendar: calendar), DateInterval(start: day(2026, 10, 26), end: day(2026, 11, 5)))
        XCTAssertEqual(range.interval(offset: 1, calendar: calendar), DateInterval(start: day(2026, 11, 15), end: day(2026, 11, 25)))
        for offset in -40 ..< 5 {
            XCTAssertEqual(range.interval(offset: offset, calendar: calendar).end, range.interval(offset: offset + 1, calendar: calendar).start)
        }
    }

    func testQuarters() {
        let last = Quarter.interval(containing: day(2026, 12, 30, hour: 8), calendar: calendar)
        XCTAssertEqual(last, DateInterval(start: day(2026, 10, 1), end: day(2027, 1, 1)))
        XCTAssertEqual(Quarter.interval(containing: day(2026, 1, 1), offset: -1, calendar: calendar), DateInterval(start: day(2025, 10, 1), end: day(2026, 1, 1)))
        XCTAssertEqual(Quarter.interval(containing: day(2026, 6, 30), calendar: calendar).start, day(2026, 4, 1))
    }

    func testAQuarterAlwaysHasThirteenWeeks() {
        for offset in -8 ... 0 {
            let quarter = Quarter.interval(containing: day(2026, 12, 30), offset: offset, calendar: calendar)
            XCTAssertEqual(ColumnUnit.of(.quarter, quarter, calendar: calendar), .week)
            XCTAssertEqual(ColumnUnit.starts(.week, in: quarter, calendar: calendar).count, 13)
        }
    }

    func testPickedDatesGetWiderColumnsAsTheyGetLonger() {
        func unit(_ first: Date, _ last: Date) -> ColumnUnit {
            ColumnUnit.of(.custom, DayRange(first, last, calendar: calendar).interval(calendar: calendar), calendar: calendar)
        }
        XCTAssertEqual(unit(day(2026, 12, 1), day(2026, 12, 31)), .day)
        XCTAssertEqual(unit(day(2026, 12, 1), day(2027, 1, 1)), .week)
        XCTAssertEqual(unit(day(2026, 1, 1), day(2026, 7, 1)), .week)
        XCTAssertEqual(unit(day(2026, 1, 1), day(2026, 7, 2)), .month)
        XCTAssertEqual(unit(day(2025, 1, 15), day(2026, 12, 30)), .month)
        XCTAssertEqual(unit(day(2024, 12, 31), day(2026, 12, 30)), .year)
    }

    func testMonthColumnsStartPartWayThroughTheFirst() {
        let interval = DayRange(day(2026, 1, 15), day(2026, 8, 3), calendar: calendar).interval(calendar: calendar)
        XCTAssertEqual(ColumnUnit.starts(.month, in: interval, calendar: calendar),
                       [day(2026, 1, 15)] + (2 ... 8).map { day(2026, $0, 1) })
    }

    // Every entry lands in one column, and the columns add up to the total.
    func testColumnsKeepEveryEntry() {
        let interval = DayRange(day(2026, 9, 10), day(2026, 11, 30), calendar: calendar).interval(calendar: calendar)
        let dates = (0 ..< 82).map { calendar.date(byAdding: .day, value: $0, to: day(2026, 9, 10, hour: 23))! }
        let entries = dates.map { InsightsEntry(date: $0, amount: 1, isIncome: false, category: "food", index: 0) }
        let figures = InsightsFigures(entries: entries, periods: [interval], unit: .weekOfYear,
                                      columnStarts: ColumnUnit.starts(.week, in: interval, calendar: calendar),
                                      firstEntry: dates.first, now: day(2026, 12, 30), calendar: calendar)
        XCTAssertEqual(figures.spent, 82)
        XCTAssertEqual(figures.columns.map(\.spent).reduce(0, +), 82)
        XCTAssertEqual(figures.columns.last?.interval.end, interval.end)
        XCTAssertFalse(figures.isInProgress)
    }

    /// In Chile clocks went from midnight to 1 am on 6 September 2026.
    func testDaysStayWholeAfterASkippedMidnight() throws {
        var santiago = Calendar(identifier: .gregorian)
        santiago.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Santiago"))
        func start(_ day: Int) throws -> Date {
            santiago.startOfDay(for: try XCTUnwrap(santiago.date(from: DateComponents(year: 2026, month: 9, day: day, hour: 12))))
        }
        let range = DayRange(try start(6), try start(12), calendar: santiago)
        XCTAssertEqual(range.length(santiago), 7)
        let interval = range.interval(calendar: santiago)
        XCTAssertEqual(interval.end, try start(13))
        XCTAssertEqual(range.interval(offset: 1, calendar: santiago).start, try start(13))

        let days = try (6 ... 12).map(start)
        XCTAssertEqual(ColumnUnit.starts(.day, in: interval, calendar: santiago), days)
        let figures = InsightsFigures(entries: [], periods: [interval], unit: .day, firstEntry: nil, now: try start(20), calendar: santiago)
        XCTAssertEqual(figures.columns.map(\.interval.start), days)
    }
}
