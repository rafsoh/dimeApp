//
//  CalendarInputTests.swift
//  dimeTests
//

@testable import dime
import XCTest

final class CalendarInputTests: XCTestCase {
    private let us = Locale(identifier: "en_US")

    private func time(_ text: String, _ locale: Locale? = nil) -> String? {
        TimeInput.parse(text, locale: locale ?? us).map { String(format: "%02d:%02d", $0.hour, $0.minute) }
    }

    func testReadsTimesAsTyped() {
        for (typed, expected) in ["1:31 PM": "13:31", "1.31pm": "13:31", "13:31": "13:31", "0930": "09:30", "930": "09:30", "9": "09:00",
                                  "9p": "21:00", "12 am": "00:00", "12 PM": "12:00", "1:31 p.m.": "13:31", "00:05": "00:05"] {
            XCTAssertEqual(time(typed), expected, typed)
        }
        for typed in ["", "abc", "25:00", "13:75", "13 PM", "1:2:3", "12345", "9:", "9:5", "-9"] {
            XCTAssertNil(time(typed), typed)
        }
    }

    func testReadsWhatEveryRegionShows() throws {
        let calendar = Calendar(identifier: .gregorian)
        for identifier in ["en_US", "en_GB", "de_DE", "fr_FR", "ja_JP", "ko_KR", "es_MX", "ar_EG", "hi_IN"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: identifier)
            formatter.calendar = calendar
            formatter.dateStyle = .none
            formatter.timeStyle = .short
            for (hour, minute) in [(0, 5), (9, 30), (12, 0), (21, 45)] {
                let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: hour, minute: minute)))
                let shown = formatter.string(from: date)
                XCTAssertEqual(time(shown, formatter.locale), String(format: "%02d:%02d", hour, minute), "\(identifier) \(shown)")
            }
        }
    }

    func testMonthStartsOnAnyWeekday() throws {
        var calendar = Calendar(identifier: .gregorian)
        let december = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 29)))
        for weekday in 1 ... 7 {
            calendar.firstWeekday = weekday
            let days = MonthGrid.days(covering: december, calendar: calendar)
            XCTAssertEqual(days.count, 42)
            XCTAssertEqual(calendar.component(.weekday, from: days[0]), weekday)
            XCTAssertEqual(Set(days).count, 42)
            XCTAssertEqual(days.filter { calendar.isDate($0, equalTo: december, toGranularity: .month) }.count, 31)
            XCTAssertLessThanOrEqual(days[0], try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1))))
        }
    }

    func testPickingADayKeepsTheTime() throws {
        let calendar = Calendar(identifier: .gregorian)
        let time = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 13, minute: 31)))
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 17)))
        XCTAssertEqual(MonthGrid.date(on: day, at: time, calendar: calendar),
                       calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 13, minute: 31)))
    }
}
