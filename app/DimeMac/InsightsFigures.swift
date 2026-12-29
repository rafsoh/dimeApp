//
//  InsightsFigures.swift
//  DimeMac
//
//  The numbers behind Insights, worked out from plain values so they can be tested without a store: what each day
//  (or month) of the period came to, each category's total, and how both compare with the periods before.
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

enum InsightsSide: Hashable, CaseIterable {
    case spent, income, net
}

struct InsightsFigures {
    /// One column of the chart.
    struct Column: Identifiable {
        let id: Int
        let interval: DateInterval
        let isFuture: Bool
        let isCurrent: Bool
        var spent = 0.0
        var income = 0.0
        /// This column's entries, largest first.
        var entries: [InsightsEntry] = []

        func value(_ side: InsightsSide) -> Double {
            switch side {
            case .spent: return spent
            case .income: return income
            case .net: return income - spent
            }
        }
    }

    struct CategoryRow: Identifiable {
        let id: String
        let isIncome: Bool
        let total: Double
        /// Of all spending, or all income, 0 to 1.
        let share: Double
        /// The same days of the period before, or nil when there was nothing logged that far back.
        let previous: Double?
        /// Over the earlier periods, or nil when there were none.
        let average: Double?
        /// Largest first.
        let entries: [InsightsEntry]
        /// The category's amount in each column of the chart.
        let columns: [Double]
        /// For a group, its categories' own rows, largest first. Empty for a category.
        var members: [CategoryRow] = []

        var change: Double? { previous.map { total - $0 } }

        /// Whether an entry with this category is part of the row.
        func includes(_ category: String) -> Bool {
            members.isEmpty ? id == category : members.contains { $0.id == category }
        }
    }

    /// A category group: which rows to add up into one.
    struct Group {
        let id: String
        let categories: Set<String>
    }

    /// The rows with each group's categories added up into one row, largest first. The totals stay the same: every
    /// category is in at most one group. A group with nothing in this period or the one before has no row.
    /// `averages` is this side's: a category with no row yet this period still counts towards its group's average.
    static func grouped(_ rows: [CategoryRow], by groups: [Group], averages: [String: Double]?) -> [CategoryRow] {
        guard !groups.isEmpty else { return rows }
        func sum(_ values: [Double?]) -> Double? {
            let known = values.compactMap { $0 }
            return known.isEmpty ? nil : known.reduce(0, +)
        }
        var rest = rows
        var result: [CategoryRow] = []
        for group in groups {
            let members = rest.filter { group.categories.contains($0.id) }
            guard let first = members.first else { continue }
            rest.removeAll { group.categories.contains($0.id) }
            result.append(CategoryRow(
                id: group.id, isIncome: first.isIncome, total: members.reduce(0) { $0 + $1.total }, share: members.reduce(0) { $0 + $1.share },
                previous: sum(members.map(\.previous)), average: averages.map { known in group.categories.reduce(0) { $0 + (known[$1] ?? 0) } },
                entries: members.flatMap(\.entries).sorted { $0.amount > $1.amount },
                columns: first.columns.indices.map { column in members.reduce(0) { $0 + $1.columns[column] } },
                members: members
            ))
        }
        return (rest + result).sorted { $0.total == $1.total ? $0.id < $1.id : $0.total > $1.total }
    }

    struct PeriodTotal: Identifiable {
        /// 0 for this period, -1 for the one before.
        let id: Int
        let interval: DateInterval
        let spent: Double
        let income: Double
        var net: Double { income - spent }
    }

    let columns: [Column]
    let spent: Double
    let income: Double
    var net: Double { income - spent }
    /// Up to the same point of the period before, or all of it once this one is over. Nil when nothing was logged then.
    let previousSpent: Double?
    let previousIncome: Double?
    /// What was compared with: the same days of the period before.
    let comparison: DateInterval
    let isInProgress: Bool
    /// Columns that have begun since the first entry ever, for averages.
    let elapsedColumns: Int
    let spending: [CategoryRow]
    let earning: [CategoryRow]
    /// Every category's average over the periods before, with a row or not. Nil without a period to average.
    let spendingAverages: [String: Double]?
    let earningAverages: [String: Double]?
    /// Newest first, this period included, back to the first with anything in it.
    let history: [PeriodTotal]

    func average(_ side: InsightsSide) -> Double {
        let total: Double
        switch side {
        case .spent: total = spent
        case .income: total = income
        case .net: total = net
        }
        return total / Double(max(elapsedColumns, 1))
    }

    /// - Parameters:
    ///   - entries: everything from the first of `periods` on, up to now.
    ///   - periods: oldest first; the last is the one shown.
    ///   - unit: a column's length: days, or months for a year.
    ///   - columnStarts: where each column starts, when they aren't a `unit` apart: a year's months that don't start
    ///     on the 1st.
    ///   - firstEntry: the first thing ever logged, so periods before it don't drag averages down.
    init(entries: [InsightsEntry], periods: [DateInterval], unit: Calendar.Component, columnStarts: [Date]? = nil, firstEntry: Date?, now: Date, calendar: Calendar) {
        let shown = periods.last ?? DateInterval(start: now, duration: 1)
        let inProgress = shown.start <= now && now < shown.end
        isInProgress = inProgress

        var columns: [Column] = []
        var cursor = shown.start
        while cursor < shown.end, columns.count < 62 {
            let following = columnStarts.map { starts in starts.first { $0 > cursor } } ?? calendar.date(byAdding: unit, value: 1, to: cursor)
            let next = min(following ?? shown.end, shown.end)
            guard next > cursor else { break }
            columns.append(Column(id: columns.count, interval: DateInterval(start: cursor, end: next),
                                  isFuture: cursor > now, isCurrent: inProgress && cursor <= now && now < next))
            cursor = next
        }

        func total(_ entries: [InsightsEntry], income: Bool) -> Double {
            entries.reduce(0) { $1.isIncome == income ? $0 + $1.amount : $0 }
        }
        // DateInterval.contains includes its end, which is the next period's first moment.
        func within(_ interval: DateInterval) -> [InsightsEntry] {
            entries.filter { $0.date >= interval.start && $0.date < interval.end }
        }

        let current = within(shown)
        for entry in current {
            guard let index = columns.lastIndex(where: { $0.interval.start <= entry.date }) else { continue }
            if entry.isIncome { columns[index].income += entry.amount } else { columns[index].spent += entry.amount }
            columns[index].entries.append(entry)
        }
        for index in columns.indices { columns[index].entries.sort { $0.amount > $1.amount } }
        self.columns = columns
        spent = total(current, income: false)
        income = total(current, income: true)

        // An unfinished period compares with the last one up to the same moment, as on the iPhone: a salary not
        // paid yet isn't a drop.
        let earlier = Array(periods.dropLast())
        let before = earlier.last ?? DateInterval(start: shown.start, duration: 0)
        if inProgress {
            let elapsed = calendar.dateComponents([.day, .hour, .minute, .second], from: shown.start, to: now)
            let end = calendar.date(byAdding: elapsed, to: before.start) ?? before.end
            comparison = DateInterval(start: before.start, end: min(max(end, before.start), before.end))
        } else {
            comparison = before
        }
        let hasPrevious = firstEntry.map { $0 < before.end && before.duration > 0 } ?? false
        let previous = within(comparison)
        previousSpent = hasPrevious ? total(previous, income: false) : nil
        previousIncome = hasPrevious ? total(previous, income: true) : nil

        let used = earlier.filter { period in firstEntry.map { $0 < period.end } ?? false }
        let begun = columns.filter { !$0.isFuture }
        elapsedColumns = max(1, begun.filter { column in firstEntry.map { $0 < column.interval.end } ?? false }.count)

        history = ([shown] + used.reversed()).enumerated().map { index, period in
            let entries = within(period)
            return PeriodTotal(id: -index, interval: period, spent: total(entries, income: false), income: total(entries, income: true))
        }

        let averaged = used.flatMap { within($0) }
        func averages(income: Bool) -> [String: Double]? {
            used.isEmpty ? nil : averaged.reduce(into: [:]) { if $1.isIncome == income { $0[$1.category, default: 0] += $1.amount / Double(used.count) } }
        }
        spendingAverages = averages(income: false)
        earningAverages = averages(income: true)
        func rows(income: Bool, of whole: Double) -> [CategoryRow] {
            func totals(_ entries: [InsightsEntry]) -> [String: Double] {
                entries.reduce(into: [:]) { if $1.isIncome == income { $0[$1.category, default: 0] += $1.amount } }
            }
            let previousTotals = totals(previous)
            let averageTotals = totals(averaged)
            let columnTotals: [[String: Double]] = columns.map { totals($0.entries) }
            let grouped: [String: [InsightsEntry]] = Dictionary(grouping: current.filter { $0.isIncome == income }, by: { $0.category })
            var rows: [CategoryRow] = []
            for (category, entries) in grouped {
                let sum: Double = entries.reduce(0) { $0 + $1.amount }
                let before: Double? = hasPrevious ? previousTotals[category] ?? 0 : nil
                let average: Double? = used.isEmpty ? nil : (averageTotals[category] ?? 0) / Double(used.count)
                rows.append(CategoryRow(id: category, isIncome: income, total: sum, share: whole > 0 ? sum / whole : 0,
                                        previous: before, average: average,
                                        entries: entries.sorted { $0.amount > $1.amount },
                                        columns: columnTotals.map { $0[category] ?? 0 }))
            }
            // What was in the period before and isn't in this one, so the changes add up to the total's.
            for (category, sum) in previousTotals where hasPrevious && sum > 0 && grouped[category] == nil {
                let average: Double? = used.isEmpty ? nil : (averageTotals[category] ?? 0) / Double(used.count)
                rows.append(CategoryRow(id: category, isIncome: income, total: 0, share: 0, previous: sum, average: average,
                                        entries: [], columns: columns.map { _ in 0 }))
            }
            return rows.sorted { $0.total == $1.total ? $0.id < $1.id : $0.total > $1.total }
        }
        spending = rows(income: false, of: spent)
        earning = rows(income: true, of: income)
    }
}

/// Round numbers for a chart's side: at most three lines, the top one at or above the largest value.
enum ChartScale {
    static func ticks(upTo maximum: Double) -> [Double] {
        guard maximum > 0, maximum.isFinite else { return [1] }
        let rough = maximum / 3
        let power = pow(10, floor(log10(rough)))
        let step = ([1, 2, 2.5, 5, 10].first { $0 * power >= rough * 0.999_999 } ?? 10) * power
        let count = max(1, Int((maximum / step - 0.000_001).rounded(.up)))
        return (1 ... count).map { Double($0) * step }
    }
}
