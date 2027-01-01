//
//  InsightsPace.swift
//  dime
//
//  Where a goal or debt is heading, and how that's said. Shared with the Mac app.
//

import CoreData
import Foundation

/// Where the goal or debt Insights shows is heading: the Pace card, under its balance, for the period in progress.
/// Worked out with the dashboard's data. Nil when there's nothing to plan with: a goal without an amount, or a debt
/// without what was borrowed, without a monthly payment, or with one that doesn't cover the interest.
struct InsightsPace {
    enum State {
        /// Going in fast enough to reach the target by its deadline. `monthsEarly` counts calendar months.
        case onTrack(reach: Date, perMonth: Double, monthsEarly: Int)
        /// Too slow for the deadline.
        case behind(reach: Date?, perMonth: Double, monthsLate: Int)
        /// Nothing in it and nothing going in. `needed` a month, with a deadline.
        case notStarted(needed: Double?)
        /// Something in it, nothing going in lately. `lastIn` is when money last went in, if ever, and `isRecent`
        /// says that was lately, but more came back out.
        case paused(lastIn: Date?, isRecent: Bool)
        /// The deadline went by first.
        case overdue(reach: Date?, perMonth: Double?)
        /// `monthsEarly` is below zero when it was late, and nil without a deadline.
        case reached(on: Date, monthsEarly: Int?)
        /// No deadline, adding.
        case adding(reach: Date?, perMonth: Double)
        /// A monthly goal's month so far, and how the months before it went: `met` of the last `of`.
        case month(saved: Double, daysLeft: Int, met: Int, of: Int)
        case monthDone(saved: Double, streak: Int, met: Int, of: Int)
        case debt(payoff: Date, payment: Double, interest: Double)
        case paidOff(lastPayment: Date)
    }

    /// A monthly goal's month in the strip.
    struct Month: Identifiable {
        let start: Date
        let share: Double
        let isCurrent: Bool
        var id: Date { start }
    }

    let state: State
    let isDebt: Bool
    /// What a goal saves up to, or each month's amount; what a debt borrowed.
    let target: Double
    /// Still to save, or to pay off.
    let remaining: Double
    let deadline: Date?
    /// How far along it is, 0 to 1.
    let share: Double
    /// Where it gets to by the deadline at this pace, 0 to 1, at least `share`.
    let projected: Double
    /// A debt's yearly rate, in percent.
    let yearlyRate: Double
    /// A monthly goal's last six months, this one last. Empty for anything else.
    let months: [Month]

    var isDone: Bool {
        switch state {
        case .reached, .monthDone, .paidOff: return true
        default: return false
        }
    }

    static func make(account: Account, converter mainConverter: CurrencyConverter, now: Date = .now) -> InsightsPace? {
        guard account.isGoal || account.isDebt, let context = account.managedObjectContext, !account.isGone else { return nil }

        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "%K == %@", #keyPath(Transaction.account), account),
            NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), now as CVarArg)
        ])
        request.sortDescriptors = [NSSortDescriptor(keyPath: \Transaction.date, ascending: true)]
        let transactions = (try? context.fetch(request)) ?? []
        // Everything about a goal or debt is in its own currency.
        let converter = account.ledgerConverter(from: mainConverter)
        // Signed: what goes in is above zero.
        let values = transactions.map { [$0].total(using: converter, signed: true).value }

        return account.isDebt
            ? debt(account, transactions: transactions, converter: converter, now: now)
            : goal(account, transactions: transactions, values: values, converter: converter, now: now)
    }

    // MARK: Debts

    private static func debt(_ account: Account, transactions: [Transaction], converter: CurrencyConverter, now: Date) -> InsightsPace? {
        let debt = account.debtStatus(using: converter, now: now)
        guard debt.borrowed > 0 else { return nil }

        let state: State
        if debt.isPaidOff {
            guard let last = transactions.last(where: { $0.income })?.wrappedDate else { return nil }
            state = .paidOff(lastPayment: last)
        } else {
            guard debt.payment > 0, let projection = debt.projection else { return nil }
            state = .debt(payoff: projection.payoffDate(from: now), payment: debt.payment, interest: projection.interest)
        }

        return InsightsPace(state: state, isDebt: true, target: debt.borrowed, remaining: max(debt.owed, 0), deadline: nil, share: debt.paidShare, projected: debt.paidShare, yearlyRate: debt.yearlyRate, months: [])
    }

    // MARK: Goals

    private static func goal(_ account: Account, transactions: [Transaction], values: [Double], converter: CurrencyConverter, now: Date) -> InsightsPace? {
        let progress = account.goalProgress(using: converter, now: now)
        guard progress.hasTarget else { return nil }

        let calendar = Calendar.current
        let thisMonth = calendar.monthStart(of: now)

        // What went in less what came out, by month.
        var nets: [Date: Double] = [:]
        for (transaction, value) in zip(transactions, values) {
            nets[calendar.monthStart(of: transaction.wrappedDate), default: 0] += value
        }

        if progress.repeatsMonthly {
            return monthly(account, progress: progress, nets: nets, firstDate: transactions.first?.wrappedDate, now: now)
        }

        let target = progress.target
        let remaining = progress.remaining
        let deadline = progress.deadline
        let pace = Self.pace(transactions: transactions, values: values, nets: nets, converter: converter, now: now)

        func result(_ state: State, projected: Double? = nil) -> InsightsPace {
            InsightsPace(state: state, isDebt: false, target: target, remaining: remaining, deadline: deadline, share: progress.share, projected: max(projected ?? progress.share, progress.share), yearlyRate: 0, months: [])
        }

        if progress.isReached {
            // The last time it went from short of the target to the target.
            var running = account.startingBalance
            var reachedOn: Date?
            for (transaction, value) in zip(transactions, values) {
                let before = running
                running += value
                if running < target - 0.005 {
                    reachedOn = nil
                } else if before < target - 0.005 {
                    reachedOn = transaction.wrappedDate
                }
            }

            guard let on = reachedOn ?? account.dateCreated else { return nil }
            return result(.reached(on: on, monthsEarly: deadline.map { monthsEarly(on, deadline: $0, calendar: calendar) }))
        }

        let projection = pace.map { project(remaining: remaining, schedule: $0, deadline: deadline, calendar: calendar, now: now) }
        let projected = projection.map { min(1, max(0, progress.saved + $0.byDeadline) / target) }
        if progress.isOverdue {
            return result(.overdue(reach: projection?.reach, perMonth: pace?.monthly))
        }

        guard let pace, let projection else {
            if progress.saved < 0.005 {
                // What each month from this one to the deadline would take.
                let months = deadline.map { Self.monthEnds(from: thisMonth, before: $0, calendar: calendar) } ?? 0
                return result(.notStarted(needed: months > 0 ? remaining / Double(months) : nil))
            }

            // When money last went in, and whether that was in the months the pace looks at.
            let lastIn = transactions.indices.last { values[$0] > 0.005 }.map { transactions[$0].wrappedDate }
            let window = calendar.date(byAdding: .month, value: -3, to: thisMonth) ?? thisMonth
            return result(.paused(lastIn: lastIn, isRecent: lastIn.map { $0 >= window } ?? false))
        }

        guard let deadline else {
            return result(.adding(reach: projection.reach, perMonth: pace.monthly), projected: progress.share)
        }

        if let reach = projection.reach, reach < endOfDay(deadline, calendar: calendar) {
            return result(.onTrack(reach: reach, perMonth: pace.monthly, monthsEarly: calendar.months(from: reach, to: deadline)), projected: projected)
        }

        let late = projection.reach.map { max(1, calendar.months(from: deadline, to: $0)) } ?? 0
        return result(.behind(reach: projection.reach, perMonth: pace.monthly, monthsLate: late), projected: projected)
    }

    private static func monthly(_ account: Account, progress: GoalProgress, nets: [Date: Double], firstDate: Date?, now: Date) -> InsightsPace {
        let calendar = Calendar.current
        let thisMonth = calendar.monthStart(of: now)
        let target = progress.target
        let first = calendar.monthStart(of: min(firstDate ?? now, account.dateCreated ?? now))
        let met: (Date) -> Bool = { (nets[$0] ?? 0) >= target - 0.005 }

        // Up to six months, this one last, from the first month anything went in.
        let earliest = max(first, calendar.date(byAdding: .month, value: -5, to: thisMonth) ?? thisMonth)
        var months: [Month] = []
        var month = earliest
        while month <= thisMonth {
            let isCurrent = month == thisMonth
            let saved = isCurrent ? progress.savedThisMonth : nets[month] ?? 0
            months.append(Month(start: month, share: min(max(saved / target, 0), 1), isCurrent: isCurrent))
            guard let next = calendar.date(byAdding: .month, value: 1, to: month) else { break }
            month = next
        }

        let before = months.dropLast().map(\.start)
        let metBefore = before.filter(met).count

        let state: State
        if progress.isReached {
            // Months in a row, this one included, as far back as anything went in.
            var streak = 1
            var month = calendar.date(byAdding: .month, value: -1, to: thisMonth)
            while let current = month, current >= first, met(current) {
                streak += 1
                month = calendar.date(byAdding: .month, value: -1, to: current)
            }
            state = .monthDone(saved: progress.savedThisMonth, streak: streak, met: metBefore, of: before.count)
        } else {
            let nextMonth = calendar.date(byAdding: .month, value: 1, to: thisMonth) ?? now
            let daysLeft = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: nextMonth).day ?? 1
            state = .month(saved: max(progress.savedThisMonth, 0), daysLeft: max(1, daysLeft), met: metBefore, of: before.count)
        }

        return InsightsPace(state: state, isDebt: false, target: target, remaining: progress.remaining, deadline: nil, share: progress.share, projected: progress.share, yearlyRate: 0, months: months)
    }

    // MARK: Projecting

    /// What goes in from here on: a repeating transfer's, or the last few months' average at the end of each month.
    struct Schedule {
        let first: Date
        /// Each time.
        let amount: Double
        /// Each month on average.
        let monthly: Double
        let next: (Date) -> Date?
    }

    /// The goal's own repeating transfer in if it has one, else what went in less what came out over the last three
    /// months, and this one if anything has gone in yet. Nil when that's nothing.
    private static func pace(transactions: [Transaction], values: [Double], nets: [Date: Double], converter: CurrencyConverter, now: Date) -> Schedule? {
        let calendar = Calendar.current

        if let leg = transactions.last(where: { $0.income && $0.isTransfer && (1 ... 3).contains($0.recurringType) }) {
            let charge = InsightsRecurringCharge(transaction: leg, next: leg.wrappedDate > now ? leg.wrappedDate : leg.nextTransactionDate, converter: converter)
            if let amount = charge.amount, amount > 0.005, charge.monthly > 0.005 {
                return Schedule(first: charge.next, amount: amount, monthly: charge.monthly) { leg.recurrenceDate(after: $0) }
            }
        }

        guard let firstDate = transactions.first?.wrappedDate else { return nil }

        let thisMonth = calendar.monthStart(of: now)
        let window = calendar.date(byAdding: .month, value: -3, to: thisMonth) ?? thisMonth
        let from = max(window, calendar.monthStart(of: firstDate))
        let countsThisMonth = (nets[thisMonth] ?? 0) > 0.005
        let months = calendar.months(from: from, to: thisMonth) + (countsThisMonth ? 1 : 0)
        guard months > 0 else { return nil }

        let total = zip(transactions, values).reduce(0.0) { total, pair in
            let date = pair.0.wrappedDate
            return date >= from && (countsThisMonth || date < thisMonth) ? total + pair.1 : total
        }
        let monthly = total / Double(months)
        guard monthly > 0.005 else { return nil }

        // The end of this month if nothing's gone in yet, else of the next.
        let start = countsThisMonth ? calendar.date(byAdding: .month, value: 1, to: thisMonth) ?? thisMonth : thisMonth
        return Schedule(first: Self.monthEnd(start, calendar: calendar), amount: monthly, monthly: monthly) { date in
            calendar.date(byAdding: .month, value: 1, to: calendar.monthStart(of: date)).map { Self.monthEnd($0, calendar: calendar) }
        }
    }

    struct Projection {
        /// When the last of what's needed goes in, or nil when that's over 50 years away.
        let reach: Date?
        /// What goes in up to the end of the deadline's day.
        let byDeadline: Double
    }

    private static func project(remaining: Double, schedule: Schedule, deadline: Date?, calendar: Calendar, now: Date) -> Projection {
        let deadlineEnd = deadline.map { endOfDay($0, calendar: calendar) }
        let limit = calendar.date(byAdding: .year, value: 50, to: now) ?? now
        var date = schedule.first
        var total = 0.0
        var reach: Date?
        var byDeadline = 0.0

        while date < limit {
            if let deadlineEnd, date < deadlineEnd {
                byDeadline += schedule.amount
            }

            total += schedule.amount
            if reach == nil, total >= remaining - 0.005 {
                reach = date
            }

            if reach != nil, deadlineEnd.map({ date >= $0 }) ?? true {
                break
            }

            guard let next = schedule.next(date), next > date else { break }
            date = next
        }

        return Projection(reach: reach, byDeadline: byDeadline)
    }

    /// Calendar months from `date` to the deadline's: below zero when it's after it, and then a month late at least.
    private static func monthsEarly(_ date: Date, deadline: Date, calendar: Calendar) -> Int {
        date < endOfDay(deadline, calendar: calendar) ? calendar.months(from: date, to: deadline) : -max(1, calendar.months(from: deadline, to: date))
    }

    /// How many month ends from `start`'s month fall before the end of the deadline's day.
    private static func monthEnds(from start: Date, before deadline: Date, calendar: Calendar) -> Int {
        let end = endOfDay(deadline, calendar: calendar)
        var count = 0
        var month = start
        while monthEnd(month, calendar: calendar) < end, count < 1200 {
            count += 1
            guard let next = calendar.date(byAdding: .month, value: 1, to: month) else { break }
            month = next
        }
        return count
    }

    private static func monthEnd(_ month: Date, calendar: Calendar) -> Date {
        let start = calendar.monthStart(of: month)
        return (calendar.date(byAdding: .month, value: 1, to: start) ?? start).addingTimeInterval(-1)
    }

    private static func endOfDay(_ date: Date, calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
    }
}

private extension Calendar {
    func monthStart(of date: Date) -> Date {
        dateInterval(of: .month, for: date)?.start ?? date
    }

    /// Calendar months between the two dates' months.
    func months(from start: Date, to end: Date) -> Int {
        dateComponents([.month], from: monthStart(of: start), to: monthStart(of: end)).month ?? 0
    }
}

/// What the Pace card says, in the goal's or debt's own currency.
struct InsightsPaceWords {
    let pace: InsightsPace
    /// An amount rounded to a whole number, with its currency.
    let money: (Double) -> String

    /// Rounded down, so it doesn't say 100% before it's done.
    static func percent(_ share: Double) -> Int {
        Int((min(max(share, 0), 1) * 100).rounded(.down))
    }

    /// When it gets there, or what's left when nobody can say.
    var headline: String {
        let remaining = money(pace.remaining)
        switch pace.state {
        case let .onTrack(reach, _, _):
            return Self.month(reach)
        case let .behind(reach, _, _), let .overdue(reach, _), let .adding(reach, _):
            return reach.map { Self.month($0) } ?? String(localized: "\(remaining) left")
        case let .notStarted(needed):
            return needed.map { String(localized: "≈ \(money($0)) a month") } ?? String(localized: "\(remaining) left")
        case .paused:
            return String(localized: "\(remaining) left")
        case let .reached(on, _):
            return Self.month(on)
        case let .month(saved, _, _, _), let .monthDone(saved, _, _, _):
            return money(saved) + " / " + money(pace.target)
        case let .debt(payoff, _, _):
            return Self.month(payoff)
        case let .paidOff(last):
            return Self.month(last)
        }
    }

    static func month(_ date: Date) -> String {
        date.formatted(.dateTime.month(.wide).year())
    }

    /// "29 Apr", with the year when it isn't this one: a deadline a year away would read as today.
    static func day(_ date: Date, now: Date = .now) -> String {
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return date.formatted(Calendar.current.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year())
    }

    // MARK: Detail

    /// One short line under the headline: the rate behind it, or how it got there. Nil where the headline, the
    /// pill and the caption already say it all.
    var detail: String? {
        func rate(_ amount: Double) -> String {
            String(localized: "≈ \(money(amount)) a month")
        }

        // Foundation inflects month durations in the user's language.
        func timing(_ monthsEarly: Int) -> String {
            guard monthsEarly != 0 else { return String(localized: "On time") }
            let duration = DateComponentsFormatter()
            duration.unitsStyle = .full
            let months = duration.string(from: DateComponents(month: abs(monthsEarly))) ?? "\(abs(monthsEarly))"
            return monthsEarly > 0 ? String(localized: "\(months) early") : String(localized: "\(months) late")
        }

        switch pace.state {
        case let .onTrack(_, perMonth, early):
            return rate(perMonth) + " · " + timing(early)
        case let .behind(reach, perMonth, late):
            return reach == nil ? rate(perMonth) : rate(perMonth) + " · " + timing(-late)
        case let .notStarted(needed):
            return needed == nil ? nil : String(localized: "Needed to make it in time.")
        case let .paused(lastIn, isRecent):
            if isRecent { return String(localized: "More came out than went in lately.") }
            return lastIn.map { String(localized: "Last contribution: \(Self.day($0))") } ?? String(localized: "No recent contributions.")
        case let .overdue(reach, perMonth):
            guard reach != nil, let perMonth else { return nil }
            return rate(perMonth)
        case let .reached(_, early):
            return early.map(timing)
        case let .adding(_, perMonth):
            return rate(perMonth)
        case let .month(_, _, met, of):
            return Self.history(met: met, of: of)
        case let .monthDone(_, streak, met, of):
            if streak > 1 {
                return String(localized: "Consecutive months: \(streak)")
            }
            return of == 0 ? nil : Self.history(met: met + 1, of: of + 1)
        case let .debt(_, payment, interest):
            guard interest >= 0.5 else { return rate(payment) }
            return rate(payment) + " · " + String(localized: "Interest") + " " + money(interest)
        case .paidOff:
            return nil
        }
    }

    static func history(met: Int, of: Int) -> String? {
        guard of > 0 else { return nil }
        return String(localized: "Months on target: \(met)/\(of)")
    }

    // MARK: Caption

    var progressText: String {
        let share = pace.isDone ? 100 : Self.percent(pace.share)
        let percent = (Double(share) / 100).formatted(.percent)
        return pace.isDebt ? String(localized: "\(percent) paid off") : String(localized: "\(percent) saved")
    }

    var targetText: String {
        let amount = money(pace.target)
        if pace.isDebt { return String(localized: "\(amount) borrowed") }
        return pace.deadline.map { String(localized: "of \(amount) by \(Self.day($0))") } ?? amount
    }
}
