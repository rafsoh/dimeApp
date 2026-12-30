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

    private func forecast(spent: Double = 1_300, discretionary: Double = 300, count: Int = 5, scheduled: Double = 0, firstDay: Date? = nil, now: Date) -> Double? {
        SpendingForecast.amount(spent: spent, discretionary: discretionary, count: count, scheduled: scheduled,
                                from: date(6, 1), to: date(7, 1), firstDay: firstDay, now: now, calendar: calendar)
    }

    // Ten days in: 300 at 30 a day for the 20 left. The 1,000 of rent isn't spread, and 50 is still to be charged.
    func testRentIsntExtrapolatedAndScheduledChargesAreAdded() throws {
        XCTAssertEqual(try XCTUnwrap(forecast(scheduled: 50, now: date(6, 10, 15))), 1_300 + 600 + 50, accuracy: 0.001)
    }

    func testTheLastDayAddsNothing() throws {
        XCTAssertEqual(try XCTUnwrap(forecast(now: date(6, 30, 9))), 1_300, accuracy: 0.001)
    }

    func testDaysBeforeTheFirstEntryDontSlowThePace() throws {
        // Started on the 6th, so five days so far, not ten.
        XCTAssertEqual(try XCTUnwrap(forecast(firstDay: date(6, 6, 13), now: date(6, 10, 15))), 1_300 + 1_200, accuracy: 0.001)
    }

    func testTooLittleToGoBy() {
        XCTAssertNil(forecast(count: 2, now: date(6, 10)))
        XCTAssertNil(forecast(now: date(6, 2)))
        XCTAssertNotNil(forecast(now: date(6, 3)))
    }
}
