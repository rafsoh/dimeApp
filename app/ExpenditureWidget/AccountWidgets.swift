//
//  AccountWidgets.swift
//  ExpenditureWidgetExtension
//
//  The account widgets, which follow the Insights tab's top cards:
//  - Account Balance: one everyday account's balance, or every account's together, with how much it moved this
//    week, month or year, and on the medium size Insights' Balance line.
//  - Net: income less spending across every account this week, month or year, with what went into goals and debts,
//    and on the medium size Insights' Net line.
//  Both lines are Insights' own chart, with its lead-in from the last period early in this one.
//  Goals and debts have their own widget (SavingsWidget), which shows progress towards a target instead.
//

import AppIntents
import CoreData
import SwiftUI
import WidgetKit

// MARK: - Options

@available(iOSApplicationExtension 17.0, *)
enum AccountWidgetPeriod: String, AppEnum {
    case week
    case month
    case year

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Period"
    static var caseDisplayRepresentations: [AccountWidgetPeriod: DisplayRepresentation] = [
        .week: "This Week",
        .month: "This Month",
        .year: "This Year"
    ]

    var kind: AccountWidgetSpan {
        switch self {
        case .week: return .week
        case .month: return .month
        case .year: return .year
        }
    }
}

/// An everyday account the balance widget can show, Main, or every account together.
@available(iOSApplicationExtension 17.0, *)
struct AccountWidgetEntity: AppEntity, Identifiable {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Account"
    static var defaultQuery = AccountWidgetQuery()

    /// "all", or an `AccountChoice.key`.
    let id: String
    let name: String
    let symbol: String

    static let allID = "all"

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: symbol))
    }
}

@available(iOSApplicationExtension 17.0, *)
struct AccountWidgetQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [AccountWidgetEntity] {
        let choices = Self.choices()
        return identifiers.compactMap { id in choices.first { $0.id == id } }
    }

    @MainActor
    func suggestedEntities() async throws -> [AccountWidgetEntity] {
        Self.choices()
    }

    @MainActor
    func defaultResult() async -> AccountWidgetEntity? {
        Self.choices().first
    }

    /// Every account together, Main, then the everyday accounts in their order. Goals and debts are left out: their
    /// widget shows them against their target.
    @MainActor
    static func choices() -> [AccountWidgetEntity] {
        let everyday = [AccountChoice.main] + DataController.shared.accounts(of: .everyday).map(AccountChoice.account)
        return [AccountWidgetEntity(id: AccountWidgetEntity.allID, name: String(localized: "All Accounts"), symbol: "square.stack.3d.up")]
            + everyday.map { AccountWidgetEntity(id: $0.key, name: $0.name, symbol: $0.symbol) }
    }
}

// MARK: - Periods

/// The week, month or year a widget counts, starting where the app's do: the week on the user's first weekday,
/// the month on their first day of the month.
enum AccountWidgetSpan: Equatable {
    case week
    case month
    case year

    private static var defaults: UserDefaults? {
        UserDefaults(suiteName: "group.com.rafaelsoh.dime")
    }

    /// Weeks as Insights counts them.
    private static var weekCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        let firstWeekday = defaults?.integer(forKey: "firstWeekday") ?? 0
        if (1 ... 7).contains(firstWeekday) {
            calendar.firstWeekday = firstWeekday
        }
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    private var component: Calendar.Component {
        switch self {
        case .week: return .weekOfYear
        case .month: return .month
        case .year: return .year
        }
    }

    func start(containing now: Date = .now) -> Date {
        switch self {
        case .week:
            let calendar = Self.weekCalendar
            return calendar.date(from: calendar.dateComponents([.weekOfYear, .yearForWeekOfYear], from: now)) ?? now
        case .month:
            return getStartOfMonth(startDay: Self.defaults?.integer(forKey: "firstDayOfMonth") ?? 1)
        case .year:
            return Calendar.current.date(from: Calendar.current.dateComponents([.year], from: now)) ?? now
        }
    }

    /// The last period's start, as Insights shifts a period back.
    func previousStart(before start: Date) -> Date {
        Calendar.current.date(byAdding: component, value: -1, to: start) ?? start
    }

    /// The period's short name over the line where it starts after a lead-in, as Insights names it: "W49", "Dec",
    /// "2026". A month that starts late in the calendar month is named after the month most of it falls in.
    func name(start: Date) -> String {
        switch self {
        case .week:
            return String(localized: "W\(Self.weekCalendar.component(.weekOfYear, from: start))")
        case .month:
            let formatter = DateFormatter()
            formatter.setLocalizedDateFormatFromTemplate("MMM")
            return formatter.string(from: Calendar.current.date(byAdding: .day, value: 15, to: start) ?? start)
        case .year:
            let formatter = DateFormatter()
            formatter.setLocalizedDateFormatFromTemplate("yyyy")
            return formatter.string(from: start)
        }
    }

    /// Each point's start after the first: a day for a week or month, a month for a year, as Insights' lines.
    func bucketStarts(from start: Date) -> [Date] {
        let calendar = Calendar.current
        switch self {
        case .week:
            return (0 ..< 7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        case .month:
            let end = calendar.date(byAdding: .month, value: 1, to: start) ?? start
            let days = max(calendar.dateComponents([.day], from: start, to: end).day ?? 30, 1)
            return (0 ..< days).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        case .year:
            return (0 ..< 12).compactMap { calendar.date(byAdding: .month, value: $0, to: start) }
        }
    }

    /// "this week", after an amount.
    var phrase: String {
        switch self {
        case .week: return String(localized: "this week")
        case .month: return String(localized: "this month")
        case .year: return String(localized: "this year")
        }
    }

    /// "This Week", as a title.
    var title: String {
        switch self {
        case .week: return String(localized: "This Week")
        case .month: return String(localized: "This Month")
        case .year: return String(localized: "This Year")
        }
    }
}

/// What `InsightsLineChart` draws: a line from where the period started to where it stands at the end of each day
/// (or month) so far, worked out as the Insights dashboard does, with the last period's line to lead in from early in
/// this one, or (Net only) to compare under it.
struct AccountWidgetLine {
    var lead: [Double] = []
    var start: String?
    var values: [Double] = []
    var previous: [Double] = []
    var slots = 2

    /// `initial`, then the running total at the end of each bucket that has started by `end`.
    static func running(_ moves: [(date: Date, amount: Double)], starts: [Date], from initial: Double, upTo end: Date) -> [Double] {
        var totals = Array(repeating: 0.0, count: starts.count)
        for move in moves {
            if let index = starts.lastIndex(where: { $0 <= move.date }) {
                totals[index] += move.amount
            }
        }

        var running = initial
        return [initial] + zip(starts, totals).filter { $0.0 <= end }.map { _, amount in
            running += amount
            return running
        }
    }

    /// Early in a period, before its middle, a line starts halfway through the last period, faded, so it isn't a
    /// stub at the left edge. As `InsightsDashboard.lead(from:current:)`, for the period in progress.
    static func lead(from previous: [Double], current: [Double], points: Int) -> [Double] {
        guard previous.count > 2, (current.count - 1) * 2 < points - 1 else { return [] }
        return Array(previous[((previous.count - 1) / 2)...])
    }

    /// Net's line: from zero, with the last period's under it, or before it shifted to end at zero, so the two join
    /// where this period starts rather than jumping from last period's total back to zero.
    static func net(current: [(date: Date, amount: Double)], previous: [(date: Date, amount: Double)], span: AccountWidgetSpan, start: Date, now: Date) -> AccountWidgetLine {
        let starts = span.bucketStarts(from: start)
        let points = starts.count + 1
        let values = running(current, starts: starts, from: 0, upTo: now)
        let last = running(previous, starts: span.bucketStarts(from: span.previousStart(before: start)), from: 0, upTo: .distantFuture)
        let previousLead = lead(from: last, current: values, points: points)
        let netLead = previousLead.map { $0 - (previousLead.last ?? 0) }

        return AccountWidgetLine(
            lead: netLead,
            start: span.name(start: start),
            values: values,
            previous: netLead.isEmpty ? last : [],
            slots: netLead.isEmpty ? max(points, last.count) : points
        )
    }

    /// A balance's line: from what it held when the period started, led in by the last period's.
    static func balance(current: [(date: Date, amount: Double)], previous: [(date: Date, amount: Double)], opening: Double, previousOpening: Double, span: AccountWidgetSpan, start: Date, now: Date) -> AccountWidgetLine {
        let starts = span.bucketStarts(from: start)
        let points = starts.count + 1
        let values = running(current, starts: starts, from: opening, upTo: now)
        let last = running(previous, starts: span.bucketStarts(from: span.previousStart(before: start)), from: previousOpening, upTo: .distantFuture)

        return AccountWidgetLine(lead: lead(from: last, current: values, points: points), start: span.name(start: start), values: values, previous: [], slots: points)
    }

    /// Mid-month sample lines for the widget gallery.
    static let placeholderBalance = AccountWidgetLine(
        values: [12_160, 12_160, 12_118, 12_100, 12_100, 11_980, 11_916, 14_016, 13_981, 13_981, 13_893, 13_881, 13_621, 13_573, 13_573, 13_543, 13_521, 12_480],
        slots: 32
    )

    static let placeholderNet = AccountWidgetLine(
        values: [0, 0, -42, -60, -60, -180, -244, 1_856, 1_821, 1_821, 1_733, 1_721, 1_461, 1_413, 3_513, 3_483, 3_461, 3_461, 1_330],
        previous: [0, -30, -80, -80, -150, 1_950, 1_900, 1_870, 1_820, 1_640, 1_600, 1_600, 1_560, 1_500, 3_600, 3_520, 3_480, 3_400, 3_360, 3_300, 1_700, 1_640, 1_600, 1_560, 1_500, 1_480, 1_430, 1_400, 1_380, 1_330, 1_300, 1_260],
        slots: 32
    )
}

// MARK: - Account Balance

@available(iOSApplicationExtension 17.0, *)
struct AccountBalanceWidget: Widget {
    static let kind = "AccountBalanceWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: AccountBalanceWidgetIntent.self, provider: AccountBalanceProvider()) { entry in
            AccountBalanceWidgetView(entry: entry)
        }
        .configurationDisplayName("Account Balance")
        .description("See what's in an account, or in all of them, and how it moved.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

@available(iOSApplicationExtension 17.0, *)
struct AccountBalanceWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Account Balance"
    static var description = IntentDescription("Choose an account and the period its change covers.")

    @Parameter(title: "Account")
    var account: AccountWidgetEntity?

    @Parameter(title: "Change Over", default: .month)
    var period: AccountWidgetPeriod
}

struct AccountBalanceItem {
    let name: String
    let symbol: String
    let balance: Double
    let change: Double
    let span: AccountWidgetSpan
    let line: AccountWidgetLine
    /// The `AccountChoice.key` shown, or nil for every account.
    let key: String?

    var url: URL? {
        URL(string: "dimeapp://insights?account=\(key ?? "")")
    }

    static let placeholder = AccountBalanceItem(
        name: String(localized: "All Accounts"), symbol: "square.stack.3d.up", balance: 12_480, change: 320, span: .month,
        line: .placeholderBalance, key: nil
    )
}

struct AccountBalanceEntry: TimelineEntry {
    let date: Date
    let item: AccountBalanceItem
}

@available(iOSApplicationExtension 17.0, *)
struct AccountBalanceProvider: AppIntentTimelineProvider {
    func placeholder(in _: Context) -> AccountBalanceEntry {
        AccountBalanceEntry(date: .now, item: .placeholder)
    }

    func snapshot(for configuration: AccountBalanceWidgetIntent, in _: Context) async -> AccountBalanceEntry {
        AccountBalanceEntry(date: .now, item: await item(for: configuration))
    }

    func timeline(for configuration: AccountBalanceWidgetIntent, in _: Context) async -> Timeline<AccountBalanceEntry> {
        let entry = AccountBalanceEntry(date: .now, item: await item(for: configuration))
        return Timeline(entries: [entry], policy: .after(DataController.nextWidgetRefresh()))
    }

    /// The chosen account, or every account until one is chosen, or when the chosen one was deleted.
    @MainActor
    private func item(for configuration: AccountBalanceWidgetIntent) -> AccountBalanceItem {
        let dataController = DataController.shared
        // The extension outlives a timeline; without this it showed the balance it first read (see the others).
        dataController.refreshRecordsForWidget()

        let everyday = dataController.accounts(of: .everyday)
        let choice: AccountChoice?
        if let key = configuration.account?.id, key != AccountWidgetEntity.allID {
            choice = key == MainAccount.key ? .main : everyday.first { $0.key == key }.map(AccountChoice.account)
        } else {
            choice = nil
        }

        let now = Date.now
        let span = configuration.period.kind
        let start = span.start(containing: now)
        let converter = dataController.currencyConverter

        // A balance is everything logged up to now, transfers included, as the Log's Balances count it.
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        var predicates = [NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), now as NSDate)]
        if let choice {
            predicates.append(choice.predicate)
        }
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        let transactions = dataController.results(for: request)

        var balance = transactions.total(using: converter, signed: true).value
        if let choice {
            balance += choice.account?.startingBalance ?? 0
        } else {
            balance += dataController.startingBalances(in: dataController.container.viewContext).values.reduce(0, +)
        }

        let signed = transactions.map { (date: $0.wrappedDate, amount: ($0.income ? 1 : -1) * converter.amountInBreakdown(of: $0.money)) }
        let previousStart = span.previousStart(before: start)
        let moved = signed.filter { $0.date >= start }
        let movedBefore = signed.filter { $0.date >= previousStart && $0.date < start }
        let opening = balance - moved.reduce(0) { $0 + $1.amount }
        let line = AccountWidgetLine.balance(
            current: moved, previous: movedBefore,
            opening: opening, previousOpening: opening - movedBefore.reduce(0) { $0 + $1.amount },
            span: span, start: start, now: now
        )

        return AccountBalanceItem(
            name: choice?.name ?? String(localized: "All Accounts"),
            symbol: choice?.symbol ?? "square.stack.3d.up",
            balance: balance,
            change: moved.reduce(0) { $0 + $1.amount },
            span: span,
            line: line,
            key: choice?.key
        )
    }
}

@available(iOSApplicationExtension 17.0, *)
struct AccountBalanceWidgetView: View {
    @Environment(\.widgetFamily) var widgetFamily
    let entry: AccountBalanceEntry
    let formatter = BudgetFormatter.current

    var item: AccountBalanceItem {
        entry.item
    }

    var body: some View {
        switch widgetFamily {
        case .accessoryInline:
            Text("\(item.name) · \(signedBalance)")
                .widgetURL(item.url)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label(item.name, systemImage: item.symbol)
                    .font(.app(size: 15, weight: .semibold))
                    .lineLimit(1)

                Text(signedBalance)
                    .font(.app(size: 20, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

                Text(changeText)
                    .font(.app(size: 14, weight: .regular))
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetURL(item.url)
            .accessoryWidgetBackground()
        case .systemMedium:
            HStack(spacing: 14) {
                summary
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

                AccountWidgetChart(line: item.line, includesZero: false)
            }
            .budgetWidgetBackground()
            .widgetURL(item.url)
        default:
            summary
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .budgetWidgetBackground()
                .widgetURL(item.url)
        }
    }

    /// Laid out like a goal's or budget's tile: the account, then its balance, then how it moved.
    var summary: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: item.symbol)
                    .font(.app(.subheadline, weight: .semibold))
                    .foregroundColor(Color.SubtitleText)

                Text(item.name)
                    .font(.app(.subheadline, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            BudgetAmountText(amount: item.balance, font: .app(.title, weight: .semibold), formatter: formatter, prefix: item.balance <= -0.005 ? "-" : "")

            HStack(spacing: 3) {
                if abs(item.change) >= 0.005 {
                    Image(systemName: item.change > 0 ? "arrow.up" : "arrow.down")
                        .font(.app(.caption, weight: .bold))
                }
                Text(changeText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .font(.app(.subheadline, weight: .medium))
            .foregroundColor(changeColour)
        }
    }

    var signedBalance: String {
        formatter.layout.string(formatter.number(item.balance), sign: item.balance <= -0.005 ? "-" : "")
    }

    /// "$320 this month", or "No change this month".
    var changeText: String {
        guard abs(item.change) >= 0.005 else {
            return String(localized: "No change \(item.span.phrase)")
        }
        return "\(formatter.money(item.change)) \(item.span.phrase)"
    }

    var changeColour: Color {
        if item.change >= 0.005 {
            return Color.IncomeGreen
        }
        if item.change <= -0.005 {
            return Color.AlertRed
        }
        return Color.SubtitleText
    }
}

// MARK: - Net

@available(iOSApplicationExtension 17.0, *)
struct NetWidget: Widget {
    static let kind = "NetWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: NetWidgetIntent.self, provider: NetProvider()) { entry in
            NetWidgetView(entry: entry)
        }
        .configurationDisplayName("Net")
        .description("See what you earned less what you spent, across every account.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

@available(iOSApplicationExtension 17.0, *)
struct NetWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Net"
    static var description = IntentDescription("Choose the period Net covers.")

    @Parameter(title: "Period", default: .month)
    var period: AccountWidgetPeriod
}

struct NetItem {
    let income: Double
    let spent: Double
    /// What moved from everyday accounts into goals and debts: saved, or paid off.
    let setAside: Double
    let span: AccountWidgetSpan
    let line: AccountWidgetLine
    /// Net is income less spending, so it means nothing with income tracking off.
    let incomeTracking: Bool

    var net: Double {
        income - spent
    }

    static let placeholder = NetItem(
        income: 4_200, spent: 2_870, setAside: 600, span: .month, line: .placeholderNet, incomeTracking: true
    )
}

struct NetEntry: TimelineEntry {
    let date: Date
    let item: NetItem
}

@available(iOSApplicationExtension 17.0, *)
struct NetProvider: AppIntentTimelineProvider {
    func placeholder(in _: Context) -> NetEntry {
        NetEntry(date: .now, item: .placeholder)
    }

    func snapshot(for configuration: NetWidgetIntent, in _: Context) async -> NetEntry {
        NetEntry(date: .now, item: await item(for: configuration))
    }

    func timeline(for configuration: NetWidgetIntent, in _: Context) async -> Timeline<NetEntry> {
        let entry = NetEntry(date: .now, item: await item(for: configuration))
        return Timeline(entries: [entry], policy: .after(DataController.nextWidgetRefresh()))
    }

    @MainActor
    private func item(for configuration: NetWidgetIntent) -> NetItem {
        let dataController = DataController.shared
        dataController.refreshRecordsForWidget()

        let now = Date.now
        let span = configuration.period.kind
        let start = span.start(containing: now)
        let converter = dataController.currencyConverter
        let incomeTracking = UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.object(forKey: "incomeTracking") as? Bool ?? true

        let previousStart = span.previousStart(before: start)

        // This period and the last, for its line to lead in from or compare with.
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), previousStart as NSDate),
            NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), now as NSDate)
        ])
        request.relationshipKeyPathsForPrefetching = ["account"]
        let both = dataController.results(for: request)
        let transactions = both.filter { $0.wrappedDate >= start }

        // Spending and income leave transfers out, as Insights does.
        let flows = transactions.filter { !$0.isTransfer }
        let income = flows.filter(\.income).total(using: converter).value
        let spent = flows.filter { !$0.income }.total(using: converter).value

        let signed = both.filter { !$0.isTransfer }.map { (date: $0.wrappedDate, amount: ($0.income ? 1 : -1) * converter.amountInBreakdown(of: $0.money)) }
        let line = AccountWidgetLine.net(
            current: signed.filter { $0.date >= start },
            previous: signed.filter { $0.date < start },
            span: span, start: start, now: now
        )

        return NetItem(income: income, spent: spent, setAside: setAside(transactions, converter: converter), span: span, line: line, incomeTracking: incomeTracking)
    }

    /// What moved into goals and debts from everyday accounts, as Insights' Goals & debts card counts it: only the
    /// accounts that moved forward, and nothing moved between one goal or debt and another.
    private func setAside(_ transactions: [Transaction], converter: CurrencyConverter) -> Double {
        var byAccount: [NSManagedObjectID: Double] = [:]

        for leg in transactions where leg.isTransfer {
            guard let account = leg.account, account.isGoal || account.isDebt else { continue }
            if let other = leg.transferCounterpart?.account, other.isGoal || other.isDebt { continue }

            let amount = converter.amountInBreakdown(of: leg.money)
            byAccount[account.objectID, default: 0] += leg.income ? amount : -amount
        }

        return byAccount.values.filter { $0 >= 0.005 }.reduce(0, +)
    }
}

@available(iOSApplicationExtension 17.0, *)
struct NetWidgetView: View {
    @Environment(\.widgetFamily) var widgetFamily
    let entry: NetEntry
    let formatter = BudgetFormatter.current

    var item: NetItem {
        entry.item
    }

    let url = URL(string: "dimeapp://insights?account=")

    var body: some View {
        if !item.incomeTracking {
            Text("Net needs income tracking, which is off in Settings.")
                .font(.app(size: 14, weight: .medium))
                .multilineTextAlignment(.center)
                .foregroundColor(Color.SubtitleText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .budgetWidgetBackground()
        } else {
            switch widgetFamily {
            case .accessoryInline:
                Text("Net \(signedNet) \(item.span.phrase)")
                    .widgetURL(url)
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Text("Net \(item.span.phrase)")
                        .font(.app(size: 15, weight: .semibold))
                        .lineLimit(1)

                    Text(signedNet)
                        .font(.app(size: 20, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)

                    Text("In \(formatter.whole(item.income)) · Out \(formatter.whole(item.spent))")
                        .font(.app(size: 14, weight: .regular))
                        .foregroundColor(Color.SubtitleText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .widgetURL(url)
                .accessoryWidgetBackground()
            case .systemMedium:
                HStack(spacing: 14) {
                    summary
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 6) {
                        AccountWidgetChart(line: item.line, includesZero: true)

                        if item.setAside >= 0.005 {
                            Text("\(Text(formatter.whole(item.setAside)).foregroundColor(Color.PrimaryText)) to goals & debts")
                                .font(.app(.caption, weight: .medium))
                                .foregroundColor(Color.SubtitleText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .budgetWidgetBackground()
                .widgetURL(url)
            default:
                summary
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .budgetWidgetBackground()
                    .widgetURL(url)
            }
        }
    }

    /// "Net · This Month", the net in green or red, then what came in and went out.
    var summary: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Net · \(item.span.title)")
                .font(.app(.subheadline, weight: .semibold))
                .foregroundColor(Color.SubtitleText)
                .lineLimit(1)

            Spacer(minLength: 0)

            // Coloured whole, symbol too: BudgetAmountText keeps the number black.
            formatter.layout.text(formatter.number(item.net), sign: sign, symbolColour: netColour, numberColour: netColour)
                .font(.app(.title, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.5)

            VStack(alignment: .leading, spacing: 1) {
                flowRow("In", amount: item.income)
                flowRow("Out", amount: item.spent)
            }
            .padding(.top, 4)
        }
    }

    func flowRow(_ title: LocalizedStringKey, amount: Double) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .foregroundColor(Color.SubtitleText)
            Spacer(minLength: 4)
            Text(formatter.whole(amount))
                .foregroundColor(Color.PrimaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .font(.app(.subheadline, weight: .medium))
    }

    var sign: String {
        item.net >= 0.005 ? "+" : (item.net <= -0.005 ? "-" : "")
    }

    var signedNet: String {
        formatter.layout.string(formatter.number(item.net), sign: sign)
    }

    var netColour: Color {
        item.net >= 0.005 ? Color.IncomeGreen : (item.net <= -0.005 ? Color.AlertRed : Color.PrimaryText)
    }
}

// MARK: - Chart

/// Insights' line chart, still: a widget is a snapshot, so it's drawn finished, and the dot at the end is ringed in
/// the widget's background as the app rings it in the card's.
struct AccountWidgetChart: View {
    let line: AccountWidgetLine
    let includesZero: Bool

    var body: some View {
        InsightsLineChart(
            lead: line.lead,
            start: line.start,
            values: line.values,
            previous: line.previous,
            slots: line.slots,
            includesZero: includesZero,
            animates: false,
            ringColour: .PrimaryBackground
        )
        .frame(minWidth: 96, maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }
}
