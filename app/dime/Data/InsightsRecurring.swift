//
//  InsightsRecurring.swift
//  dime
//
//  Recurring charges as Insights shows them, and the account it shows them for. Shared with the Mac app.
//

import CoreData
import Foundation

/// The account Insights shows, kept between launches like its time frame. Nothing saved means every account.
enum InsightsAccountFilter {
    static let key = "insightsAccount"

    static var selection: String {
        UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.string(forKey: key) ?? ""
    }

    /// The selected account, or nil for every account, including when the selected one was deleted.
    static func choice(among choices: [AccountChoice]) -> AccountChoice? {
        let key = selection
        guard !key.isEmpty else { return nil }
        return choices.first { $0.key == key }
    }

    /// What Insights converts with: into the selected account's currency when it keeps its balance in one of its
    /// own, so that account's Insights are in its currency throughout and never mix two; into the main currency
    /// otherwise. Amounts without a currency still mean the main currency.
    static func converter() -> CurrencyConverter {
        let converter = CurrencyConverter.current()
        let key = selection
        guard !key.isEmpty,
              let code = AccountCurrencies.load(in: DataController.shared.container.viewContext, mainCurrency: converter.mainCurrency).foreignCurrency(of: key)
        else { return converter }
        return converter.converting(into: code)
    }

    /// Matches the selected account's transactions, or nil for every account.
    static func predicate(in dataController: DataController) -> NSPredicate? {
        let key = selection
        guard !key.isEmpty else { return nil }
        return AccountScope(keys: [key]).predicate(in: dataController.container.viewContext)
    }
}

struct InsightsRecurringCharge: Identifiable {
    let transaction: Transaction
    let next: Date
    /// What it's counted in, when that isn't what Insights shows.
    var converter: CurrencyConverter?

    var id: NSManagedObjectID { transaction.objectID }

    // In the main currency at the latest rate known for the next charge, or nil without one.
    var amount: Double? {
        (converter ?? InsightsAccountFilter.converter()).convert(transaction.amount, from: transaction.currencyCode, on: next)
    }

    // A month averages 365.25 / 12 days.
    var monthly: Double {
        let interval = Double(max(1, Int(transaction.recurringCoefficient)))
        let amount = self.amount ?? 0

        if transaction.recurringType == 1 {
            return amount * 30.4375 / interval
        } else if transaction.recurringType == 2 {
            return amount * 30.4375 / 7 / interval
        } else if transaction.recurringType == 3 {
            return amount / interval
        } else {
            return 0
        }
    }

    var cadence: String {
        Recurrence.cadence(type: Int(transaction.recurringType), every: Int(transaction.recurringCoefficient))
    }

    var due: String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date.now), to: calendar.startOfDay(for: next)).day ?? 0

        if days > 30 {
            return CachedFormatter.date(template: "dMMM").string(from: next)
        }

        return RecurringPayment.due(inDays: max(0, days))
    }

    var subtitle: String {
        String(localized: "\(due) · \(cadence)")
    }

    // Charges not logged yet; logged ones are already in the period's transactions.
    func total(from start: Date, to end: Date) -> Double {
        let amount = self.amount ?? 0
        var total = 0.0
        var date: Date? = next

        while let current = date, current < end {
            if current >= start {
                total += amount
            }
            date = transaction.recurrenceDate(after: current)
        }

        return total
    }

    static func report(for charges: [InsightsRecurringCharge]) -> ConversionReport {
        let converter = InsightsAccountFilter.converter()
        var report = ConversionReport()

        for charge in charges where !converter.isMainCurrency(charge.transaction.currencyCode) {
            if charge.amount == nil {
                report.recordExcluded(charge.transaction.money)
            } else {
                report.recordConverted()
            }
        }

        return report
    }

    // Sync can leave duplicate copies of a recurring transaction under the same id, so only the first counts.
    // `everyAccount` leaves out the account Insights is narrowed to, for the widget.
    static func make(_ dataController: DataController, everyAccount: Bool = false) -> [InsightsRecurringCharge] {
        let now = Date.now
        var seen = Set<UUID>()

        // Read once: each charge's amount is asked for several times while sorting and adding up.
        let converter = everyAccount ? CurrencyConverter.current() : InsightsAccountFilter.converter()
        let request = dataController.fetchRequestForRecurringTransactions()

        if !everyAccount, let accounts = InsightsAccountFilter.predicate(in: dataController) {
            request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [request.predicate, accounts].compactMap { $0 })
        }

        return dataController.results(for: request)
            .filter { transaction in
                // Repeating transfers, such as saving towards a goal, aren't charges.
                guard !transaction.income, !transaction.isTransfer, (1 ... 3).contains(transaction.recurringType) else { return false }
                guard let id = transaction.id else { return true }
                return seen.insert(id).inserted
            }
            .map { InsightsRecurringCharge(transaction: $0, next: $0.wrappedDate > now ? $0.wrappedDate : $0.nextTransactionDate, converter: converter) }
            .sorted { $0.next == $1.next ? ($0.amount ?? 0) > ($1.amount ?? 0) : $0.next < $1.next }
    }
}

/// What a period in progress is heading for: what's spent, everyday spending over the time left, and the charges and
/// bills still to come.
///
/// Everyday spending goes by the months before as well as by this period, which takes over as it goes on, so the first
/// days don't decide it. A one-off is in what's spent and isn't repeated for the days left: past a limit set by what
/// the others cost, an expense doesn't raise the rate. Something large typed in by hand every month, such as rent, is
/// expected again a month after the last one. Recurring charges are added as scheduled.
/// Android's `SpendingForecast` does the same.
enum SpendingForecast {
    /// An expense a recurring charge didn't log, in the currency shown.
    struct Expense {
        let date: Date
        let amount: Double
        let name: String
    }

    /// How far back the months before go.
    private static let historyLength = 180
    /// How many days of this period the months before weigh as much as.
    private static let historyWeight = 14.0

    static func historyStart(before start: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: -historyLength, to: start) ?? start
    }

    /// Nil with fewer than three expenses or three days to go by.
    /// - Parameters:
    ///   - spent: everything so far, recurring charges too.
    ///   - expenses: this period's, without what recurring charges logged.
    ///   - history: the same from `historyStart` to `start`.
    ///   - scheduled: recurring charges still to come in the period.
    static func amount(spent: Double, expenses: [Expense], history: [Expense], scheduled: Double, from start: Date, to end: Date, firstDay: Date?,
                       now: Date = .now, calendar: Calendar = .current) -> Double? {
        func days(_ from: Date, _ to: Date) -> Int { max(0, calendar.dateComponents([.day], from: from, to: to).day ?? 0) }
        let today = calendar.startOfDay(for: now)
        let firstDay = calendar.startOfDay(for: firstDay ?? start)
        let known = history.isEmpty ? 0 : days(max(historyStart(before: start, calendar: calendar), firstDay), start)
        let finished = days(max(start, firstDay), today)
        guard expenses.count + history.count >= 3, known + finished >= 2, let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) else { return nil }

        // Today counts for the part of it that's over, going by the hours people are up.
        let time = calendar.dateComponents([.hour, .minute], from: now)
        let gone = min(max((Double(time.hour ?? 0) + Double(time.minute ?? 0) / 60 - 7) / 16, 0), 1)
        let most = limit((history + expenses).map(\.amount))
        func everyday(_ expenses: [Expense]) -> Double { expenses.reduce(0) { $0 + min($1.amount, most) } }

        let weight = min(historyWeight, Double(known) / 2)
        let before = known > 0 ? everyday(history) / Double(known) : 0
        let rate = (before * weight + everyday(expenses)) / max(weight + Double(finished) + gone, 1)
        let left = tomorrow < end ? Double(days(tomorrow, end)) : 0
        return spent + rate * (left + 1 - gone) + scheduled
            + bills(history + expenses, above: most, from: today, to: end, calendar: calendar)
    }

    /// The most an expense adds to the everyday rate: how far the middle half of them spread, by ratio, one and a half
    /// times over again, and at least three times what most cost.
    static func limit(_ amounts: [Double]) -> Double {
        let sorted = amounts.sorted()
        guard sorted.count > 2 else { return .infinity }
        guard sorted.count >= 8 else { return sorted[sorted.count - 2] }
        func quantile(_ share: Double) -> Double {
            let place = share * Double(sorted.count - 1)
            let below = Int(place)
            let above = min(below + 1, sorted.count - 1)
            return sorted[below] + (sorted[above] - sorted[below]) * (place - Double(below))
        }
        let (low, high) = (max(quantile(0.25), 0.01), quantile(0.75))
        return max(high * pow(high / low, 1.5), high * 3)
    }

    /// Large expenses of the same name and much the same amount, about a month apart: what's still to come of them.
    private static func bills(_ expenses: [Expense], above limit: Double, from today: Date, to end: Date, calendar: Calendar) -> Double {
        // One that's a few days late is still expected. After that it has stopped.
        let earliest = calendar.date(byAdding: .day, value: -5, to: today) ?? today
        return Dictionary(grouping: expenses.filter { $0.amount > limit }) { $0.name.lowercased() }.values.reduce(0) { sum, same in
            let recent = same.sorted { $0.date < $1.date }.suffix(3)
            guard recent.count > 1, let last = recent.last else { return sum }
            let isMonthly = zip(recent, recent.dropFirst()).allSatisfy { one, next in
                let gap = calendar.dateComponents([.day], from: calendar.startOfDay(for: one.date), to: calendar.startOfDay(for: next.date)).day ?? 0
                return (26 ... 35).contains(gap)
            }
            let amounts = recent.map(\.amount)
            guard isMonthly, let least = amounts.min(), let most = amounts.max(), most <= least * 1.25 else { return sum }
            let lastDay = calendar.startOfDay(for: last.date)
            guard let first = calendar.date(byAdding: .month, value: 1, to: lastDay), first >= earliest else { return sum }
            var count = 0
            while let due = calendar.date(byAdding: .month, value: count + 1, to: lastDay), due < end { count += 1 }
            return sum + last.amount * Double(count)
        }
    }
}

extension Recurrence {
    /// "Weekly", or "Every 2 weeks".
    static func cadence(type: Int, every: Int) -> String {
        let interval = max(1, every)

        if type == 1 {
            return interval == 1 ? String(localized: "Daily") : String(localized: "Every \(interval) days")
        } else if type == 2 {
            return interval == 1 ? String(localized: "Weekly") : String(localized: "Every \(interval) weeks")
        } else if interval == 12 {
            return String(localized: "Yearly")
        } else {
            return interval == 1 ? String(localized: "Monthly") : String(localized: "Every \(interval) months")
        }
    }
}
