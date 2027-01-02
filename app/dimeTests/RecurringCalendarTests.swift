//
//  RecurringCalendarTests.swift
//  dimeTests
//
//  Insights' recurring calendar: how each period is drawn, which days its charges fall on, and what's left of them.
//

@testable import dime
import XCTest

final class RecurringCalendarTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        // Has daylight saving, so a day isn't always 24 hours.
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.firstWeekday = 2
        return calendar
    }()

    private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func payment(_ name: String, _ date: Date, _ amount: Double?, isPaid: Bool = false) -> RecurringPayment {
        RecurringPayment(id: "\(name)-\(date)", object: nil, name: name, emoji: "🏠", colour: "#FFFFFF", date: date, amount: amount, cadence: "", isPaid: isPaid)
    }

    private func make(_ kind: RecurringCalendar.Kind, _ start: Date, _ end: Date, _ payments: [RecurringPayment] = [], upcoming: [RecurringPayment] = [],
                          startDay: Int = 1, now: Date? = nil) -> RecurringCalendar {
        RecurringCalendar(kind: kind, interval: DateInterval(start: start, end: end), payments: payments, upcoming: upcoming, monthStartDay: startDay,
                          now: now ?? day(2026, 12, 9, hour: 14), calendar: calendar)
    }

    private func layout(_ kind: RecurringCalendar.Kind, _ start: Date, _ end: Date) -> RecurringCalendar.Layout {
        .of(kind, DateInterval(start: start, end: end), calendar: calendar)
    }

    // MARK: Layouts

    func testEachPeriodHasItsLayout() {
        XCTAssertEqual(layout(.day, day(2026, 12, 9), day(2026, 12, 10)), .list)
        XCTAssertEqual(layout(.week, day(2026, 12, 7), day(2026, 12, 14)), .week)
        XCTAssertEqual(layout(.month, day(2026, 12, 1), day(2027, 1, 1)), .days)
        XCTAssertEqual(layout(.quarter, day(2026, 10, 1), day(2027, 1, 1)), .months)
        XCTAssertEqual(layout(.year, day(2026, 1, 1), day(2027, 1, 1)), .months)
    }

    func testCustomDatesGoByTheirLength() {
        let start = day(2026, 1, 15)
        func custom(_ days: Int) -> RecurringCalendar.Layout {
            layout(.custom, start, calendar.date(byAdding: .day, value: days, to: start)!)
        }
        XCTAssertEqual(custom(1), .week)
        XCTAssertEqual(custom(7), .week)
        XCTAssertEqual(custom(8), .days)
        XCTAssertEqual(custom(31), .days)
        XCTAssertEqual(custom(32), .months)
        XCTAssertEqual(custom(365), .months)
        XCTAssertEqual(custom(366), .years)
    }

    // MARK: Days

    func testDaysSitUnderTheirWeekday() throws {
        // 1 December 2026 is a Tuesday, and weeks start on Monday.
        let section = try XCTUnwrap(make(.month, day(2026, 12, 1), day(2027, 1, 1)).sections.first)
        XCTAssertEqual(section.leading, 1)
        XCTAssertEqual(section.days.count, 31)
        XCTAssertEqual(section.weeks.count, 5)
        XCTAssertTrue(section.weeks.allSatisfy { $0.count == 7 })
        XCTAssertNil(section.weeks[0][0])
        XCTAssertEqual(section.weeks[0][1]?.date, day(2026, 12, 1))
    }

    func testEveryDayIsThereOnceAcrossTheClocksChanging() throws {
        for (start, end, count) in [(day(2026, 3, 1), day(2026, 4, 1), 31), (day(2026, 11, 1), day(2026, 12, 1), 30)] {
            let days = try XCTUnwrap(make(.month, start, end).sections.first).days
            XCTAssertEqual(days.count, count)
            XCTAssertEqual(days.map { calendar.component(.day, from: $0.date) }, Array(1 ... count))
        }
    }

    func testTheLargestGivesADayItsColourAndTheDayAddsUp() throws {
        let month = make(.month, day(2026, 12, 1), day(2027, 1, 1), [
            payment("Music", day(2026, 12, 15, hour: 8), 11), payment("Gym", day(2026, 12, 15, hour: 20), 30), payment("Unknown rate", day(2026, 12, 15), nil)
        ])
        let fifteenth = try XCTUnwrap(month.day(day(2026, 12, 15)))
        XCTAssertEqual(fifteenth.payments.map(\.name), ["Gym", "Music", "Unknown rate"])
        XCTAssertEqual(fifteenth.total, 41)
        XCTAssertTrue(fifteenth.hasAmount)
        XCTAssertNil(month.day(day(2027, 1, 15)))
    }

    func testAMonthThatStartsLateRunsAcrossTwoAndIsNamedAfterTheSecond() throws {
        let section = try XCTUnwrap(make(.month, day(2026, 11, 25), day(2026, 12, 25), startDay: 25).sections.first)
        XCTAssertEqual(section.days.count, 30)
        XCTAssertEqual(section.name, day(2026, 12, 1))
        XCTAssertEqual(RecurringCalendar.monthStart(named: day(2026, 12, 1), startDay: 25, calendar: calendar), day(2026, 11, 25))
        XCTAssertEqual(RecurringCalendar.monthStart(named: day(2026, 12, 1), startDay: 10, calendar: calendar), day(2026, 12, 10))
        XCTAssertEqual(RecurringCalendar.monthStart(named: day(2027, 3, 1), startDay: 31, calendar: calendar), day(2027, 2, 28))
    }

    // MARK: Months and years

    func testAYearsMonthsAddUpToTheYear() {
        let payments = (1 ... 12).map { payment("Rent \($0)", day(2026, $0, 28), 100) }
        for startDay in [1, 10, 25, 31] {
            let year = make(.year, day(2026, 1, 1), day(2027, 1, 1), payments, startDay: startDay)
            XCTAssertEqual(year.sections.count, 12)
            XCTAssertEqual(year.sections.reduce(0) { $0 + $1.total }, 1_200, accuracy: 0.001)
            XCTAssertEqual(year.sections.flatMap(\.days).count, 365)
            XCTAssertEqual(year.sections.map(\.name), (1 ... 12).map { day(2026, $0, 1) })
        }
    }

    func testAQuarterHasItsThreeMonths() {
        let quarter = make(.quarter, day(2026, 10, 1), day(2027, 1, 1), [payment("Rent", day(2026, 11, 1), 900)])
        XCTAssertEqual(quarter.sections.map(\.total), [0, 900, 0])
    }

    func testDaysOutsideThePickedDatesAreBlank() {
        let custom = make(.custom, day(2026, 10, 20), day(2026, 12, 10), [
            payment("Before", day(2026, 10, 19), 1), payment("First", day(2026, 10, 20), 10), payment("Last", day(2026, 12, 9), 20), payment("After", day(2026, 12, 10), 2)
        ])
        XCTAssertEqual(custom.layout, .months)
        XCTAssertEqual(custom.sections.map(\.total), [10, 0, 20])
        XCTAssertEqual(custom.sections[0].days.filter { !$0.isOutside }.first?.date, day(2026, 10, 20))
        XCTAssertEqual(custom.sections[2].days.filter { !$0.isOutside }.last?.date, day(2026, 12, 9))
        XCTAssertEqual(custom.payments.count, 2)
    }

    func testLongCustomDatesHaveATotalForEachYear() {
        let long = make(.custom, day(2024, 6, 1), day(2026, 12, 10), [
            payment("A", day(2024, 7, 1), 1), payment("B", day(2025, 1, 1), 2), payment("C", day(2026, 12, 9), 4)
        ])
        XCTAssertEqual(long.layout, .years)
        XCTAssertEqual(long.sections.map(\.total), [1, 2, 4])
        XCTAssertEqual(long.sections.map(\.name), [day(2024, 1, 1), day(2025, 1, 1), day(2026, 1, 1)])
    }

    // MARK: Total

    func testTheTotalHoldsWhatsPaidAndWhatsDue() {
        let month = make(.month, day(2026, 12, 1), day(2027, 1, 1), [
            payment("Rent", day(2026, 12, 1), 900, isPaid: true), payment("Phone", day(2026, 12, 9), 25), payment("Internet", day(2026, 12, 12), 60)
        ], upcoming: [payment("Rent", day(2027, 1, 1), 900)])
        XCTAssertEqual(month.paid, 900)
        XCTAssertEqual(month.total, 985)
        XCTAssertEqual(month.due.map(\.name), ["Phone", "Internet"])
    }

    func testOnlyAMonthWithoutRatesHasNoAmount() {
        let quarter = make(.quarter, day(2026, 10, 1), day(2027, 1, 1), [payment("Rent", day(2026, 11, 1), 900), payment("Abroad", day(2026, 12, 1), nil)])
        XCTAssertEqual(quarter.sections.map(\.lacksAmount), [false, false, true])
        XCTAssertEqual(quarter.sections.map(\.total), [0, 900, 0])
    }

    func testWhatsPaidIsListedFromTheLatestDayAndTheLargestFirst() {
        let month = make(.month, day(2026, 12, 1), day(2027, 1, 1), [
            payment("Rent", day(2026, 12, 1, hour: 12), 900, isPaid: true), payment("Cloud", day(2026, 12, 5, hour: 12), 3, isPaid: true),
            payment("Gym", day(2026, 12, 5, hour: 12), 30, isPaid: true), payment("Phone", day(2026, 12, 12, hour: 12), 25)
        ])
        XCTAssertEqual(month.paidPayments.map(\.name), ["Gym", "Cloud", "Rent"])
    }

    // MARK: Day numbers

    func testAWeekAcrossTwoMonthsHasPlainNumbers() {
        let week = make(.week, day(2026, 12, 27), day(2027, 1, 3), [])
        XCTAssertEqual(week.sections[0].days.map { self.calendar.component(.day, from: $0.date) }, [27, 28, 29, 30, 31, 1, 2])
        XCTAssertTrue(week.sections[0].days.allSatisfy { Int($0.number) != nil })
    }

    // MARK: Schedules

    private func dates(from first: Date?, before end: Date, type: Int, every: Int = 1, monthDay: Int = 1, until last: Date? = nil) -> [Date] {
        RecurringCalendar.dates(from: first, before: end) { date in
            guard let next = Recurrence.date(after: date, type: type, every: every, monthDay: monthDay, calendar: self.calendar) else { return nil }
            if let last, next > last { return nil }
            return next
        }
    }

    func testMonthlyFromThe31stGoesBackToThe31st() {
        XCTAssertEqual(dates(from: day(2027, 1, 31), before: day(2027, 5, 1), type: 3, monthDay: 31), [day(2027, 1, 31), day(2027, 2, 28), day(2027, 3, 31), day(2027, 4, 30)])
    }

    func testARepeatStopsAtItsEndDateAndAtThePeriods() {
        XCTAssertEqual(dates(from: day(2026, 12, 4), before: day(2027, 1, 1), type: 2, until: day(2026, 12, 20)), [day(2026, 12, 4), day(2026, 12, 11), day(2026, 12, 18)])
        XCTAssertEqual(dates(from: day(2026, 12, 4), before: day(2026, 12, 11), type: 2), [day(2026, 12, 4)])
        XCTAssertEqual(dates(from: nil, before: day(2027, 1, 1), type: 2), [])
        // Doesn't repeat, so it's there once and never loops.
        XCTAssertEqual(dates(from: day(2026, 12, 4), before: day(2027, 1, 1), type: 0), [day(2026, 12, 4)])
    }

    func testDaysKeepTheirPaymentsAfterASkippedMidnight() throws {
        var santiago = Calendar(identifier: .gregorian)
        santiago.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Santiago"))
        func noon(_ day: Int) throws -> Date { try XCTUnwrap(santiago.date(from: DateComponents(year: 2026, month: 9, day: day, hour: 12))) }
        // Clocks went from midnight to 1 am on 6 September 2026.
        let interval = try XCTUnwrap(santiago.dateInterval(of: .month, for: noon(1)))
        let result = RecurringCalendar(kind: .month, interval: interval, payments: [payment("Rent", try noon(10), 100)], now: try noon(20), calendar: santiago)

        let days = try XCTUnwrap(result.sections.first).days
        XCTAssertEqual(days.count, 30)
        XCTAssertEqual(days.map(\.date), days.map { santiago.startOfDay(for: $0.date) })
        XCTAssertEqual(result.day(santiago.startOfDay(for: try noon(10)))?.total, 100)
        XCTAssertEqual(days.first(where: \.isToday)?.date, santiago.startOfDay(for: try noon(20)))
        XCTAssertEqual(result.sections.first?.total, 100)
    }

    // MARK: From the records

    func testLoggedPaymentsAndTheScheduleMeetWithoutOverlapping() throws {
        let data = DataController.shared
        let context = data.container.viewContext
        let note = "Calendar \(UUID().uuidString)"
        let today = Calendar.current.startOfDay(for: .now)
        func shifted(_ days: Int) throws -> Date { try XCTUnwrap(Calendar.current.date(byAdding: .day, value: days, to: today)) }
        var added: [Transaction] = []
        defer {
            added.forEach(context.delete)
            try? context.save()
        }

        // Weekly, last logged three days ago and once more before that, with an end after two more payments.
        for days in [-10, -3] {
            let transaction = data.insertTransaction(note: note, category: nil, income: false, amount: 5, currencyCode: nil, date: try shifted(days))
            transaction.onceRecurring = true
            added.append(transaction)
        }
        added[1].recurringType = 2
        added[1].recurringCoefficient = 1
        added[1].recurrenceEnd = Recurrence.end(on: try shifted(11))
        // An ordinary one of the same name isn't a repeat.
        added.append(data.insertTransaction(note: note, category: nil, income: false, amount: 5, currencyCode: nil, date: try shifted(-2)))
        try context.save()

        let interval = DateInterval(start: try shifted(-15), end: try shifted(40))
        let result = RecurringCalendar.make(data, kind: .custom, interval: interval) { $0.wrappedNote == note }
        let days = result.payments.map { Calendar.current.dateComponents([.day], from: today, to: $0.date).day }
        XCTAssertEqual(days, [-10, -3, 4, 11])
        XCTAssertEqual(result.payments.map(\.isPaid), [true, true, false, false])
        XCTAssertEqual(result.upcoming.map(\.date), [try shifted(4)])
    }

    func testEveryAccountIgnoresTheAccountInsightsIsNarrowedTo() throws {
        let data = DataController.shared
        let context = data.container.viewContext
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
        let before = defaults.object(forKey: InsightsAccountFilter.key)
        let note = "Widget \(UUID().uuidString)"
        let today = Calendar.current.startOfDay(for: .now)
        func shifted(_ days: Int) throws -> Date { try XCTUnwrap(Calendar.current.date(byAdding: .day, value: days, to: today)) }

        let account = Account(context: context)
        account.id = UUID()
        account.name = note
        let charge = data.insertTransaction(note: note, category: nil, income: false, amount: 5, currencyCode: nil, account: account, date: try shifted(-3))
        charge.onceRecurring = true
        charge.recurringType = 2
        charge.recurringCoefficient = 1
        try context.save()
        defaults.set(MainAccount.key, forKey: InsightsAccountFilter.key)
        defer {
            defaults.set(before, forKey: InsightsAccountFilter.key)
            context.delete(charge)
            context.delete(account)
            try? context.save()
        }

        let interval = DateInterval(start: try shifted(-5), end: try shifted(6))
        let narrowed = RecurringCalendar.make(data, kind: .custom, interval: interval) { $0.wrappedNote == note }
        XCTAssertTrue(narrowed.payments.isEmpty)

        let all = RecurringCalendar.make(data, kind: .custom, interval: interval, everyAccount: true) { $0.wrappedNote == note }
        XCTAssertEqual(all.payments.map(\.isPaid), [true, false])
        XCTAssertEqual(all.upcoming.map(\.date), [try shifted(4)])

        // Narrowed to an account in another currency, one no rate is known for, a year still adds up in the main one.
        account.currencyCode = "XTS"
        try context.save()
        defaults.set(account.key, forKey: InsightsAccountFilter.key)
        let abroad = RecurringCalendar.make(data, kind: .custom, interval: interval, everyAccount: true) { $0.wrappedNote == note }
        XCTAssertEqual(abroad.yearly, 5 * 30.4375 / 7 * 12, accuracy: 0.001)
        XCTAssertEqual(abroad.upcoming.first?.amount, 5)
    }
}

// The calendar of actual transactions uses the recurring calendar's layout, but not its schedule.
final class ActivityCalendarEntriesTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.firstWeekday = 2
        return calendar
    }()

    private struct Entry: Equatable {
        let name: String
        let date: Date
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func entries(expenses: [Entry] = [], income: [Entry] = [], start: Date, end: Date) -> ActivityCalendarEntries<Entry> {
        ActivityCalendarEntries(expenses: expenses, income: income, interval: DateInterval(start: start, end: end),
                                calendar: calendar, date: \.date)
    }

    func testExpensesAndIncomeRemainSeparateOnTheSameDay() {
        let morning = Entry(name: "Coffee", date: date(2026, 12, 8, hour: 9))
        let evening = Entry(name: "Groceries", date: date(2026, 12, 8, hour: 19))
        let salary = Entry(name: "Salary", date: date(2026, 12, 8, hour: 12))
        let refund = Entry(name: "Refund", date: date(2026, 12, 9, hour: 10))
        let month = entries(expenses: [refund, evening, morning], income: [salary],
                            start: date(2026, 12, 1), end: date(2027, 1, 1))

        XCTAssertEqual(month.day(morning.date).expenses, [evening, morning])
        XCTAssertEqual(month.day(evening.date).income, [salary])
        XCTAssertEqual(month.day(refund.date).expenses, [refund])
        XCTAssertEqual(month.month.expenses, [refund, evening, morning])
        XCTAssertEqual(month.month.income, [salary])
    }

    func testPeriodIncludesItsStartButNotTheNextPeriod() {
        // A custom start of month on the 25th, spanning two calendar months and a year boundary.
        let start = date(2026, 12, 25)
        let end = date(2027, 1, 25)
        let before = Entry(name: "Before", date: date(2026, 12, 24, hour: 23))
        let atStart = Entry(name: "First", date: start)
        let beforeEnd = Entry(name: "Last", date: date(2027, 1, 24, hour: 23))
        let atEnd = Entry(name: "Next", date: end)
        let month = entries(expenses: [before, atStart, beforeEnd, atEnd], income: [before, atEnd], start: start, end: end)

        XCTAssertEqual(month.month.expenses, [atStart, beforeEnd])
        XCTAssertTrue(month.month.income.isEmpty)
        XCTAssertTrue(month.day(before.date).isEmpty)
        XCTAssertTrue(month.day(end).isEmpty)
    }

    func testGroupingUsesLocalCalendarAcrossDaylightSaving() {
        let late = Entry(name: "Late", date: date(2026, 3, 8, hour: 23))
        let early = Entry(name: "Early", date: date(2026, 3, 8, hour: 1))
        let next = Entry(name: "Next", date: date(2026, 3, 9))
        let month = entries(expenses: [late, early, next], start: date(2026, 3, 1), end: date(2026, 4, 1))

        XCTAssertEqual(month.day(early.date).expenses, [late, early])
        XCTAssertEqual(month.day(next.date).expenses, [next])
    }

    func testEmptyAndLeapDay() {
        let leap = Entry(name: "Leap day", date: date(2028, 2, 29, hour: 20))
        let start = date(2028, 2, 1)
        let end = date(2028, 3, 1)
        XCTAssertTrue(entries(start: start, end: end).month.isEmpty)
        let month = entries(income: [leap], start: start, end: end)
        XCTAssertTrue(month.day(date(2028, 2, 28)).isEmpty)
        XCTAssertEqual(month.day(leap.date).income, [leap])
        XCTAssertTrue(month.month.expenses.isEmpty)
    }
}
