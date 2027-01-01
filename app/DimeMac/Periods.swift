//
//  Periods.swift
//  DimeMac
//
//  The kinds of period the Log and Insights can show, the dates each covers, and the columns Insights' chart splits it
//  into. The rules are the iPhone's: quarters are calendar quarters, and dates picked on the calendar step back and
//  forward by their own length. Worked out from plain dates, so they can be tested without a store.
//

import Foundation

enum Span: Int, CaseIterable, Hashable {
    case day, week, month, quarter, year, custom

    /// What a period is counted in: a quarter is three of its months. Dates picked on the calendar go by days.
    var component: Calendar.Component {
        switch self {
        case .day, .custom: return .day
        case .week: return .weekOfYear
        case .month, .quarter: return .month
        case .year: return .year
        }
    }

    var title: String {
        switch self {
        case .day: return Self.capitalised(String(localized: "day"))
        case .week: return String(localized: "Week")
        case .month: return String(localized: "Month")
        case .quarter: return Self.capitalised(String(localized: "quarter"))
        case .year: return String(localized: "Year")
        case .custom: return String(localized: "Custom")
        }
    }

    private static func capitalised(_ text: String) -> String { text.prefix(1).uppercased(with: .current) + text.dropFirst() }
}

/// The first and last days picked on the calendar.
struct DayRange: Hashable {
    let first: Date
    let last: Date

    /// Either day can come first.
    init(_ one: Date, _ other: Date, calendar: Calendar) {
        let days = [calendar.startOfDay(for: one), calendar.startOfDay(for: other)].sorted()
        first = days[0]
        last = days[1]
    }

    /// The last two weeks up to today, until dates are picked, as on the iPhone.
    static func initial(now: Date = .now, calendar: Calendar) -> DayRange {
        DayRange(calendar.date(byAdding: .day, value: -13, to: now) ?? now, now, calendar: calendar)
    }

    func length(_ calendar: Calendar) -> Int {
        // To the nearest day: where clocks skip midnight, a day starts at 1 am and the next is 23 hours on.
        Int((last.timeIntervalSince(first) / 86_400).rounded()) + 1
    }

    /// From the start of the first day to the end of the last, moved by `offset` times its own length.
    func interval(offset: Int = 0, calendar: Calendar) -> DateInterval {
        let days = length(calendar)
        let start = calendar.startOfDay(days * offset, after: first)
        return DateInterval(start: start, end: max(start, calendar.startOfDay(days, after: start)))
    }
}

enum Quarter {
    /// The calendar quarter `offset` from the one `date` is in, whatever day months start on.
    static func interval(containing date: Date, offset: Int = 0, calendar: Calendar) -> DateInterval {
        let parts = calendar.dateComponents([.era, .year, .month], from: date)
        let first = DateComponents(era: parts.era, year: parts.year, month: ((parts.month ?? 1) - 1) / 3 * 3 + 1, day: 1)
        let current = calendar.date(from: first) ?? date
        let start = calendar.date(byAdding: .month, value: offset * 3, to: current) ?? current
        return DateInterval(start: start, end: calendar.date(byAdding: .month, value: 3, to: start) ?? start)
    }
}

/// What one column of Insights' chart covers.
enum ColumnUnit: Hashable {
    case hour, day, week, month, year

    var component: Calendar.Component {
        switch self {
        case .hour: return .hour
        case .day: return .day
        case .week: return .weekOfYear
        case .month: return .month
        case .year: return .year
        }
    }

    /// Picked dates have a column a day up to a month, a column a week up to 26 weeks, a column a month up to two
    /// years, and a column a year past that. A quarter has a column a week.
    static func of(_ span: Span, _ interval: DateInterval, calendar: Calendar) -> ColumnUnit {
        switch span {
        case .day: return .hour
        case .week, .month: return .day
        case .quarter: return .week
        case .year: return .month
        case .custom:
            let days = calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 1
            if days <= 31 { return .day }
            if days <= 26 * 7 { return .week }
            return starts(.month, in: interval, calendar: calendar).count <= 24 ? .month : .year
        }
    }

    /// Where each column starts. Weeks count from the period's first day, and three days or fewer left at the end join
    /// the week before. Months and years start on their own first day, after what's left of the first one.
    static func starts(_ unit: ColumnUnit, in interval: DateInterval, calendar: Calendar) -> [Date] {
        var starts: [Date] = []
        var date = interval.start
        while date < interval.end {
            starts.append(date)
            let next: Date?
            switch unit {
            case .month, .year: next = calendar.dateInterval(of: unit.component, for: date)?.end
            case .hour: next = calendar.date(byAdding: .hour, value: 1, to: date)
            case .day: next = calendar.startOfDay(1, after: date)
            case .week: next = calendar.startOfDay(7, after: date)
            }
            guard let next, next > date else { break }
            date = next
        }
        if unit == .week, starts.count > 1, let last = starts.last,
           (calendar.dateComponents([.day], from: last, to: interval.end).day ?? 7) <= 3 {
            starts.removeLast()
        }
        return starts
    }
}

extension Calendar {
    /// The start of the day `days` after `date`'s. Adding days to one that began at 1 am, where clocks skip midnight,
    /// would leave every later day an hour late.
    func startOfDay(_ days: Int, after date: Date) -> Date {
        startOfDay(for: self.date(byAdding: .day, value: days, to: date) ?? date)
    }
}
