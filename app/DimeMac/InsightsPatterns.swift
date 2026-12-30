//
//  InsightsPatterns.swift
//  DimeMac
//
//  What spending looks like beyond its totals: how it builds up against the period before, which days of the week cost
//  the most, what a usual expense is, and where the money goes by name. Worked out from plain values, like
//  InsightsFigures, so it can be tested without a store.
//

import Foundation

struct InsightsPatterns {
    struct Day: Equatable {
        let date: Date
        let total: Double
        let isFuture: Bool
    }

    struct Weekday: Equatable {
        /// As Calendar numbers them: 1 is Sunday.
        let number: Int
        /// Over every one of them in the period so far, with spending or not.
        let average: Double
    }

    struct Place: Equatable {
        let name: String
        let total: Double
        let count: Int
        /// The category of its largest expense, for its picture.
        let category: String
    }

    /// Every day of the period.
    let days: [Day]
    /// Days that have begun, since the first entry ever.
    let elapsedDays: Int
    /// Spent by the end of each day so far.
    let pace: [Double]
    /// The same for all of the period before. Empty when nothing was logged by then.
    let previousPace: [Double]
    /// In the calendar's order. Empty for less than two weeks, which has too few of each to compare.
    let weekdays: [Weekday]
    /// The middle expense: half cost more, half less.
    let typical: Double?
    let biggest: Day?
    /// Days so far with nothing spent.
    let quietDays: Int
    /// Largest first.
    let places: [Place]

    var averageDay: Double { (pace.last ?? 0) / Double(max(elapsedDays, 1)) }

    /// - Parameters:
    ///   - entries: at least everything in both periods, up to now.
    ///   - name: what an entry is called; those called the same are added up.
    init(entries: [InsightsEntry], period: DateInterval, previous: DateInterval?, firstEntry: Date?, now: Date, calendar: Calendar, name: (InsightsEntry) -> String) {
        let spending = entries.filter { !$0.isIncome }
        func within(_ interval: DateInterval) -> [InsightsEntry] {
            spending.filter { $0.date >= interval.start && $0.date < interval.end }
        }
        func days(of interval: DateInterval) -> [Day] {
            let totals: [Date: Double] = within(interval).reduce(into: [:]) { $0[calendar.startOfDay(for: $1.date), default: 0] += $1.amount }
            var result: [Day] = []
            var date = calendar.startOfDay(for: interval.start)
            while date < interval.end {
                result.append(Day(date: date, total: totals[date] ?? 0, isFuture: date > now))
                guard let next = calendar.date(byAdding: .day, value: 1, to: date), next > date else { break }
                // Midnight can be skipped where clocks change, so it's asked for again.
                date = calendar.startOfDay(for: next)
            }
            return result
        }
        func running(_ days: [Day]) -> [Double] {
            var sum = 0.0
            return days.map { day in
                sum += day.total
                return sum
            }
        }

        let shown = within(period)
        let all = days(of: period)
        let begun = all.filter { !$0.isFuture }
        self.days = all
        pace = running(begun)
        if let previous, previous.duration > 0, let firstEntry, firstEntry < previous.end {
            previousPace = running(days(of: previous))
        } else {
            previousPace = []
        }

        let counted = begun.filter { day in firstEntry.map { day.date >= calendar.startOfDay(for: $0) } ?? false }
        elapsedDays = counted.count
        quietDays = counted.filter { $0.total == 0 }.count
        let most = begun.max { $0.total < $1.total }
        biggest = most.flatMap { $0.total > 0 ? $0 : nil }

        if counted.count >= 14 {
            let byDay = Dictionary(grouping: counted) { calendar.component(.weekday, from: $0.date) }
            weekdays = (0 ..< 7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }.map { number in
                let same = byDay[number] ?? []
                return Weekday(number: number, average: same.reduce(0) { $0 + $1.total } / Double(max(same.count, 1)))
            }
        } else {
            weekdays = []
        }

        let amounts = shown.map(\.amount).sorted()
        if amounts.isEmpty {
            typical = nil
        } else {
            let middle = amounts.count / 2
            typical = amounts.count % 2 == 1 ? amounts[middle] : (amounts[middle - 1] + amounts[middle]) / 2
        }

        var named: [String: (name: String, entries: [InsightsEntry])] = [:]
        for entry in shown {
            let title = name(entry)
            named[title.lowercased(), default: (title, [])].entries.append(entry)
        }
        places = named.values.map { place in
            Place(name: place.name, total: place.entries.reduce(0) { $0 + $1.amount }, count: place.entries.count,
                  category: place.entries.max { $0.amount < $1.amount }?.category ?? "")
        }
        .sorted { $0.total == $1.total ? $0.name < $1.name : $0.total > $1.total }
    }

    /// Four shades, each for a quarter of the days with spending: the amounts the second, third and fourth start at.
    var shades: [Double] {
        let amounts = days.map(\.total).filter { $0 > 0 }.sorted()
        guard !amounts.isEmpty else { return [] }
        return [1, 2, 3].map { amounts[min(amounts.count * $0 / 4, amounts.count - 1)] }
    }

    /// 0 for nothing spent, then 1 to 4.
    static func shade(_ total: Double, _ shades: [Double]) -> Int {
        total > 0 ? 1 + shades.filter { total >= $0 }.count : 0
    }

    /// What one side of each category came to in each period, oldest first.
    static func trends(_ entries: [InsightsEntry], income: Bool, periods: [DateInterval]) -> [String: [Double]] {
        var result: [String: [Double]] = [:]
        for entry in entries where entry.isIncome == income {
            guard let index = periods.lastIndex(where: { entry.date >= $0.start && entry.date < $0.end }) else { continue }
            result[entry.category, default: Array(repeating: 0, count: periods.count)][index] += entry.amount
        }
        return result
    }
}
