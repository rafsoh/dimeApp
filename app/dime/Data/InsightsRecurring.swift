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

    var id: NSManagedObjectID { transaction.objectID }

    // In the main currency at the latest rate known for the next charge, or nil without one.
    var amount: Double? {
        InsightsAccountFilter.converter().convert(transaction.amount, from: transaction.currencyCode, on: next)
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
        let interval = max(1, Int(transaction.recurringCoefficient))

        if transaction.recurringType == 1 {
            return interval == 1 ? String(localized: "Daily") : String(localized: "Every \(interval) days")
        } else if transaction.recurringType == 2 {
            return interval == 1 ? String(localized: "Weekly") : String(localized: "Every \(interval) weeks")
        } else if interval == 12 {
            return String(localized: "Yearly")
        } else {
            return interval == 1 ? String(localized: "Monthly") : String(localized: "Every \(interval) months")
        }
    }

    var due: String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date.now), to: calendar.startOfDay(for: next)).day ?? 0

        if days > 30 {
            return CachedFormatter.date(template: "dMMM").string(from: next)
        }

        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.formattingContext = .beginningOfSentence
        return formatter.localizedString(from: DateComponents(day: max(0, days)))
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
    static func make(_ dataController: DataController) -> [InsightsRecurringCharge] {
        let now = Date.now
        var seen = Set<UUID>()

        let request = dataController.fetchRequestForRecurringTransactions()

        if let accounts = InsightsAccountFilter.predicate(in: dataController) {
            request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [request.predicate, accounts].compactMap { $0 })
        }

        return dataController.results(for: request)
            .filter { transaction in
                // Repeating transfers, such as saving towards a goal, aren't charges.
                guard !transaction.income, !transaction.isTransfer, (1 ... 3).contains(transaction.recurringType) else { return false }
                guard let id = transaction.id else { return true }
                return seen.insert(id).inserted
            }
            .map { InsightsRecurringCharge(transaction: $0, next: $0.wrappedDate > now ? $0.wrappedDate : $0.nextTransactionDate) }
            .sorted { $0.next == $1.next ? ($0.amount ?? 0) > ($1.amount ?? 0) : $0.next < $1.next }
    }
}

/// What a period in progress is heading for. Recurring charges are added as scheduled rather than extrapolated, so
/// rent paid on the 1st doesn't inflate the pace.
enum SpendingForecast {
    /// Nil with fewer than three expenses or three days to go by.
    /// - Parameters:
    ///   - discretionary: the part of `spent` that recurring charges didn't log.
    ///   - scheduled: recurring charges still to come in the period.
    static func amount(spent: Double, discretionary: Double, count: Int, scheduled: Double, from start: Date, to end: Date, firstDay: Date?,
                       now: Date = .now, calendar: Calendar = .current) -> Double? {
        guard count >= 3 else { return nil }
        let today = calendar.startOfDay(for: now)
        let trackedStart = calendar.startOfDay(for: max(start, firstDay ?? start))
        let elapsed = (calendar.dateComponents([.day], from: trackedStart, to: today).day ?? 0) + 1
        guard elapsed > 2, let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) else { return nil }
        let remaining = max(0, calendar.dateComponents([.day], from: tomorrow, to: end).day ?? 0)
        return spent + discretionary / Double(elapsed) * Double(remaining) + scheduled
    }
}
