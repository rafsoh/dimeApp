//
//  Helper.swift
//  dime
//
//  Created by Rafael Soh on 13/8/22.
//

import CoreData
import Foundation

/// How a transaction without a category is shown.
enum Uncategorised {
    static let colour = "#8E8E93"
    static var name: String { String(localized: "No Category") }

    static func symbol(income: Bool) -> String {
        income ? "arrow.down.left" : "arrow.up.right"
    }
}

extension String {
    /// Without surrounding whitespace. Log rows ask for every title on each redraw, and trimming builds and
    /// frees a character set each time (DIME-IOS-1T), so a note that needs no trimming is returned as it is.
    var trimmedForDisplay: String {
        guard let first = first, let last = last else {
            return self
        }

        guard first.isWhitespace || first.isNewline || last.isWhitespace || last.isNewline else {
            return self
        }

        return trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// What happens to a deleted category's transactions and Quick Add templates.
enum DeleteCategoryFate: Equatable {
    /// Move them to another category of the same kind, or leave them without one when nil.
    case move(to: Category?)
    /// Delete them along with the category.
    case delete
}

extension Transaction {
    var wrappedAmount: Double {
        amount
    }

    var wrappedDate: Date {
        date ?? Date.now
    }

    var wrappedNote: String {
        note ?? ""
    }

    /// The note as a title. Tags are shown apart from it, or not at all where there's no room, so "Ramen #japan" is
    /// titled like any other ramen.
    private var titleNote: String {
        noteWithoutTags
    }

    /// What to call the transaction on screen: its note, or when it has none, "Balance adjustment", the accounts of a
    /// transfer ("Main → Savings"), its category's name, or "Expense" or "Income". The category's name isn't stored
    /// as the note, so renaming the category renames the transactions logged without one.
    var displayTitle: String {
        let trimmed = titleNote.trimmedForDisplay
        if !trimmed.isEmpty {
            return trimmed
        }
        if isBalanceAdjustment {
            return String(localized: "Balance adjustment")
        }
        if isTransfer {
            return transferTitle ?? String(localized: "Transfer")
        }
        if let category {
            return category.wrappedName
        }
        return income ? String(localized: "Income") : String(localized: "Expense")
    }

    var money: MoneyEntry {
        MoneyEntry(id: id, amount: amount, currencyCode: currencyCode, date: wrappedDate, income: income)
    }

    var wrappedCategoryName: String {
        category?.wrappedName ?? Uncategorised.name
    }

    var wrappedColour: String {
        category?.wrappedColour ?? Uncategorised.colour
    }

    var nextTransactionDate: Date {
        recurrenceDate(after: day ?? Date.now) ?? date ?? Date.now
    }

    /// The payment after `date`, or nil when it doesn't repeat or that would be past its end date.
    func recurrenceDate(after date: Date) -> Date? {
        guard let next = Recurrence.date(after: date, type: Int(recurringType), every: Int(recurringCoefficient), monthDay: recurrenceMonthDay) else {
            return nil
        }

        if let recurrenceEnd, next > recurrenceEnd {
            return nil
        }

        return next
    }

    /// The day of the month a monthly repeat is meant for. One from the 31st falls on the 28th in February, and
    /// goes back to the 31st in March because the day it started on is kept with it.
    var recurrenceMonthDay: Int {
        Recurrence.monthDay(of: day ?? date ?? Date.now, stored: Int(recurrenceDay))
    }

    /// Payments still to come, or nil when it repeats without an end.
    var paymentsLeft: Int? {
        guard recurringType > 0, let recurrenceEnd else { return nil }
        let start = day ?? date ?? Date.now
        let later = Recurrence.count(after: start, through: recurrenceEnd, type: Int(recurringType), every: Int(recurringCoefficient), monthDay: recurrenceMonthDay)
        return wrappedDate > Date.now ? later + 1 : later
    }

    /// What was picked in a repeat menu. The day of the month is kept while it still repeats monthly.
    func setRecurrence(type: Int, every: Int, end: Date?) {
        recurringCoefficient = Int16(max(1, every))

        guard type > 0 else {
            clearRecurrence()
            return
        }

        recurringType = Int16(type)
        if recurrenceEnd != end { recurrenceEnd = end }
        if type != 3, recurrenceDay != 0 { recurrenceDay = 0 }
    }

    /// Whether this is an earlier payment of what `later` is repeating, with `later` on `day`.
    func isBefore(_ day: Date, inSeriesOf later: Transaction, monthDay: Int = 0) -> Bool {
        guard let start = self.day, start < day, income == later.income, account == later.account,
              // One logged while catching up on several never carried the repeat, so it has no interval of its own.
              recurringCoefficient == 0 || recurringCoefficient == later.recurringCoefficient, isTransfer == later.isTransfer,
              // Tagging one payment, say with a trip, doesn't take it out of the repeat.
              noteWithoutTags == later.noteWithoutTags, !noteWithoutTags.isEmpty || amount == later.amount else { return false }
        // Older versions step from each payment to the next, so days cut short by February stay short: `monthDay` 0.
        var date = start
        while let next = Recurrence.date(after: date, type: Int(later.recurringType), every: Int(later.recurringCoefficient), monthDay: monthDay), next > date {
            if next == day { return true }
            if next > day { return false }
            date = next
        }
        return false
    }

    /// The repeat has moved to a later payment, or was stopped. An end date that stays behind on a payment that no
    /// longer repeats means an older version of Dime moved the repeat, see `DataController.repairRecurrences`.
    func clearRecurrence() {
        recurringType = 0
        if recurrenceEnd != nil { recurrenceEnd = nil }
        if recurrenceDay != 0 { recurrenceDay = 0 }
    }
}

/// The payment a repeat moved to, for the Mac's Undo, which moves the repeat back to an earlier one.
struct RepeatCarrier {
    let payment: Transaction
    private let id: UUID?
    /// The last payment of a repeat carries nothing on.
    private let isRepeating: Bool

    init(_ payment: Transaction) {
        self.payment = payment
        id = payment.id
        isRepeating = payment.recurringType > 0
    }

    /// It as it is now: deleted and brought back by Undo, it's a new object with the same id.
    func current(in context: NSManagedObjectContext) -> Transaction? {
        if !payment.isGone { return payment }
        guard let id else { return nil }
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "%K == %@", #keyPath(Transaction.id), id as CVarArg)
        return (try? context.fetch(request))?.first { !$0.isGone }
    }

    /// Whether it's gone, or its repeat went on to a later payment or was stopped. An earlier payment that repeats
    /// again then would log the later ones a second time.
    func hasMovedOn(in context: NSManagedObjectContext) -> Bool {
        guard let current = current(in: context) else { return true }
        return isRepeating && current.recurringType == 0
    }
}

/// The dates of a repeat: every so many days, weeks or months.
enum Recurrence {
    static func date(after date: Date, type: Int, every: Int, monthDay: Int, calendar: Calendar = .current) -> Date? {
        // Records from older app versions can have a coefficient of 0, which would never advance.
        let interval = max(1, every)

        switch type {
        case 1:
            return calendar.date(byAdding: .day, value: interval, to: date)
        case 2:
            return calendar.date(byAdding: .day, value: interval * 7, to: date)
        case 3:
            guard let next = calendar.date(byAdding: .month, value: interval, to: date) else { return nil }
            // Every month has a 28th, so only later days can have been cut short.
            guard monthDay > 28, let days = calendar.range(of: .day, in: .month, for: next)?.count else { return next }
            return calendar.date(byAdding: .day, value: min(monthDay, days) - calendar.component(.day, from: next), to: next)
        default:
            return nil
        }
    }

    /// The day of the month to keep to: the stored one while `date` is where it falls that month, otherwise
    /// `date`'s own, such as after the payment was moved to another day.
    static func monthDay(of date: Date, stored: Int, calendar: Calendar = .current) -> Int {
        let own = calendar.component(.day, from: date)
        guard stored > 28, let days = calendar.range(of: .day, in: .month, for: date)?.count, min(stored, days) == own else { return own }
        return stored
    }

    /// The last moment of the day, so every payment dated that day is included.
    static func end(on day: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: day)
        return calendar.date(byAdding: DateComponents(day: 1, second: -1), to: start) ?? day
    }

    /// The payments from `start` to `end`, `start` itself included.
    static func summary(from start: Date, through end: Date, type: Int, every: Int, monthDay: Int? = nil, calendar: Calendar = .current) -> (count: Int, last: Date) {
        let start = calendar.startOfDay(for: start)
        let monthDay = monthDay ?? calendar.component(.day, from: start)
        var count = 1
        var last = start
        while count < 10000, let next = date(after: last, type: type, every: every, monthDay: monthDay, calendar: calendar), next > last, next <= end {
            count += 1
            last = next
        }
        return (count, last)
    }

    static func count(after start: Date, through end: Date, type: Int, every: Int, monthDay: Int) -> Int {
        summary(from: start, through: end, type: type, every: every, monthDay: monthDay).count - 1
    }
}

extension Sequence where Element == Transaction {
    func total(using converter: CurrencyConverter, signed: Bool = false) -> MoneyTotal {
        converter.total(of: lazy.map(\.money), signed: signed)
    }
}

extension TemplateTransaction {
    /// The most Quick Add templates there can be, as many as the widgets show.
    static let quickAddLimit = 4

    var wrappedAmount: Double {
        amount
    }

    var wrappedNote: String {
        note ?? ""
    }

    /// The note as a title. Tags are shown apart from it, or not at all where there's no room, so "Ramen #japan" is
    /// titled like any other ramen.
    private var titleNote: String {
        NoteTags.removing(from: wrappedNote)
    }

    var wrappedEmoji: String {
        category?.wrappedEmoji ?? ""
    }

    var wrappedColour: String {
        category?.wrappedColour ?? Uncategorised.colour
    }

    /// What to call the template on screen: its note, then its category, then "Expense" or "Income".
    var displayTitle: String {
        let trimmed = titleNote.trimmedForDisplay
        if !trimmed.isEmpty {
            return trimmed
        }
        if let category {
            return category.wrappedName
        }
        return income ? String(localized: "Income") : String(localized: "Expense")
    }
}

extension Category {
    var wrappedColour: String {
        colour ?? "#FFFFFF"
    }

    var wrappedEmoji: String {
        emoji ?? "😄️"
    }

    var wrappedName: String {
        name ?? ""
    }

    var wrappedDate: Date {
        dateCreated ?? Date.now
    }

    var fullName: String {
        wrappedEmoji + "  " + wrappedName
    }

    var allTransactions: [Transaction] {
        let set = transactions as? Set<Transaction> ?? []
        return set.sorted {
            $0.wrappedDate < $1.wrappedDate
        }
    }

    var transactionCount: Int {
        transactions?.count ?? 0
    }
}

public extension Budget {
    var wrappedColour: String {
        category?.wrappedColour ?? "#FFFFFF"
    }

    var wrappedName: String {
        category?.wrappedName ?? ""
    }

    var wrappedEmoji: String {
        category?.wrappedEmoji ?? ""
    }

    var fullName: String {
        return wrappedEmoji + " " + wrappedName
    }

    var wrappedDate: Date {
        return startDate ?? Date.now
    }

    var endDate: Date {
        if type == 1 {
            return Calendar.current.date(byAdding: .day, value: 1, to: startDate ?? Date.now)!
        } else if type == 2 {
            return Calendar.current.date(byAdding: .day, value: 7, to: startDate ?? Date.now)!
        } else if type == 3 {
            return monthlyBudgetStart(after: startDate ?? Date.now)
        } else if type == 4 {
            return Calendar.current.date(byAdding: .year, value: 1, to: startDate ?? Date.now)!
        }
        return startDate ?? Date.now
    }
}

public extension MainBudget {
    var wrappedDate: Date {
        return startDate ?? Date.now
    }

    var endDate: Date {
        if type == 1 {
            return Calendar.current.date(byAdding: .day, value: 1, to: startDate ?? Date.now)!
        } else if type == 2 {
            return Calendar.current.date(byAdding: .day, value: 7, to: startDate ?? Date.now)!
        } else if type == 3 {
            return monthlyBudgetStart(after: startDate ?? Date.now)
        } else if type == 4 {
            return Calendar.current.date(byAdding: .year, value: 1, to: startDate ?? Date.now)!
        }

        return startDate ?? Date.now
    }
}

// MARK: - Rollover

/// The fields both budget entities share, so rollover works the same for the overall budget and category budgets.
protocol RolloverBudget: NSManagedObject {
    var amount: Double { get set }
    var type: Int16 { get set }
    var startDate: Date? { get set }
    var rolloverEnabled: Bool { get set }
    var rolloverAnchor: Date? { get set }
    var rolloverBalance: Double { get set }
    /// Which accounts the budget counts. Nil counts every account.
    var accountScope: String? { get set }
}

extension Budget: RolloverBudget {}
extension MainBudget: RolloverBudget {}
extension GroupBudget: RolloverBudget {}

/// Which spending a budget counts.
enum BudgetScope {
    /// Every expense: the overall budget.
    case overall
    case category(Category)
    /// A group's categories. Empty matches nothing, never everything.
    case members([Category])

    /// Nil for the overall budget, which adds no category condition.
    var predicate: NSPredicate? {
        switch self {
        case .overall: return nil
        case let .category(category): return NSPredicate(format: "%K == %@", #keyPath(Transaction.category), category)
        case let .members(members): return CategoryGroups.transactionPredicate(members: members)
        }
    }
}

/// Carries what's left (or overspent) in each period into the next.
///
/// Nothing is stored per period. From `anchor` on, every period adds `amount` and every expense takes away from it,
/// so the carry into a period is `balance + periods since anchor × amount − spent since anchor`. Edits that change the
/// budget's shape lock the carry so far into `balance` and move `anchor` to the new current period, so earlier periods
/// keep the settings they had.
struct BudgetRollover: Equatable {
    /// 1 day, 2 week, 3 month, 4 year, as stored on `Budget.type`.
    let type: Int
    let amount: Double
    let anchor: Date
    let balance: Double

    init(type: Int, amount: Double, anchor: Date, balance: Double) {
        self.type = type
        self.amount = amount
        self.anchor = anchor
        self.balance = balance
    }

    init?(_ budget: RolloverBudget) {
        guard budget.rolloverEnabled, let anchor = budget.rolloverAnchor else { return nil }
        self.init(type: Int(budget.type), amount: budget.amount, anchor: anchor, balance: budget.rolloverBalance)
    }

    static func step(for type: Int) -> (component: Calendar.Component, value: Int) {
        switch type {
        case 1:
            return (.day, 1)
        case 2:
            return (.day, 7)
        case 4:
            return (.year, 1)
        default:
            return (.month, 1)
        }
    }

    private func start(after periods: Int) -> Date {
        if type == 3 {
            return monthlyBudgetStart(after: anchor, months: periods)
        }
        let step = Self.step(for: type)
        return Calendar.current.date(byAdding: step.component, value: step.value * periods, to: anchor) ?? anchor
    }

    /// Whole periods between the anchor and a period starting at `start`, or nil when it starts before the anchor.
    func periods(until start: Date) -> Int? {
        guard start >= anchor else { return nil }
        let step = Self.step(for: type)
        let raw = Calendar.current.dateComponents([step.component], from: anchor, to: start).value(for: step.component) ?? 0
        var count = max(0, raw / step.value)
        while self.start(after: count + 1) <= start {
            count += 1
        }
        while count > 0, self.start(after: count) > start {
            count -= 1
        }
        return count
    }

    /// What carries into the period starting at `start`, given what was spent from the anchor up to it.
    func carryIn(at start: Date, spentSinceAnchor: Double) -> Double? {
        guard let periods = periods(until: start) else { return nil }
        return balance + Double(periods) * amount - spentSinceAnchor
    }

    /// Expenses from the anchor up to `start`; matches nothing when the period starts before the anchor.
    /// Transfers are never spending. `accounts` limits it to the budget's accounts.
    static func spendingPredicate(_ rollover: BudgetRollover?, before start: Date, category: Category?, accounts: NSPredicate? = nil) -> NSPredicate {
        spendingPredicate(rollover, before: start, scope: category.map(BudgetScope.category) ?? .overall, accounts: accounts)
    }

    /// The same, for any kind of budget. A group's scope never widens to all spending: with no categories it
    /// matches nothing.
    static func spendingPredicate(_ rollover: BudgetRollover?, before start: Date, scope: BudgetScope, accounts: NSPredicate? = nil) -> NSPredicate {
        guard let rollover, start > rollover.anchor else { return NSPredicate(value: false) }
        var predicates = [
            NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), rollover.anchor as CVarArg),
            NSPredicate(format: "%K < %@", #keyPath(Transaction.date), start as CVarArg),
            NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg),
            NSPredicate(format: "income = %d", false),
            TransferPredicate.excluded
        ]
        if let scoped = scope.predicate {
            predicates.append(scoped)
        }
        if let accounts {
            predicates.append(accounts)
        }
        return NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
    }
}

/// How saving an edited budget changes its rollover. Worked out before the edit is applied, so the alert can describe it.
enum RolloverChange: Equatable {
    /// Nothing about rollover changes.
    case unchanged
    /// A new budget, or an existing one turning rollover on: it starts with the current period.
    case start
    /// Rollover is turned off and the carry is cleared.
    case stop
    /// The time frame or category changed, so the carry is cleared and rollover starts again from the current period.
    case reset
    /// The amount or reset day changed: the carry so far is kept and the new settings apply from the current period.
    case lockIn

    static func make(wasEnabled: Bool, isEnabled: Bool, isNew: Bool, typeChanged: Bool, categoryChanged: Bool, amountChanged: Bool, startChanged: Bool) -> RolloverChange {
        switch (wasEnabled, isEnabled) {
        case (false, false):
            return .unchanged
        case (false, true):
            return .start
        case (true, false):
            return .stop
        case (true, true):
            if isNew {
                return .start
            }
            if typeChanged || categoryChanged {
                return .reset
            }
            if amountChanged || startChanged {
                return .lockIn
            }
            return .unchanged
        }
    }

    /// Applies the change to a budget whose amount, type and start date are already the new ones.
    /// `carry` is what carried into the current period under the old settings.
    func apply(to budget: RolloverBudget, currentStart: Date, carry: Double) {
        switch self {
        case .unchanged:
            break
        case .start, .reset:
            budget.rolloverEnabled = true
            budget.rolloverAnchor = currentStart
            budget.rolloverBalance = 0
        case .stop:
            budget.rolloverEnabled = false
            budget.rolloverAnchor = nil
            budget.rolloverBalance = 0
        case .lockIn:
            budget.rolloverEnabled = true
            budget.rolloverAnchor = currentStart
            budget.rolloverBalance = carry
        }
    }
}
