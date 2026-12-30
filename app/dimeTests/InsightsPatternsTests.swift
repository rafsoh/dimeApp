//
//  InsightsPatternsTests.swift
//  dimeTests
//
//  The Mac's Insights beyond totals: pace, days of the week, the usual expense, names, and a year's shades.
//

import XCTest

final class InsightsPatternsTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
        calendar.firstWeekday = 2
        return calendar
    }()

    private func date(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func entry(_ month: Int, _ day: Int, _ amount: Double, _ category: String = "food", income: Bool = false) -> InsightsEntry {
        InsightsEntry(date: date(month, day), amount: amount, isIncome: income, category: category, index: 0)
    }

    private func patterns(_ entries: [InsightsEntry], now: Date, first: Date? = nil) -> InsightsPatterns {
        InsightsPatterns(entries: entries, period: calendar.dateInterval(of: .month, for: date(12, 1))!, previous: calendar.dateInterval(of: .month, for: date(11, 1)),
                         firstEntry: first ?? entries.map(\.date).min(), now: now, calendar: calendar) { $0.category }
    }

    func testPaceRunsToTodayAgainstAllOfThePeriodBefore() {
        let result = patterns([entry(11, 1, 10), entry(11, 30, 5), entry(12, 1, 3), entry(12, 3, 4), entry(12, 2, 100, income: true)], now: date(12, 4))
        XCTAssertEqual(result.pace, [3, 3, 7, 7])
        XCTAssertEqual(result.previousPace.count, 30)
        XCTAssertEqual(result.previousPace.last, 15)
        XCTAssertEqual(result.days.count, 31)
        XCTAssertEqual(result.quietDays, 2)
        XCTAssertEqual(result.averageDay, 7.0 / 4)
        XCTAssertEqual(result.biggest?.total, 4)
    }

    func testNothingBeforeTheFirstEntryCounts() {
        let result = patterns([entry(12, 10, 6)], now: date(12, 12))
        XCTAssertTrue(result.previousPace.isEmpty)
        XCTAssertEqual(result.elapsedDays, 3)
        XCTAssertEqual(result.averageDay, 2)
        XCTAssertTrue(result.weekdays.isEmpty)
    }

    func testDaysOfTheWeekAverageOverEveryOneOfThem() {
        // Tuesdays in December 2026: 1, 8, 15, 22, 29.
        let result = patterns([entry(12, 1, 10), entry(12, 15, 10)], now: date(12, 28))
        XCTAssertEqual(result.weekdays.map(\.number), [2, 3, 4, 5, 6, 7, 1])
        XCTAssertEqual(result.weekdays[1].average, 5)
        XCTAssertEqual(result.weekdays[0].average, 0)
    }

    func testTypicalIsTheMiddle() {
        XCTAssertEqual(patterns([entry(12, 1, 1), entry(12, 1, 3), entry(12, 1, 500)], now: date(12, 2)).typical, 3)
        XCTAssertEqual(patterns([entry(12, 1, 1), entry(12, 1, 3)], now: date(12, 2)).typical, 2)
        XCTAssertNil(patterns([entry(12, 1, 1, income: true)], now: date(12, 2)).typical)
    }

    func testNamesAddUpWhateverTheirCase() {
        let result = patterns([entry(12, 1, 5, "Cafe"), entry(12, 2, 6, "cafe"), entry(12, 2, 9, "Shop")], now: date(12, 3))
        XCTAssertEqual(result.places.map(\.total), [11, 9])
        XCTAssertEqual(result.places.map(\.count), [2, 1])
    }

    func testShadesSplitTheDaysInFour() {
        let result = patterns((1 ... 8).map { entry(12, $0, Double($0)) }, now: date(12, 20))
        XCTAssertEqual(result.shades, [3, 5, 7])
        XCTAssertEqual([0, 1, 3, 6, 8].map { InsightsPatterns.shade($0, result.shades) }, [0, 1, 2, 3, 4])
    }

    func testTrendsKeepSidesApart() {
        let periods = [11, 12].map { calendar.dateInterval(of: .month, for: date($0, 1))! }
        let entries = [entry(11, 5, 2), entry(12, 5, 3), entry(12, 6, 4), entry(12, 7, 50, income: true), entry(10, 1, 9)]
        XCTAssertEqual(InsightsPatterns.trends(entries, income: false, periods: periods), ["food": [2, 7]])
        XCTAssertEqual(InsightsPatterns.trends(entries, income: true, periods: periods), ["food": [0, 50]])
    }
}
