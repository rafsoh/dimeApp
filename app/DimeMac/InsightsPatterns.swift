//
//  InsightsPatterns.swift
//  DimeMac
//
//  What spending looks like beyond its totals: how it builds up against the period before, which days of the week cost
//  the most, what a usual expense is, and where the money goes by name. Worked out from plain values, like
//  InsightsFigures, so it can be tested without a store. The iPhone's Insights uses it too.
//

import Foundation

/// One expense or income, in the main currency. Transfers and balance corrections are left out before this.
struct InsightsEntry {
    let date: Date
    let amount: Double
    let isIncome: Bool
    let category: String
    /// Where the transaction is in the list it came from.
    let index: Int
}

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
    /// The usual period's: the middle of the ones before, day by day, so one odd month doesn't set the bar. Empty with
    /// fewer than three whole ones to go by.
    let usualPace: [Double]
    /// What the usual period had come to by this moment, or altogether once this one is over.
    let usualSoFar: Double?
    /// In the calendar's order, without what recurring charges logged: rent falls on any day. Empty for less
    /// than two weeks, which has too few of each to compare.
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
    ///   - earlier: the periods before, oldest first and up to `period`.
    ///   - name: what an entry is called; those called the same are added up.
    init(entries: [InsightsEntry], period: DateInterval, earlier: [DateInterval], firstEntry: Date?, now: Date, calendar: Calendar,
         name: (InsightsEntry) -> String, isRecurring: (InsightsEntry) -> Bool = { _ in false }) {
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
        if let previous = earlier.last, previous.duration > 0, let firstEntry, firstEntry < previous.end {
            previousPace = running(days(of: previous))
        } else {
            previousPace = []
        }

        // Only periods logged from their first day on.
        let whole = earlier.filter { interval in interval.duration > 0 && (firstEntry.map { calendar.startOfDay(for: $0) <= interval.start } ?? false) }
        if whole.count >= 3 {
            let paces = whole.map { running(days(of: $0)) }
            // A shorter one stays at its total, and the last day has all of a longer one.
            usualPace = all.indices.map { index in
                Self.middle(paces.map { pace in index == all.count - 1 ? pace.last ?? 0 : pace[min(index, pace.count - 1)] }) ?? 0
            }
            let elapsed = calendar.dateComponents([.day, .hour, .minute, .second], from: period.start, to: now)
            usualSoFar = Self.middle(whole.map { interval in
                let end = now < period.end ? min(calendar.date(byAdding: elapsed, to: interval.start) ?? interval.end, interval.end) : interval.end
                return within(DateInterval(start: interval.start, end: max(end, interval.start))).reduce(0) { $0 + $1.amount }
            })
        } else {
            usualPace = []
            usualSoFar = nil
        }

        let counted = begun.filter { day in firstEntry.map { day.date >= calendar.startOfDay(for: $0) } ?? false }
        elapsedDays = counted.count
        quietDays = counted.filter { $0.total == 0 }.count
        let most = begun.max { $0.total < $1.total }
        biggest = most.flatMap { $0.total > 0 ? $0 : nil }

        if counted.count >= 14 {
            let recurring: [Date: Double] = shown.reduce(into: [:]) { if isRecurring($1) { $0[calendar.startOfDay(for: $1.date), default: 0] += $1.amount } }
            let byDay = Dictionary(grouping: counted) { calendar.component(.weekday, from: $0.date) }
            weekdays = (0 ..< 7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }.map { number in
                let same = byDay[number] ?? []
                return Weekday(number: number, average: same.reduce(0) { $0 + max($1.total - (recurring[$1.date] ?? 0), 0) } / Double(max(same.count, 1)))
            }
        } else {
            weekdays = []
        }

        typical = Self.middle(shown.map(\.amount))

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

    /// Half are above it and half below. Nil without any.
    static func middle(_ amounts: [Double]) -> Double? {
        guard !amounts.isEmpty else { return nil }
        let sorted = amounts.sorted()
        let half = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[half] : (sorted[half - 1] + sorted[half]) / 2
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
