//
//  InsightsFiguresTests.swift
//  dimeTests
//
//  The Mac's Insights numbers: columns, comparisons with the same days before, and averages for new users.
//

import XCTest

final class InsightsFiguresTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
        return calendar
    }()

    private func date(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func entry(_ month: Int, _ day: Int, _ amount: Double, _ category: String = "food", income: Bool = false, hour: Int = 12) -> InsightsEntry {
        InsightsEntry(date: date(month, day, hour), amount: amount, isIncome: income, category: category, index: 0)
    }

    private func figures(_ entries: [InsightsEntry], last month: Int, count: Int = 7, now: Date) -> InsightsFigures {
        let periods = (0 ..< count).reversed().map { calendar.dateInterval(of: .month, for: date(month - $0, 1))! }
        return InsightsFigures(entries: entries, periods: periods, unit: .day, firstEntry: entries.map(\.date).min(), now: now, calendar: calendar)
    }

    // Months that start on their last day: a year's second column runs 31 Jan to 27 Feb, and nothing is lost or
    // counted twice.
    func testAYearsColumnsFollowTheStartOfMonth() {
        let year = calendar.dateInterval(of: .year, for: date(1, 1))!
        let days = [(1, 1), (1, 31), (2, 28), (3, 31), (4, 30), (5, 31), (6, 30), (7, 31), (8, 31), (9, 30), (10, 31), (11, 30)]
        let starts = days.map { calendar.startOfDay(for: date($0.0, $0.1)) }
        let entries = [entry(1, 30, 1), entry(1, 31, 2, hour: 0), entry(2, 27, 4), entry(2, 28, 8), entry(12, 31, 16)]
        let result = InsightsFigures(entries: entries, periods: [year], unit: .month, columnStarts: starts, firstEntry: date(1, 1),
                                     now: calendar.date(byAdding: .month, value: 1, to: year.end)!, calendar: calendar)
        XCTAssertEqual(result.columns.count, 12)
        XCTAssertEqual(result.columns.map(\.spent), [1, 6, 8, 0, 0, 0, 0, 0, 0, 0, 0, 16])
        XCTAssertEqual(result.spent, 31)
        XCTAssertEqual(result.columns.last?.interval.end, year.end)
    }

    func testAGroupAddsUpItsCategoriesAndTheTotalStays() throws {
        let entries = [entry(11, 2, 30, "coffee"), entry(12, 2, 40), entry(12, 3, 10, "coffee"), entry(12, 4, 45, "shopping"), entry(12, 5, 5, "")]
        let result = figures(entries, last: 12, now: date(12, 31))
        let rows = InsightsFigures.grouped(result.spending, by: [.init(id: "eating", categories: ["food", "coffee", "bakery"]), .init(id: "empty", categories: ["gym"])],
                                           averages: result.spendingAverages)

        XCTAssertEqual(rows.map(\.id), ["eating", "shopping", ""], "Largest first, and a group with nothing has no row")
        XCTAssertEqual(rows.reduce(0) { $0 + $1.total }, result.spent)
        XCTAssertEqual(rows.reduce(0) { $0 + $1.share }, 1, accuracy: 0.0001)
        let group = try XCTUnwrap(rows.first)
        XCTAssertEqual(group.members.map(\.id), ["food", "coffee"])
        XCTAssertEqual(group.total, 50)
        XCTAssertEqual(group.entries.map(\.amount), [40, 10])
        XCTAssertEqual(group.columns.reduce(0, +), 50)
        XCTAssertEqual(group.previous, result.spending.filter { ["food", "coffee"].contains($0.id) }.compactMap(\.previous).reduce(0, +))
        XCTAssertTrue(group.includes("coffee"))
        XCTAssertFalse(group.includes("shopping"))
        XCTAssertFalse(group.includes("eating"))
    }

    func testAGroupsAverageCountsCategoriesWithNoRowYet() throws {
        // Coffee was last bought later in November than today is in December, so it has no row.
        let result = figures([entry(10, 5, 60, "coffee"), entry(11, 20, 60, "coffee"), entry(12, 2, 40)], last: 12, count: 3, now: date(12, 3))
        XCTAssertNil(result.spending.first { $0.id == "coffee" })
        let rows = InsightsFigures.grouped(result.spending, by: [.init(id: "eating", categories: ["food", "coffee"])], averages: result.spendingAverages)
        XCTAssertEqual(try XCTUnwrap(rows.first?.average), 60, accuracy: 0.0001)
    }

    func testNoGroupsLeavesTheRowsAlone() {
        let result = figures([entry(12, 2, 40), entry(12, 3, 10, "coffee")], last: 12, now: date(12, 31))
        XCTAssertEqual(InsightsFigures.grouped(result.spending, by: [], averages: result.spendingAverages).map(\.id), result.spending.map(\.id))
    }

    func testColumnsAddUpToTheTotals() {
        let result = figures([entry(12, 1, 10), entry(12, 1, 5, hour: 0), entry(12, 29, 7), entry(12, 1, 100, "pay", income: true)],
                             last: 12, now: date(12, 29, 18))
        XCTAssertEqual(result.columns.count, 31)
        XCTAssertEqual(result.columns[0].spent, 15)
        XCTAssertEqual(result.columns[0].income, 100)
        XCTAssertEqual(result.columns.reduce(0) { $0 + $1.spent }, result.spent)
        XCTAssertEqual(result.net, 78)
        XCTAssertEqual(result.columns.filter(\.isFuture).count, 2)
        XCTAssertEqual(result.columns.first(where: \.isCurrent)?.id, 28)
    }

    func testAnUnfinishedMonthComparesWithTheSameDaysBefore() {
        let result = figures([entry(11, 5, 40), entry(11, 20, 60), entry(12, 5, 30)], last: 12, now: date(12, 10))
        XCTAssertEqual(result.previousSpent, 40)
        XCTAssertEqual(result.spending.first?.previous, 40)
        XCTAssertEqual(result.spending.first?.change, -10)
    }

    /// Rent paid in November and not yet in December explains why December is lower.
    func testACategoryOnlyInThePeriodBeforeStillHasARow() {
        let result = figures([entry(11, 1, 900, "rent"), entry(11, 5, 40), entry(12, 5, 30)], last: 12, now: date(12, 10))
        XCTAssertEqual(result.spending.map(\.total), [30, 0])
        XCTAssertEqual(result.spending.last?.change, -900)
        XCTAssertEqual(result.spending.compactMap(\.change).reduce(0, +), result.spent - (result.previousSpent ?? 0))
    }

    func testAFinishedMonthComparesWithAllOfTheOneBefore() {
        let result = figures([entry(10, 5, 40), entry(10, 31, 60), entry(11, 5, 30)], last: 11, now: date(12, 10))
        XCTAssertEqual(result.previousSpent, 100)
        XCTAssertFalse(result.isInProgress)
    }

    /// 31 March compares with all of February, not with 3 March.
    func testALongMonthNeverComparesPastTheEndOfAShortOne() {
        let result = figures([entry(2, 28, 40), entry(3, 1, 9), entry(3, 31, 1)], last: 3, count: 2, now: date(3, 31, 18))
        XCTAssertEqual(result.previousSpent, 40)
        XCTAssertEqual(result.comparison.end, calendar.dateInterval(of: .month, for: date(2, 1))!.end)
    }

    func testAveragesSkipMonthsBeforeTheFirstEntry() {
        let result = figures([entry(10, 5, 40), entry(11, 5, 60), entry(12, 5, 30)], last: 12, now: date(12, 10))
        XCTAssertEqual(result.spending.first?.average, 50)
        XCTAssertEqual(result.history.map(\.spent), [30, 60, 40])
    }

    func testAFirstMonthHasNothingToCompareWith() {
        let result = figures([entry(12, 5, 30)], last: 12, now: date(12, 10))
        XCTAssertNil(result.previousSpent)
        XCTAssertNil(result.spending.first?.average)
        XCTAssertEqual(result.history.count, 1)
        // From the 5th to the 10th, not from the 1st.
        XCTAssertEqual(result.average(.spent), 5)
    }

    func testAnEmptyPeriod() {
        let result = figures([], last: 12, now: date(12, 10))
        XCTAssertEqual(result.spent, 0)
        XCTAssertTrue(result.spending.isEmpty)
        XCTAssertEqual(result.columns.count, 31)
    }

    func testChartTicksAreRoundAndCoverTheLargestValue() {
        XCTAssertEqual(ChartScale.ticks(upTo: 268.4), [100, 200, 300])
        XCTAssertEqual(ChartScale.ticks(upTo: 300), [100, 200, 300])
        XCTAssertEqual(ChartScale.ticks(upTo: 0), [1])
        for value in [0.03, 7, 41, 999, 1_234_567] {
            let ticks = ChartScale.ticks(upTo: value)
            XCTAssertLessThanOrEqual(ticks.count, 3)
            XCTAssertGreaterThanOrEqual(ticks.last!, value * 0.999)
        }
    }
}
