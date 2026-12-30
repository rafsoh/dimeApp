//
//  SpendingForecastTests.swift
//  dimeTests
//
//  What a period in progress is heading for, as Insights says on the iPhone and the Mac.
//

import XCTest
@testable import dime

final class SpendingForecastTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
        return calendar
    }()

    private func date(_ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func expenses(_ amounts: [Double]) -> [SpendingForecast.Expense] {
        amounts.map { SpendingForecast.Expense(date: date(6, 1), amount: $0, name: "Food") }
    }

    /// 10 a day for the 180 days before June.
    private var everyday: [SpendingForecast.Expense] {
        (1 ... 180).map { SpendingForecast.Expense(date: calendar.date(byAdding: .day, value: -$0, to: date(6, 1, 12))!, amount: 10, name: "Food") }
    }

    private func rent(_ month: Int, _ day: Int) -> SpendingForecast.Expense {
        SpendingForecast.Expense(date: date(month, day), amount: 1_500, name: "Rent")
    }

    private func forecast(spent: Double = 1_300, _ expenses: [SpendingForecast.Expense]? = nil, history: [SpendingForecast.Expense] = [],
                          scheduled: Double = 0, firstDay: Date? = nil, now: Date) -> Double? {
        SpendingForecast.amount(spent: spent, expenses: expenses ?? self.expenses([60, 60, 60, 60, 60]), history: history, scheduled: scheduled,
                                from: date(6, 1), to: date(7, 1), firstDay: firstDay, now: now, calendar: calendar)
    }

    // Nine days and half of the tenth in, with half of it and 20 more left. The 1,000 of rent a recurring charge logged
    // isn't spread, and 50 is still to be charged.
    func testRentIsntExtrapolatedAndScheduledChargesAreAdded() throws {
        XCTAssertEqual(try XCTUnwrap(forecast(scheduled: 50, now: date(6, 10, 15))), 1_300 + 300 / 9.5 * 20.5 + 50, accuracy: 0.001)
    }

    func testTheLastEveningAddsNothing() throws {
        XCTAssertEqual(try XCTUnwrap(forecast(now: date(6, 30, 23))), 1_300, accuracy: 0.001)
    }

    func testDaysBeforeTheFirstEntryDontSlowThePace() throws {
        // Started on the 6th, so four and a half days so far.
        XCTAssertEqual(try XCTUnwrap(forecast(firstDay: date(6, 6, 13), now: date(6, 10, 15))), 1_300 + 300 / 4.5 * 20.5, accuracy: 0.001)
    }

    func testTooLittleToGoBy() {
        XCTAssertNil(forecast(expenses([60, 60]), now: date(6, 10)))
        XCTAssertNil(forecast(now: date(6, 2)))
        XCTAssertNotNil(forecast(now: date(6, 3)))
    }

    func testAOneOffIsntRepeated() throws {
        let result = try XCTUnwrap(forecast(spent: 1_100, expenses([20, 20, 20, 20, 20, 1_000]), now: date(6, 10, 15)))
        XCTAssertEqual(result, 1_100 + 120 / 9.5 * 20.5, accuracy: 0.001)
    }

    func testTheMonthsBeforeDecideTheFirstDay() throws {
        // 50 on the 1st is more than three times what's usual, so it counts as 30 for the days left.
        let result = try XCTUnwrap(forecast(spent: 50, expenses([50]), history: everyday, firstDay: date(1, 1), now: date(6, 1, 15)))
        // Tracked since 1 January: 151 days, all with 10 but the ones before it.
        let before = 1_800.0 / 151
        XCTAssertEqual(result, 50 + (before * 14 + 30) / 14.5 * 29.5, accuracy: 0.001)
    }

    func testRentTypedInEveryMonthIsExpectedAgain() throws {
        let start = calendar.date(byAdding: .year, value: -1, to: date(6, 1))
        let now = date(6, 10, 15)
        let paid = everyday + [rent(3, 26), rent(4, 26), rent(5, 26)]
        // In the rate each counts as 30, which is the most any does.
        let rate = ((1_800.0 + 90) / 180 * 14 + 100) / 23.5
        let soFar = expenses(Array(repeating: 10, count: 10))
        XCTAssertEqual(try XCTUnwrap(forecast(spent: 100, soFar, history: paid, firstDay: start, now: now)), 100 + rate * 20.5 + 1_500, accuracy: 0.001)

        // Paid early this month: the next is in July.
        let early = try XCTUnwrap(forecast(spent: 1_600, soFar + [rent(6, 8)], history: everyday + [rent(4, 8), rent(5, 8)], firstDay: start, now: now))
        XCTAssertEqual(early, 1_600 + ((1_800.0 + 60) / 180 * 14 + 130) / 23.5 * 20.5, accuracy: 0.001)

        // Last paid in April, so it has stopped.
        let stopped = try XCTUnwrap(forecast(spent: 100, soFar, history: everyday + [rent(3, 26), rent(4, 26)], firstDay: start, now: now))
        XCTAssertLessThan(stopped, 500)
    }
}
