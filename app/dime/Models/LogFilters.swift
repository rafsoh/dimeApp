//
//  LogFilters.swift
//  dime
//
//  Everything the iPhone's Log can be narrowed by at once: the filters it shares with the Mac, then dates, types,
//  recurring and upcoming. A transaction has to pass every kind that's set, and any one choice within a kind.
//

import CoreData
import Foundation

enum LogDateFilter: Equatable {
    case day(Date)
    case period(InsightsPeriod)
    case custom(ClosedRange<Date>)

    var frame: ChartTimeFrame {
        switch self {
        case .day: return .day
        case .custom: return .custom
        case let .period(period):
            return ChartTimeFrame.logOptions.first { $0.periodType == period.type } ?? .month
        }
    }

    /// The period a stepper moves through. A custom range has none.
    var period: InsightsPeriod? {
        switch self {
        case let .day(date): return InsightsPeriod(type: 0, start: date)
        case let .period(period): return period
        case .custom: return nil
        }
    }

    init(_ period: InsightsPeriod) {
        self = period.type == 0 ? .day(period.start) : .period(period)
    }

    var title: String {
        switch self {
        case let .day(date): return InsightsPeriod(type: 0, start: date).title
        case let .period(period): return period.title
        case let .custom(dates): return InsightsPeriod.custom(dates).title
        }
    }

    var predicate: NSPredicate {
        switch self {
        case let .day(date):
            return NSPredicate(format: "%K == %@", #keyPath(Transaction.day), date as CVarArg)
        case let .period(period):
            return Self.predicate(from: period.start, to: period.end)
        case let .custom(dates):
            let period = InsightsPeriod.custom(dates)
            return Self.predicate(from: period.start, to: period.end)
        }
    }

    private static func predicate(from start: Date, to end: Date) -> NSPredicate {
        NSPredicate(format: "%K >= %@ AND %K < %@", #keyPath(Transaction.date), start as CVarArg, #keyPath(Transaction.date), end as CVarArg)
    }
}

struct LogFilters: Equatable {
    /// Accounts, categories, tags, amounts and days of the week.
    var base = Filters()
    var kinds: Set<EntryKind> = []
    var isRecurring = false
    /// What's still to come, which has no past dates to pick from, so setting one lets go of the other.
    private(set) var isUpcoming = false
    private(set) var dates: LogDateFilter?

    var isEmpty: Bool {
        base.isEmpty && kinds.isEmpty && !isRecurring && !isUpcoming && dates == nil
    }

    mutating func show(_ dates: LogDateFilter?) {
        self.dates = dates
        if dates != nil { isUpcoming = false }
    }

    mutating func toggleUpcoming() {
        isUpcoming.toggle()
        if isUpcoming { dates = nil }
    }

    mutating func toggle(_ kind: EntryKind) {
        if kinds.remove(kind) == nil { kinds.insert(kind) }
    }

    /// The one account shown, whose list has its own side of each transfer.
    var onlyAccount: String? {
        base.accounts.count == 1 ? base.accounts.first : nil
    }

    /// The one tag shown, which rows then leave out.
    var onlyTag: NoteTag? {
        base.tags.count == 1 ? base.tags.first.map { NoteTag($0) } : nil
    }

    // MARK: Fetching

    /// Everything but amounts and days of the week, which the store can't work out: an amount may be in another
    /// currency. `passes` checks those.
    func predicate(in context: NSManagedObjectContext, now: Date = .now) -> NSPredicate {
        var parts: [NSPredicate] = []

        if isUpcoming {
            parts.append(Self.upcomingPredicate(after: now))
            if isRecurring { parts.append(NSPredicate(format: "%K > 0", #keyPath(Transaction.recurringType))) }
        } else {
            parts.append(NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), now as CVarArg))
            if isRecurring { parts.append(NSPredicate(format: "%K == YES", #keyPath(Transaction.onceRecurring))) }
        }

        if let dates { parts.append(dates.predicate) }
        if !kinds.isEmpty { parts.append(Self.any(kinds.map(Self.predicate(for:)))) }
        if !base.accounts.isEmpty { parts.append(accountPredicate) }
        if !base.categories.isEmpty { parts.append(categoryPredicate(in: context)) }
        if !base.tags.isEmpty { parts.append(Self.any(base.tags.map { NoteTags.predicate(for: NoteTag($0)) })) }

        return NSCompoundPredicate(andPredicateWithSubpredicates: parts)
    }

    /// Still ahead, or logged and due again.
    static func upcomingPredicate(after now: Date) -> NSPredicate {
        NSPredicate(format: "%K > 0 OR %K > %@", #keyPath(Transaction.recurringType), #keyPath(Transaction.date), now as CVarArg)
    }

    static func predicate(for kind: EntryKind) -> NSPredicate {
        if kind == .transfer {
            // A balance adjustment moves no money between accounts.
            return NSCompoundPredicate(andPredicateWithSubpredicates: [
                NSPredicate(format: "%K != nil", #keyPath(Transaction.transferID)),
                BalanceAdjustmentPredicate.excluded
            ])
        }
        return TransferPredicate.excluding(NSPredicate(format: "%K == %@", #keyPath(Transaction.income), NSNumber(value: kind == .income)))
    }

    private static func any(_ predicates: [NSPredicate]) -> NSPredicate {
        NSCompoundPredicate(orPredicateWithSubpredicates: predicates)
    }

    private var accountPredicate: NSPredicate {
        var parts: [NSPredicate] = []
        if base.accounts.contains(MainAccount.key) {
            parts.append(NSPredicate(format: "%K == nil", #keyPath(Transaction.account)))
        }
        let ids = base.accounts.compactMap { UUID(uuidString: $0) }
        if !ids.isEmpty { parts.append(NSPredicate(format: "account.id IN %@", ids)) }
        return parts.isEmpty ? NSPredicate(value: false) : Self.any(parts)
    }

    private func categoryPredicate(in context: NSManagedObjectContext) -> NSPredicate {
        var categories: [Category] = []
        var parts: [NSPredicate] = []
        for filter in base.categories {
            switch filter {
            case let .category(id):
                if let category = Self.object(id, in: context, as: Category.self) { categories.append(category) }
            case let .group(id):
                if let group = Self.object(id, in: context, as: CategoryGroup.self) { categories += group.members(in: context) }
            case .uncategorised:
                parts += [false, true].map { CategorySlice.uncategorised(income: $0).predicate }
            case let .uncategorisedOnly(income):
                parts.append(CategorySlice.uncategorised(income: income).predicate)
            }
        }
        if !categories.isEmpty { parts.append(CategoryGroups.transactionPredicate(members: categories)) }
        return parts.isEmpty ? NSPredicate(value: false) : Self.any(parts)
    }

    /// Nil once it's deleted.
    static func object<Object: NSManagedObject>(_ id: NSManagedObjectID, in context: NSManagedObjectContext, as _: Object.Type) -> Object? {
        guard let object = (try? context.existingObject(with: id)) as? Object, !object.isGone else { return nil }
        return object
    }

    /// Whether `passes` has anything to check.
    var needsReading: Bool {
        base.isSet(.amount) || base.isSet(.weekdays)
    }

    /// The amount and the day of the week, counted on the day given.
    func passes(_ transaction: Transaction, on date: Date, converter: CurrencyConverter, calendar: Calendar = .current) -> Bool {
        if base.isSet(.amount) {
            guard let amount = converter.convert(transaction.amount, from: transaction.currencyCode, on: transaction.wrappedDate),
                  base.includes(amount: amount) else { return false }
        }
        return base.includes(weekday: calendar.component(.weekday, from: date))
    }

    // MARK: Keeping up

    /// These filters without categories, groups and accounts that are gone.
    func withoutMissing(in context: NSManagedObjectContext, accounts: [Account]) -> LogFilters {
        var copy = self
        copy.base.categories = base.categories.filter { filter in
            switch filter {
            case let .category(id): return Self.object(id, in: context, as: Category.self) != nil
            case let .group(id):
                return Self.object(id, in: context, as: CategoryGroup.self).map { !$0.members(in: context).isEmpty } ?? false
            case .uncategorised, .uncategorisedOnly: return true
            }
        }
        let keys = Set(accounts.filter { !$0.isGone }.map(\.key))
        copy.base.accounts = base.accounts.filter { $0 == MainAccount.key || keys.contains($0) }
        return copy
    }
}

// MARK: - In words

extension LogFilters {
    /// What's on, short enough for the search field.
    struct Summary: Equatable {
        /// Up to three, for picked categories.
        var emojis: [String] = []
        var texts: [String] = []
        /// Everything in words, for VoiceOver.
        var spoken: [String] = []

        var text: String { texts.joined(separator: " · ") }
    }

    func summary(in context: NSManagedObjectContext, accounts: [AccountChoice], currency: String, calendar: Calendar = .current) -> Summary {
        var summary = Summary()
        func add(_ text: String) {
            summary.texts.append(text)
            summary.spoken.append(text)
        }

        if !base.categories.isEmpty { addCategories(to: &summary, in: context) }

        let picked = accounts.filter { base.accounts.contains($0.key) }
        if picked.count > 2 {
            add(String(localized: "\(picked.count) accounts"))
        } else {
            picked.forEach { add($0.name) }
        }

        EntryKind.allCases.filter(kinds.contains).forEach { add($0.name) }
        if isRecurring { add(String(localized: "Recurring")) }
        if isUpcoming { add(String(localized: "Upcoming")) }
        if let dates { add(dates.title) }
        base.tags.sorted().forEach { add(NoteTag($0).label) }
        if base.isSet(.weekdays) { add(Self.title(ofWeekdays: base.weekdays, calendar: calendar)) }
        if base.isSet(.amount) { add(Self.title(ofAmounts: base.amounts, currency: currency)) }
        return summary
    }

    /// What's on in a few words, to go beside the total: no dates, which the bar below says, and no type or Upcoming
    /// where the word before it already does.
    func caption(in context: NSManagedObjectContext, accounts: [AccountChoice], currency: String, calendar: Calendar = .current) -> String {
        var rest = self
        rest.dates = nil
        rest.isUpcoming = false
        if kinds == [.expense] || kinds == [.income] { rest.kinds = [] }
        let words = rest.summary(in: context, accounts: accounts, currency: currency, calendar: calendar).spoken
        let shown = words.prefix(2).joined(separator: ", ")
        return words.count > 2 ? "\(shown) +\(words.count - 2)" : shown
    }

    /// What's on, to go above the total: the picked categories to picture, and everything but the dates in words.
    struct Headline: Equatable {
        var categories: [CategorySlice] = []
        var text = ""
    }

    func headline(in context: NSManagedObjectContext, accounts: [AccountChoice], currency: String, calendar: Calendar = .current) -> Headline {
        var categories: [CategorySlice] = []
        for filter in base.categories {
            switch filter {
            case let .category(id):
                if let category = Self.object(id, in: context, as: Category.self) { categories.append(.categorised(category)) }
            case let .group(id):
                guard let group = Self.object(id, in: context, as: CategoryGroup.self) else { continue }
                categories.append(.group(group, members: CategoryGroups.resolve(in: context, income: group.income).members(of: group)))
            case .uncategorised, .uncategorisedOnly:
                categories.append(.uncategorised(income: false))
            }
        }
        categories.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        var rest = self
        rest.base.categories = []
        var words = [rest.caption(in: context, accounts: accounts, currency: currency, calendar: calendar)]
        if categories.count > 2 {
            words.insert(String(localized: "\(categories.count) categories"), at: 0)
        } else {
            words.insert(categories.map(\.name).joined(separator: ", "), at: 0)
        }
        return Headline(categories: categories, text: words.filter { !$0.isEmpty }.joined(separator: " · "))
    }

    private func addCategories(to summary: inout Summary, in context: NSManagedObjectContext) {
        var names: [String] = []
        for filter in base.categories {
            switch filter {
            case let .category(id):
                guard let category = Self.object(id, in: context, as: Category.self) else { continue }
                names.append(category.wrappedName)
                summary.emojis.append(category.wrappedEmoji)
            case let .group(id):
                guard let group = Self.object(id, in: context, as: CategoryGroup.self) else { continue }
                names.append(group.wrappedName)
            case .uncategorised, .uncategorisedOnly:
                names.append(Uncategorised.name)
            }
        }
        names.sort()
        summary.spoken += names

        if names.count == 1 {
            summary.texts.append(names[0])
        } else if summary.emojis.count != names.count || names.count > 3 {
            // Emoji alone can't stand for them all.
            summary.emojis = []
            summary.texts.append(String(localized: "\(names.count) categories"))
        } else {
            summary.emojis.sort()
        }
    }

    static func weekend(in calendar: Calendar) -> Set<Int> {
        Set((1 ... 7).filter { day in
            calendar.nextDate(after: .now, matching: DateComponents(weekday: day), matchingPolicy: .nextTime).map(calendar.isDateInWeekend) ?? false
        })
    }

    /// The days of the week in the order the app starts them.
    static func weekdayOrder(startingOn firstWeekday: Int) -> [Int] {
        (0 ..< 7).map { (firstWeekday - 1 + $0) % 7 + 1 }
    }

    static func title(ofWeekdays days: Set<Int>, calendar: Calendar) -> String {
        let weekend = Self.weekend(in: calendar)
        if days == weekend { return String(localized: "Weekends") }
        if days == Set(1 ... 7).subtracting(weekend) { return String(localized: "Weekdays") }
        return weekdayOrder(startingOn: calendar.firstWeekday).filter(days.contains)
            .map { calendar.shortStandaloneWeekdaySymbols[$0 - 1] }
            .joined(separator: ", ")
    }

    static func title(ofAmounts amounts: (from: Double?, to: Double?), currency: String) -> String {
        func money(_ amount: Double) -> String {
            MoneyFormatter.string(amount, currencyCode: currency, showCents: amount != amount.rounded())
        }
        switch amounts {
        case let (from?, to?): return "\(money(from)) – \(money(to))"
        case let (from?, nil): return String(localized: "At least \(money(from))")
        case let (nil, to?): return String(localized: "At most \(money(to))")
        case (nil, nil): return ""
        }
    }
}

// MARK: - Reading

/// What the filtered Log comes to, and which transactions are in it when the store can't tell.
struct LogFilterResult: Equatable {
    var filters: LogFilters
    /// Each transfer once, as the list shows them.
    var count = 0
    var spent = MoneyTotal()
    var income = MoneyTotal()
    /// The transactions that pass, only when `needsReading`.
    var ids: [NSManagedObjectID]?

    init(filters: LogFilters) { self.filters = filters }

    /// Reads the matching transactions. `search` narrows them further.
    static func read(_ filters: LogFilters, search: NSPredicate? = nil, in context: NSManagedObjectContext, converter: CurrencyConverter, now: Date = .now) -> LogFilterResult {
        var result = LogFilterResult(filters: filters)
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [filters.predicate(in: context, now: now), search].compactMap { $0 })
        request.returnsObjectsAsFaults = false
        var transactions = context.fetchReportingFailure(request)

        if filters.needsReading {
            transactions = transactions.filter {
                filters.passes($0, on: filters.isUpcoming ? $0.upcomingDate(after: now) : $0.wrappedDate, converter: converter)
            }
            result.ids = transactions.map(\.objectID)
        }

        result.count = filters.onlyAccount == nil ? transactions.oneLegPerTransfer().count : transactions.count
        let counted = transactions.filter { !$0.isTransfer }
        result.spent = counted.filter { !$0.income }.total(using: converter)
        result.income = counted.filter(\.income).total(using: converter)
        return result
    }
}

extension Transaction {
    /// Its own date while that's ahead, or else when it's next due.
    func upcomingDate(after now: Date) -> Date {
        wrappedDate > now ? wrappedDate : nextTransactionDate
    }
}

/// Reads the filtered Log off the main thread and holds the latest result, for the list and for the sheet over it.
@MainActor
final class LogFilterReader: ObservableObject {
    @Published private(set) var result: LogFilterResult?

    func load(_ filters: LogFilters, search: NSPredicate?) async {
        let converter = CurrencyConverter.current()
        let loaded: LogFilterResult = await withCheckedContinuation { continuation in
            DataController.shared.container.performBackgroundTask { context in
                continuation.resume(returning: .read(filters, search: search, in: context, converter: converter))
            }
        }
        guard !Task.isCancelled, loaded != result else { return }
        result = loaded
    }
}

/// The same one, so a list holding it needn't redraw.
extension LogFilterReader: Equatable {
    nonisolated static func == (lhs: LogFilterReader, rhs: LogFilterReader) -> Bool { lhs === rhs }
}
