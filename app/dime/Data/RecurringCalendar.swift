//
//  RecurringCalendar.swift
//  dime
//
//  What repeats, laid out by day: Insights' calendar on the iPhone and the Mac, and its widget. Days gone show what
//  was logged, and days to come what each repeat's schedule says, up to its end date.
//

import CoreData
import Foundation

/// One charge on one day. A copy of what's shown, so it stays safe to draw after its transaction is deleted.
struct RecurringPayment: Identifiable, Equatable {
    let id: String
    /// What to open: the payment itself, or for one still to come the transaction that repeats.
    let object: NSManagedObjectID?
    let name: String
    /// Nil without a category.
    let emoji: String?
    let colour: String
    let date: Date
    /// In the currency Insights is shown in, or nil without a rate.
    let amount: Double?
    /// "Monthly". Empty for a payment that has been followed by another, which no longer knows.
    let cadence: String
    let isPaid: Bool
}

struct RecurringCalendar: Equatable {
    enum Kind: Equatable { case day, week, month, quarter, year, custom }

    /// How a period is drawn.
    enum Layout: Equatable {
        /// A list alone.
        case list
        /// One row of days, with their amounts.
        case week
        /// A calendar of every day.
        case days
        /// Small months with totals.
        case months
        /// A total for each year.
        case years

        static func of(_ kind: Kind, _ interval: DateInterval, calendar: Calendar) -> Layout {
            switch kind {
            case .day: return .list
            case .week: return .week
            case .month: return .days
            case .quarter, .year: return .months
            case .custom:
                let days = calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 1
                if days <= 7 { return .week }
                if days <= 31 { return .days }
                let year = calendar.date(byAdding: .year, value: 1, to: interval.start) ?? interval.end
                return interval.end <= year ? .months : .years
            }
        }
    }

    struct Day: Identifiable, Equatable {
        let date: Date
        /// The largest first: it gives the day its emoji and colour.
        let payments: [RecurringPayment]
        let isToday: Bool
        let isPast: Bool
        /// Outside the dates picked, in a month they only cover part of. Drawn blank.
        var isOutside = false

        var id: Date { date }
        var total: Double { RecurringCalendar.total(payments) }
        /// Without a rate for any of them there's no amount to give.
        var hasAmount: Bool { payments.contains { $0.amount != nil } }
    }

    /// A calendar, a small month or a year.
    struct Section: Identifiable, Equatable {
        let id: Int
        /// The month or year it's named after.
        let name: Date
        let interval: DateInterval
        /// Blank places before the first day, so days sit under their weekday.
        let leading: Int
        let days: [Day]
        let total: Double

        /// Rows of seven, with nil where there's no day.
        var weeks: [[Day?]] {
            let cells: [Day?] = Array(repeating: nil, count: leading) + days.map(Optional.some)
            return stride(from: 0, to: cells.count, by: 7).map { start in
                let row = Array(cells[start ..< min(start + 7, cells.count)])
                return row + Array(repeating: nil, count: 7 - row.count)
            }
        }
    }

    let kind: Kind
    let interval: DateInterval
    let layout: Layout
    let sections: [Section]
    /// Everything in the period, by date.
    let payments: [RecurringPayment]
    /// The next payment of everything that repeats, soonest first, whatever the period.
    let upcoming: [RecurringPayment]
    /// What everything that still repeats comes to in a year.
    let yearly: Double
    let report: ConversionReport
    let isCurrent: Bool
    let isPast: Bool

    var paid: Double { Self.total(payments.filter(\.isPaid)) }
    var left: Double { Self.total(payments.filter { !$0.isPaid }) }
    var total: Double { Self.total(payments) }
    var due: [RecurringPayment] { payments.filter { !$0.isPaid } }
    /// Nothing repeats, and nothing in the period did.
    var isEmpty: Bool { payments.isEmpty && upcoming.isEmpty }

    func day(_ date: Date?) -> Day? {
        guard let date else { return nil }
        return sections.lazy.flatMap(\.days).first { $0.date == date }
    }

    /// What's listed under the calendar: what's left, then once it's all paid what comes next, and in a period gone by
    /// what cost the most.
    var highlights: [RecurringPayment] {
        if isPast { return payments.sorted(by: Self.largestFirst) }
        return due.isEmpty ? upcoming : due
    }

    static func total(_ payments: [RecurringPayment]) -> Double {
        payments.reduce(0) { $0 + ($1.amount ?? 0) }
    }

    static func largestFirst(_ one: RecurringPayment, _ other: RecurringPayment) -> Bool {
        let (first, second) = (one.amount ?? 0, other.amount ?? 0)
        return first == second ? one.date < other.date : first > second
    }

    init(kind: Kind, interval: DateInterval, payments: [RecurringPayment], upcoming: [RecurringPayment] = [], yearly: Double = 0,
         report: ConversionReport = ConversionReport(), monthStartDay: Int = 1, now: Date = .now, calendar: Calendar = .current) {
        self.kind = kind
        self.interval = interval
        self.upcoming = upcoming
        self.yearly = yearly
        self.report = report
        let inside = payments.filter { interval.start <= $0.date && $0.date < interval.end }.sorted {
            let (day, other) = (calendar.startOfDay(for: $0.date), calendar.startOfDay(for: $1.date))
            return day == other ? Self.largestFirst($0, $1) : day < other
        }
        self.payments = inside
        isCurrent = interval.start <= now && now < interval.end
        isPast = interval.end <= now
        let layout = Layout.of(kind, interval, calendar: calendar)
        self.layout = layout

        let byDay = Dictionary(grouping: inside) { calendar.startOfDay(for: $0.date) }
        let today = calendar.startOfDay(for: now)

        /// `grid` is every day drawn, and `shown` the ones that count.
        func section(_ id: Int, name: Date, grid: DateInterval, shown: DateInterval) -> Section {
            var days: [Day] = []
            var date = calendar.startOfDay(for: grid.start)
            while date < grid.end {
                let isOutside = date < shown.start || date >= shown.end
                days.append(Day(date: date, payments: isOutside ? [] : byDay[date] ?? [], isToday: date == today, isPast: date < today, isOutside: isOutside))
                guard let next = calendar.date(byAdding: .day, value: 1, to: date), next > date else { break }
                date = next
            }
            let weekday = calendar.component(.weekday, from: grid.start)
            return Section(id: id, name: name, interval: shown, leading: (weekday - calendar.firstWeekday + 7) % 7, days: days,
                           total: days.reduce(0) { $0 + $1.total })
        }

        switch layout {
        case .list, .week, .days:
            let name = kind == .month ? monthPeriodNamedMonth(start: interval.start, startDay: monthStartDay, calendar: calendar) : interval.start
            sections = [section(0, name: name, grid: interval, shown: interval)]
        case .months where kind == .year:
            // The chart's months: a year still adds up to its own days when months start late.
            let starts = yearMonthBarStarts(year: interval.start, startDay: monthStartDay, calendar: calendar)
            sections = starts.indices.map { index in
                let whole = DateInterval(start: starts[index], end: index + 1 < starts.count ? starts[index + 1] : max(interval.end, starts[index]))
                return section(index, name: calendar.date(byAdding: .month, value: index, to: interval.start) ?? starts[index], grid: whole, shown: whole)
            }
        case .months, .years:
            let unit: Calendar.Component = layout == .months ? .month : .year
            var parts: [Section] = []
            var whole = calendar.dateInterval(of: unit, for: interval.start)
            while let current = whole, current.start < interval.end {
                let shown = DateInterval(start: max(current.start, interval.start), end: max(min(current.end, interval.end), max(current.start, interval.start)))
                if layout == .months {
                    parts.append(section(parts.count, name: current.start, grid: current, shown: shown))
                } else {
                    let sum = Self.total(inside.filter { shown.start <= $0.date && $0.date < shown.end })
                    parts.append(Section(id: parts.count, name: current.start, interval: shown, leading: 0, days: [], total: sum))
                }
                whole = current.end > current.start ? calendar.dateInterval(of: unit, for: current.end) : nil
            }
            sections = parts
        }
    }

    /// The start of the month period named after a calendar month: under a late start it begins in the month before.
    static func monthStart(named month: Date, startDay: Int = monthStartDaySetting(), calendar: Calendar = .current) -> Date {
        let first = calendar.date(from: calendar.dateComponents([.year, .month], from: month)) ?? month
        let holding = startDay >= 17 ? calendar.date(byAdding: .month, value: -1, to: first) ?? first : first
        return monthPeriodStart(inMonthOf: holding, startDay: startDay, calendar: calendar)
    }

    /// Every date a repeat falls on from `first` up to `end`.
    static func dates(from first: Date?, before end: Date, next: (Date) -> Date?) -> [Date] {
        var dates: [Date] = []
        var date = first
        while let current = date, current < end, dates.count < 5000 {
            dates.append(current)
            guard let following = next(current), following > current else { break }
            date = following
        }
        return dates
    }

    /// Weeks start on the day chosen in Settings.
    static var displayCalendar: Calendar {
        var calendar = Calendar.current
        let firstWeekday = UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.integer(forKey: "firstWeekday") ?? 0
        if (1 ... 7).contains(firstWeekday) { calendar.firstWeekday = firstWeekday }
        return calendar
    }

    /// "M T W T F S S", from the first day of the week.
    static func weekdayLetters(_ calendar: Calendar) -> [String] {
        let letters = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        guard letters.indices.contains(first) else { return letters }
        return Array(letters[first...] + letters[..<first])
    }
}

// MARK: - From the records

extension RecurringCalendar {
    /// - Parameters:
    ///   - charges: everything that repeats, when it's already been fetched.
    ///   - matches: which transactions count, for the Mac's filters.
    static func make(_ dataController: DataController, kind: Kind, interval: DateInterval, charges: [InsightsRecurringCharge]? = nil, now: Date = .now,
                     matches: (Transaction) -> Bool = { _ in true }) -> RecurringCalendar {
        let calendar = displayCalendar
        let today = calendar.startOfDay(for: now)
        let converter = InsightsAccountFilter.converter()
        let charges = charges ?? InsightsRecurringCharge.make(dataController).filter { matches($0.transaction) }
        var report = ConversionReport()

        func payment(_ transaction: Transaction, on date: Date, isPaid: Bool, cadence: String) -> RecurringPayment {
            let id = transaction.objectID.uriRepresentation().absoluteString
            return RecurringPayment(id: "\(id)-\(Int(date.timeIntervalSince1970))", object: transaction.objectID, name: transaction.displayTitle,
                                    emoji: transaction.category?.wrappedEmoji, colour: transaction.wrappedColour, date: date,
                                    amount: converter.convert(transaction.amount, from: transaction.currencyCode, on: date), cadence: cadence, isPaid: isPaid)
        }

        var payments: [RecurringPayment] = []
        var upcoming: [RecurringPayment] = []

        for charge in charges where !charge.transaction.isGone {
            let transaction = charge.transaction
            // Nil once its end date leaves nothing to come.
            let first = transaction.wrappedDate > now ? transaction.wrappedDate : transaction.recurrenceDate(after: transaction.day ?? transaction.wrappedDate)
            let cadence = charge.cadence
            let expected = dates(from: first, before: interval.end) { transaction.recurrenceDate(after: $0) }
            // One from an earlier day that hasn't been logged yet has still been charged.
            payments += expected.filter { $0 >= interval.start }.map { payment(transaction, on: $0, isPaid: $0 < today, cadence: cadence) }

            var next = first
            while let date = next, date < today { next = transaction.recurrenceDate(after: date) }
            if let next { upcoming.append(payment(transaction, on: next, isPaid: false, cadence: cadence)) }

            if !converter.isMainCurrency(transaction.currencyCode) {
                if converter.convert(transaction.amount, from: transaction.currencyCode, on: next ?? now) == nil {
                    report.recordExcluded(transaction.money)
                } else {
                    report.recordConverted()
                }
            }
        }

        if interval.start <= now {
            let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
            var conditions = [
                TransferPredicate.excluding(NSPredicate(format: "%K == YES AND %K == NO", #keyPath(Transaction.onceRecurring), #keyPath(Transaction.income))),
                NSPredicate(format: "%K >= %@ AND %K < %@ AND %K <= %@", #keyPath(Transaction.date), interval.start as NSDate,
                            #keyPath(Transaction.date), interval.end as NSDate, #keyPath(Transaction.date), now as NSDate)
            ]
            if let accounts = InsightsAccountFilter.predicate(in: dataController) { conditions.append(accounts) }
            request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: conditions)
            let cadences = Dictionary(charges.map { ($0.transaction.objectID, $0.cadence) }) { first, _ in first }
            // Sync can leave copies under the same id, so only the first counts.
            var seen = Set<UUID>()
            for transaction in dataController.results(for: request) where !transaction.isGone && matches(transaction) {
                if let id = transaction.id, !seen.insert(id).inserted { continue }
                payments.append(payment(transaction, on: transaction.wrappedDate, isPaid: true, cadence: cadences[transaction.objectID] ?? ""))
            }
        }

        return RecurringCalendar(kind: kind, interval: interval, payments: payments,
                                 upcoming: upcoming.sorted { calendar.isDate($0.date, inSameDayAs: $1.date) ? largestFirst($0, $1) : $0.date < $1.date },
                                 yearly: charges.reduce(0) { $0 + $1.monthly } * 12, report: report, monthStartDay: monthStartDaySetting(), now: now, calendar: calendar)
    }

    /// The month period holding a date.
    static func month(_ dataController: DataController, containing date: Date, now: Date = .now) -> RecurringCalendar {
        let start = calculateStartOfMonthPeriod(earliestDate: date, startOfMonthDay: monthStartDaySetting())
        return make(dataController, kind: .month, interval: DateInterval(start: start, end: monthPeriodStart(after: start)), now: now)
    }
}

// MARK: - Words

extension RecurringPayment {
    /// "Today", "In 3 days", then the date.
    var due: String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: calendar.startOfDay(for: date)).day ?? 0
        guard (0 ... 30).contains(days) else { return CachedFormatter.date(template: "dMMM").string(from: date) }
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.formattingContext = .beginningOfSentence
        return formatter.localizedString(from: DateComponents(day: days))
    }

    /// "Today", "Tomorrow", then "Dec 12", for the end of a line.
    var shortDue: String {
        let calendar = Calendar.current
        return calendar.isDateInToday(date) || calendar.isDateInTomorrow(date) ? due : CachedFormatter.date(template: "dMMM").string(from: date)
    }

    var subtitle: String {
        cadence.isEmpty ? due : String(localized: "\(due) · \(cadence)")
    }
}

extension RecurringCalendar {
    /// What the amount in its heading is: left, paid or due.
    var heading: (amount: Double, caption: String) {
        if isPast || (isCurrent && due.isEmpty) { return (paid, String(localized: "paid")) }
        guard isCurrent else { return (left, String(localized: "due")) }
        switch kind {
        case .week: return (left, String(localized: "left this week"))
        case .month: return (left, String(localized: "left this month"))
        case .quarter: return (left, String(localized: "left this quarter"))
        case .year: return (left, String(localized: "left this year"))
        case .day, .custom: return (left, String(localized: "left"))
        }
    }

    /// "15", or "Dec 1" where the month changes in a calendar that runs across two.
    static func label(_ day: Day, in section: Section, calendar: Calendar = .current) -> String {
        let number = CachedFormatter.date(template: "d").string(from: day.date)
        guard let first = section.days.first?.date, let last = section.days.last?.date, !calendar.isDate(first, equalTo: last, toGranularity: .month),
              day.date == first || calendar.component(.day, from: day.date) == 1 else { return number }
        return CachedFormatter.date(template: "dMMM").string(from: day.date)
    }
}
