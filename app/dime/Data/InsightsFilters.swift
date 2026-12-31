//
//  InsightsFilters.swift
//  dime
//
//  What the iPhone's Insights is narrowed to, and the looks at spending its chart swipes through.
//

import CoreData
import Foundation

/// What Insights is narrowed to beyond its one account, which `InsightsAccountFilter` keeps. Set before the dashboard
/// is worked out and read by everything it fetches, the pages it opens included. Only used on the main thread.
enum InsightsFilter {
    static var current = LogFilters()
}

extension LogFilters {
    /// These filters for Insights, whose dates and one account are kept apart: one account has a balance and
    /// transfers to show, and may have a currency of its own.
    var insightsNarrowing: LogFilters {
        var copy = self
        copy.show(nil)
        if copy.onlyAccount != nil { copy.base.accounts = [] }
        return copy
    }

    /// Whether Insights can show the same. It has no transfers, repeats or upcoming to narrow to.
    var fitsInsights: Bool {
        !isUpcoming && !isRecurring && !kinds.contains(.transfer)
    }

    /// The period Insights opens on for the Log's dates. It has no single days, so a day shows its week; all time
    /// runs from the first log to today.
    func insightsPeriod(firstDay: Date?, firstDayOfMonth: Int, now: Date = .now) -> InsightsPeriod {
        switch dates {
        case let .period(period)?:
            return period
        case let .day(day)?:
            return InsightsPeriod(type: 1, start: InsightsPeriod.start(containing: day, type: 1, firstDayOfMonth: firstDayOfMonth))
        case let .custom(range)?:
            return .custom(range)
        case nil:
            return .custom(min(firstDay ?? now, now)...now)
        }
    }
}

/// One category's part of each bar.
struct InsightsStackPart: Identifiable {
    let slice: CategorySlice
    /// One for each of the period's days or months, as the buckets are.
    let values: [Double]

    var id: String { slice.id }

    /// Largest first, which is drawn at the bottom. Empty for a single category, whose bars are plain.
    static func make(from transactions: [Transaction], totals: [InsightsCategoryTotal], dates: [Date], converter: CurrencyConverter) -> [InsightsStackPart] {
        guard totals.count > 1, !dates.isEmpty else { return [] }
        var values = [CategorySlice: [Double]]()
        for transaction in transactions {
            guard let index = dates.lastIndex(where: { $0 <= transaction.wrappedDate }) else { continue }
            values[CategorySlice(transaction), default: Array(repeating: 0, count: dates.count)][index] += converter.amountInBreakdown(of: transaction.money)
        }
        return totals.compactMap { total in values[total.slice].map { InsightsStackPart(slice: total.slice, values: $0) } }
    }
}

/// What was spent under one name, such as a shop's.
struct InsightsPlace: Identifiable {
    let name: String
    let total: Double
    let count: Int
    /// Its largest expense's. Nil without one.
    let categoryID: NSManagedObjectID?

    var id: String { name }

    /// What an expense goes by. Empty when it was only given a category.
    static func name(of transaction: Transaction) -> String {
        transaction.wrappedNote.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isSame(_ name: String, _ other: String) -> Bool { name.lowercased() == other.lowercased() }
}

/// Spending beyond its bars: each day of a month, how it builds up against a usual period, which days of the week cost
/// the most, and the names it went to.
struct InsightsLooks {
    let patterns: InsightsPatterns
    /// The first few, largest first.
    var places: [InsightsPlace] = []

    /// About a month: a week's bars are its days already, and a year's would be too small to tap.
    var showsDays: Bool { (15 ... 42).contains(patterns.days.count) && patterns.biggest != nil }
    /// Without a name that came up twice, they'd be the largest expenses again.
    var showsPlaces: Bool { places.contains { $0.count > 1 } }

    /// The usual period's build-up, or the last one's until there are enough to say what's usual.
    var base: [Double] { patterns.usualPace.isEmpty ? patterns.previousPace : patterns.usualPace }
    var isUsual: Bool { !patterns.usualPace.isEmpty }

    var showsPace: Bool { patterns.pace.count > 1 && (base.last ?? 0) > 0 }
    var showsWeekdays: Bool { patterns.weekdays.contains { $0.average > 0 } }

    /// More, or less, spent by now than in the period it's held against.
    var paceChange: Double {
        let spent = patterns.pace.last ?? 0
        if let usual = patterns.usualSoFar { return spent - usual }
        let isOver = patterns.pace.count == patterns.days.count
        return spent - (isOver ? base.last ?? 0 : base[min(patterns.pace.count, base.count) - 1])
    }

    /// Reads them off the main thread: they go back over the periods before, which can be years.
    @MainActor
    static func load(period: InsightsPeriod, narrowing: LogFilters, account: AccountChoice?, firstDay: Date?, now: Date = .now) async -> InsightsLooks {
        // Enough to say what's usual, without reading a whole history of years.
        let count = period.type == 3 ? 3 : 6
        let earlier = period.comparesWithPrevious ? (1 ... count).reversed().map { period.shifted(by: -$0) } : []
        let intervals = earlier.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) }
        let shown = DateInterval(start: period.start, end: max(period.start, period.end))
        let converter = InsightsAccountFilter.converter()
        let mainConverter = CurrencyConverter.current()
        let calendar = TransactionSearchQuery.appCalendar()
        let scope = account.map { AccountScope(keys: [$0.key]) }

        return await withCheckedContinuation { continuation in
            DataController.shared.container.performBackgroundTask { context in
                var parts = [
                    NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), (intervals.first?.start ?? shown.start) as CVarArg),
                    NSPredicate(format: "%K < %@", #keyPath(Transaction.date), min(shown.end, max(now, shown.start)) as CVarArg),
                    NSPredicate(format: "%K == NO", #keyPath(Transaction.income)),
                    TransferPredicate.excluded
                ]
                if let account = scope?.predicate(in: context) { parts.append(account) }
                if !narrowing.isEmpty { parts.append(narrowing.predicate(in: context, now: now)) }

                let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
                request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: parts)
                request.returnsObjectsAsFaults = false
                let transactions = context.fetchReportingFailure(request).filter {
                    !narrowing.needsReading || narrowing.passes($0, on: $0.wrappedDate, converter: mainConverter)
                }
                let entries = transactions.enumerated().map { index, transaction in
                    InsightsEntry(date: transaction.wrappedDate, amount: converter.amountInBreakdown(of: transaction.money), isIncome: false, category: String(index), index: index)
                }
                let repeats = transactions.map(\.onceRecurring)
                let names = transactions.map(InsightsPlace.name)
                let categories = transactions.map { $0.category?.objectID }
                let patterns = InsightsPatterns(entries: entries, period: shown, earlier: intervals, firstEntry: firstDay, now: now, calendar: calendar) {
                    names[$0.index]
                } isRecurring: {
                    repeats[$0.index]
                }
                let places = patterns.places.filter { !$0.name.isEmpty }.prefix(3).map { place in
                    InsightsPlace(name: place.name, total: place.total, count: place.count, categoryID: Int(place.category).flatMap { categories[$0] })
                }
                continuation.resume(returning: InsightsLooks(patterns: patterns, places: places))
            }
        }
    }
}
