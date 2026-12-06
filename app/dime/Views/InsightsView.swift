//
//  InsightsView.swift
//  xpenz
//
//  Created by Rafael Soh on 20/5/22.
//

import CoreData
import Foundation
import Popovers
import SwiftUI

struct InsightsView: View {
    @ObservedObject var dataController = DataController.shared
    @EnvironmentObject var transactionManager: OverallTransactionManager

    @FetchRequest(sortDescriptors: [
        SortDescriptor(\.day)
    ]) private var transactions: FetchedResults<Transaction>

    @State private var showTimeMenu = false
    @AppStorage("chartTimeFrame", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var chartType = 1
    @AppStorage("firstDayOfMonth", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var firstDayOfMonth: Int = 1
    @AppStorage("incomeTracking", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var incomeTracking: Bool = true
    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var currency: String = Locale.current.currencyCode ?? "USD"
    @AppStorage("showCents", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var showCents: Bool = true

    @State private var periodStart: Date?
    @State private var route: InsightsRoute?
    @State private var refreshID = UUID()
    @State private var dashboard: LoadedDashboard?
    /// What the top row has selected: Net or Balance, Spent, Income or Transfers. Kept between launches.
    @AppStorage(InsightsSide.key, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var sideKey = InsightsSide.overview.rawValue
    @AppStorage("firstWeekday", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var firstWeekday: Int = 0

    @FetchRequest(sortDescriptors: [SortDescriptor(\.order), SortDescriptor(\.dateCreated)]) private var accounts: FetchedResults<Account>
    /// The account Insights shows; empty for every account.
    @AppStorage(InsightsAccountFilter.key, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var insightsAccount = ""
    @AppStorage(MainAccount.nameKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var mainAccountName = ""
    @AppStorage(MainAccount.symbolKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var mainAccountSymbol = ""
    @State private var showAccountMenu = false

    var accountChoices: [AccountChoice] {
        [.main] + accounts.map(AccountChoice.account)
    }

    /// The selected account, or nil for every account, including when the selected one was deleted.
    var selectedAccount: AccountChoice? {
        InsightsAccountFilter.choice(among: accountChoices)
    }

    private let didSave = NSManagedObjectContext.recordsDidSave

    var timeFrame: Binding<ChartTimeFrame> {
        Binding {
            ChartTimeFrame.insightsOptions.first { $0.periodType == chartType } ?? .week
        } set: { frame in
            guard let type = frame.periodType else { return }
            chartType = type
        }
    }

    var formatter: InsightsFormatter {
        InsightsFormatter(layout: CurrencyLayout.of(currency), showCents: showCents)
    }

    var currentStart: Date {
        InsightsPeriod.currentStart(type: chartType, firstDayOfMonth: firstDayOfMonth)
    }

    var earliestStart: Date {
        guard let first = transactions.first?.day else { return currentStart }
        return min(currentStart, InsightsPeriod.start(containing: first, type: chartType, firstDayOfMonth: firstDayOfMonth))
    }

    var period: InsightsPeriod {
        InsightsPeriod(type: chartType, start: periodStart ?? currentStart)
    }

    var firstDay: Date? {
        transactions.first?.day
    }

    /// Everything the dashboard's numbers depend on. They're worked out again only when this changes.
    struct DashboardKey: Equatable {
        let period: InsightsPeriod
        let incomeTracking: Bool
        let firstDay: Date?
        let breaksDownByAccount: Bool
        let account: String
        let currency: String
        let firstWeekday: Int
        let refreshID: UUID

        /// Whether only the data moved on, not what's being looked at.
        func isSameView(as other: DashboardKey) -> Bool {
            period == other.period && incomeTracking == other.incomeTracking && breaksDownByAccount == other.breaksDownByAccount
                && account == other.account && currency == other.currency && firstWeekday == other.firstWeekday
        }
    }

    struct LoadedDashboard {
        let key: DashboardKey
        let data: InsightsDashboardData
    }

    var dashboardKey: DashboardKey {
        DashboardKey(period: period, incomeTracking: incomeTracking, firstDay: firstDay, breaksDownByAccount: !accounts.isEmpty && selectedAccount == nil, account: insightsAccount, currency: currency, firstWeekday: firstWeekday, refreshID: refreshID)
    }

    // Saves arrive in bursts while CloudKit imports, each one changing the key. Waiting a moment lets the
    // burst cancel this and be counted once. Stepping to another period or account doesn't wait.
    private func loadDashboard() async {
        let key = dashboardKey

        if let dashboard, dashboard.key.isSameView(as: key) {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }

        guard !Task.isCancelled else { return }

        dashboard = LoadedDashboard(key: key, data: InsightsDashboardData(period: key.period, dataController: dataController, incomeTracking: key.incomeTracking, firstDay: key.firstDay, breaksDownByAccount: key.breaksDownByAccount, selection: selectedAccount))
    }

    var body: some View {
        Group {
            if transactions.isEmpty {
                EmptyStateView(systemImage: "chart.bar", title: "No insights yet")
                    .tabBarClearance()
            } else {
                ScrollViewReader { scroller in
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 12) {
                            if let dashboard {
                                InsightsDashboard(data: dashboard.data, side: InsightsSide.resolved(sideKey, incomeTracking: dashboard.key.incomeTracking, account: dashboard.data.selection != nil), incomeTracking: dashboard.key.incomeTracking, formatter: formatter, onSide: { side in
                                    sideKey = side.rawValue
                                }) { selection in
                                    route = selection
                                }
                                .id(dashboard.key.refreshID)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                    }
                    .task(id: dashboardKey) {
                        await loadDashboard()
                    }
                    #if DEBUG
                    .onAppear {
                        // `-insightsScroll accounts` brings the accounts card into view, and `-insightsScroll setAside`
                        // the goals card, for screenshots.
                        let arguments = ProcessInfo.processInfo.arguments
                        if let index = arguments.firstIndex(of: "-insightsScroll") {
                            let target = index + 1 < arguments.count && arguments[index + 1] == "setAside" ? InsightsDashboard.setAsideCardID : InsightsDashboard.accountsCardID
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                scroller.scrollTo(target, anchor: .center)
                            }
                        }
                    }
                    #endif
                }
                .tabBarClearance()
                .floatingAboveTabBar {
                    DatePeriodBar(
                        selection: timeFrame,
                        showMenu: $showTimeMenu,
                        options: ChartTimeFrame.insightsOptions,
                        period: period,
                        earliestStart: earliestStart,
                        latestStart: currentStart,
                        onSelectStart: { periodStart = $0 }
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tabHeader {
            TabHeader("Insights") {
                // Hidden until there's an account besides Main, so Insights looks as it always has for one account.
                if !accounts.isEmpty {
                    accountMenu
                }
            }
        }
        .background(Color.PrimaryBackground)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .onReceive(didSave) { _ in
            refreshID = UUID()
        }
        // New exchange rates, among others.
        .onReceive(dataController.objectWillChange) { _ in
            refreshID = UUID()
        }
        .onChange(of: chartType) { _ in
            periodStart = nil
        }
        .onChange(of: firstDayOfMonth) { _ in
            periodStart = nil
        }
        .onChange(of: insightsAccount) { _ in
            refreshID = UUID()
        }
        #if DEBUG
        .onAppear {
            // `-insightsMenu account|period` opens that menu, for screenshots.
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-insightsMenu") {
                let value = index + 1 < arguments.count ? arguments[index + 1] : "account"
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if value == "period" {
                        showTimeMenu = true
                    } else {
                        showAccountMenu = true
                    }
                }
            }
        }
        .onAppear {
            // `-insightsSheet category|categories|accounts|account|cashFlow|recurring` opens that sheet, for screenshots.
            let arguments = ProcessInfo.processInfo.arguments

            // `-insightsSide overview|spent|income|transfers` picks the top row's card (`-insightsIncome` is income),
            // for screenshots. It's kept, like a tap. `-screenshotAccount <name>` picks an account by name, Main included.
            // (Not `-insightsAccount`: a launch argument named after a defaults key overrides that key, so it can't be set.)
            var income = arguments.contains("-insightsIncome")
            if income {
                sideKey = InsightsSide.income.rawValue
            }
            if let index = arguments.firstIndex(of: "-insightsSide"), index + 1 < arguments.count, let side = InsightsSide(rawValue: arguments[index + 1]) {
                sideKey = side.rawValue
                income = side == .income
            }
            if let index = arguments.firstIndex(of: "-screenshotAccount"), index + 1 < arguments.count {
                insightsAccount = accountChoices.first { $0.name == arguments[index + 1] }?.key ?? ""
            }

            // `-insightsTimeFrame 1|2|3` shows weeks, months or years, and `-insightsOffset -1` steps back that many periods.
            if let index = arguments.firstIndex(of: "-insightsTimeFrame"), index + 1 < arguments.count, let value = Int(arguments[index + 1]) {
                chartType = value
            }
            if let index = arguments.firstIndex(of: "-insightsOffset"), index + 1 < arguments.count, let offset = Int(arguments[index + 1]) {
                // After onChange(of: chartType) has reset the period.
                DispatchQueue.main.async {
                    periodStart = period.shifted(by: offset).start
                }
            }

            guard let index = arguments.firstIndex(of: "-insightsSheet") else { return }
            let value = index + 1 < arguments.count ? arguments[index + 1] : "category"

            if value == "categories" {
                route = .allCategories(income: income)
            } else if value == "cashFlow" {
                route = .cashFlow
            } else if value == "recurring" {
                route = .recurring
            } else if value == "accounts" {
                route = .allAccounts
            } else if value == "account" {
                let expenses = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: false)
                if let top = InsightsAccountTotal.make(from: expenses).first {
                    route = .account(top.account)
                }
            } else {
                let items = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: income)
                if let top = InsightsCategoryTotal.make(from: items).first {
                    route = .category(top.slice)
                }
            }
        }
        #endif
        .diagnosedSheet("insightsDetail", item: $route) { selection in
            InsightsDetailSheet(route: selection, period: period, firstDay: firstDay, formatter: formatter)
                .environmentObject(dataController)
        }
    }

    /// Which account the dashboard shows, in the header where the time frame used to be.
    var accountMenu: some View {
        let name = selectedAccount?.name ?? String(localized: "All Accounts")

        return GlassCapsuleButton(verbatim: name, trailingSystemImage: "chevron.up.chevron.down") {
            showAccountMenu = true
        }
        // Trailing, so a shorter name stays against the edge rather than centring in the space a longer one took.
        .frame(maxWidth: 190, alignment: .trailing)
        .popover(present: $showAccountMenu, attributes: {
            $0.position = .absolute(
                originAnchor: .bottomRight,
                popoverAnchor: .topRight
            )
            $0.rubberBandingMode = .none
            $0.sourceFrameInset = UIEdgeInsets(top: 0, left: 0, bottom: -10, right: 0)
            $0.presentation.animation = .easeInOut(duration: 0.2)
            $0.dismissal.animation = .easeInOut(duration: 0.3)
            $0.dismissesOnTapOutside($showAccountMenu)
        }) {
            InsightsAccountMenu(choices: accountChoices, selectedKey: selectedAccount?.key ?? "", showMenu: $showAccountMenu) { key in
                insightsAccount = key
            }
        }
        .disabled(transactions.isEmpty)
        .opacity(transactions.isEmpty ? 0.4 : 1)
        .accessibilityLabel(Text("Account") + Text(", ") + Text(verbatim: name))
    }

}

// MARK: - Account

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

    /// Matches the selected account's transactions, or nil for every account.
    static func predicate(in dataController: DataController) -> NSPredicate? {
        let key = selection
        guard !key.isEmpty else { return nil }
        return AccountScope(keys: [key]).predicate(in: dataController.container.viewContext)
    }
}

// MARK: - Period

struct InsightsPeriod: Equatable {
    let type: Int
    let start: Date

    static var weekCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.integer(forKey: "firstWeekday") ?? 0
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    static func start(containing date: Date, type: Int, firstDayOfMonth: Int) -> Date {
        if type == 0 {
            return Calendar.current.startOfDay(for: date)
        } else if type == 1 {
            let calendar = weekCalendar
            return calendar.date(from: calendar.dateComponents([.weekOfYear, .yearForWeekOfYear], from: date)) ?? date
        } else if type == 2 {
            return calculateStartOfMonthPeriod(earliestDate: date, startOfMonthDay: firstDayOfMonth)
        } else {
            let calendar = Calendar(identifier: .gregorian)
            return calendar.date(from: calendar.dateComponents([.year], from: date)) ?? date
        }
    }

    static func currentStart(type: Int, firstDayOfMonth: Int) -> Date {
        if type == 2 {
            return getStartOfMonth(startDay: firstDayOfMonth)
        } else {
            return start(containing: Date.now, type: type, firstDayOfMonth: firstDayOfMonth)
        }
    }

    var component: Calendar.Component {
        if type == 0 {
            return .day
        } else if type == 1 {
            return .weekOfYear
        } else if type == 2 {
            return .month
        } else {
            return .year
        }
    }

    var end: Date {
        Calendar.current.date(byAdding: component, value: 1, to: start) ?? start
    }

    var queryEnd: Date {
        min(end, Date.now)
    }

    var isCurrent: Bool {
        start <= Date.now && Date.now < end
    }

    func shifted(by value: Int) -> InsightsPeriod {
        InsightsPeriod(type: type, start: Calendar.current.date(byAdding: component, value: value, to: start) ?? start)
    }

    var title: String {
        let calendar = Calendar.current

        if type == 0 {
            return CachedFormatter.date(template: "dMMMyyyy").string(from: start)
        } else if type == 1 {
            let last = calendar.date(byAdding: .day, value: 6, to: start) ?? start
            let endText = CachedFormatter.date(template: "dMMM").string(from: last)

            if calendar.isDate(start, equalTo: last, toGranularity: .month) {
                let day = CachedFormatter.date(template: "d").string(from: start)
                return String(localized: "\(day) – \(endText)")
            } else {
                let startText = CachedFormatter.date(template: "dMMM").string(from: start)
                return String(localized: "\(startText) – \(endText)")
            }
        } else if type == 2 {
            if calendar.component(.day, from: start) == 1 {
                return CachedFormatter.date(template: "MMMMyyyy").string(from: start)
            } else {
                let last = calendar.date(byAdding: .day, value: -1, to: end) ?? start
                let startText = CachedFormatter.date(template: "dMMM").string(from: start)
                let endText = CachedFormatter.date(template: "dMMM").string(from: last)
                return String(localized: "\(startText) – \(endText)")
            }
        } else {
            return CachedFormatter.date(template: "yyyy").string(from: start)
        }
    }

    var previousLabel: LocalizedStringKey {
        if type == 0 {
            return "Previous day"
        } else if type == 1 {
            return "Previous week"
        } else if type == 2 {
            return "Previous month"
        } else {
            return "Previous year"
        }
    }

    var nextLabel: LocalizedStringKey {
        if type == 0 {
            return "Next day"
        } else if type == 1 {
            return "Next week"
        } else if type == 2 {
            return "Next month"
        } else {
            return "Next year"
        }
    }

    var comparisonLabel: LocalizedStringKey {
        if type == 1 {
            return "vs last week"
        } else if type == 2 {
            return "vs last month"
        } else {
            return "vs last year"
        }
    }

    // A month that starts late in the calendar month is named after the month most of it falls in.
    var shortLabel: String {
        if type == 1 {
            return CachedFormatter.date(template: "dMMM").string(from: start)
        } else if type == 2 {
            return CachedFormatter.date(template: "MMM").string(from: Calendar.current.date(byAdding: .day, value: 15, to: start) ?? start)
        } else {
            return CachedFormatter.date(template: "yyyy").string(from: start)
        }
    }

    var bucketDateFormat: String {
        type == 3 ? "MMMMyyyy" : "EEEdMMM"
    }

    func bucketEnd(for date: Date) -> Date {
        let next = Calendar.current.date(byAdding: type == 3 ? .month : .day, value: 1, to: date) ?? date
        return min(next, Date.now)
    }
}

// MARK: - Data

struct InsightsBucket: Identifiable {
    let date: Date
    let value: Double
    let label: String
    let accessibilityDate: String

    let isCurrent: Bool

    var id: Date { date }

    var isFuture: Bool { date > Date.now }

    static func make(dates: [Date], values: [Date: Double], type: Int) -> [InsightsBucket] {
        let labelFormatter = DateFormatter()
        labelFormatter.dateFormat = type == 1 ? "EEEEE" : (type == 2 ? "d" : "MMMMM")

        let accessibilityFormatter = DateFormatter()
        if type == 3 {
            accessibilityFormatter.dateFormat = "MMMM"
        } else {
            accessibilityFormatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        }

        return dates.enumerated().map { index, date in
            let showsLabel = type != 2 || index % 7 == 0
            return InsightsBucket(
                date: date,
                value: values[date] ?? 0,
                label: showsLabel ? labelFormatter.string(from: date) : "",
                accessibilityDate: accessibilityFormatter.string(from: date),
                isCurrent: Calendar.current.isDate(date, equalTo: Date.now, toGranularity: type == 3 ? .month : .day)
            )
        }
    }
}

/// One category's transactions, or those without a category.
enum CategorySlice: Hashable {
    case categorised(Category)
    case uncategorised(income: Bool)

    init(_ transaction: Transaction) {
        if let category = transaction.category {
            self = .categorised(category)
        } else {
            self = .uncategorised(income: transaction.income)
        }
    }

    var category: Category? {
        if case let .categorised(category) = self { return category }
        return nil
    }

    var income: Bool {
        switch self {
        case let .categorised(category): return category.income
        case let .uncategorised(income): return income
        }
    }

    var id: String {
        switch self {
        case let .categorised(category): return category.objectID.uriRepresentation().absoluteString
        case let .uncategorised(income): return income ? "uncategorised-income" : "uncategorised"
        }
    }

    var name: String {
        category?.wrappedName ?? Uncategorised.name
    }

    var tokenColour: Color {
        category?.tokenColour ?? Color(hex: Uncategorised.colour)
    }

    var predicate: NSPredicate {
        if let category {
            return NSPredicate(format: "%K == %@", #keyPath(Transaction.category), category)
        }
        // Transfers have no category either, but they're neither spending nor income.
        return NSPredicate(format: "%K == nil AND income = %d AND %K == nil", #keyPath(Transaction.category), income, #keyPath(Transaction.transferID))
    }
}

struct InsightsCategoryTotal: Identifiable {
    let slice: CategorySlice
    let amount: Double
    let share: Double

    var id: String { slice.id }

    static func make(from transactions: [Transaction], using converter: CurrencyConverter = .current()) -> [InsightsCategoryTotal] {
        var totals = [CategorySlice: Double]()

        for transaction in transactions {
            totals[CategorySlice(transaction), default: 0] += converter.amountInBreakdown(of: transaction.money)
        }

        let total = totals.values.reduce(0, +)

        return totals
            .map { InsightsCategoryTotal(slice: $0.key, amount: $0.value, share: total > 0 ? $0.value / total : 0) }
            .sorted { $0.amount > $1.amount }
    }
}

/// One account's share of a period's spending.
struct InsightsAccountTotal: Identifiable {
    let account: AccountChoice
    let amount: Double
    let share: Double
    /// Its place by spending, which picks its grey: accounts have no colour of their own.
    var rank = 0
    var count = 1

    var id: String { account.key }

    var shade: Color { InsightsAccountShade.colour(rank: rank, count: count) }

    var iconColour: Color { InsightsAccountShade.iconColour(rank: rank, count: count) }

    static func make(from transactions: [Transaction], using converter: CurrencyConverter = .current()) -> [InsightsAccountTotal] {
        var totals = [AccountChoice: Double]()

        for transaction in transactions {
            totals[transaction.accountChoice, default: 0] += converter.amountInBreakdown(of: transaction.money)
        }

        let total = totals.values.reduce(0, +)
        let spent = totals.filter { $0.value > 0 }

        return spent
            .sorted { $0.value == $1.value ? $0.key.key < $1.key.key : $0.value > $1.value }
            .enumerated()
            .map { rank, entry in
                InsightsAccountTotal(account: entry.key, amount: entry.value, share: total > 0 ? entry.value / total : 0, rank: rank, count: spent.count)
            }
    }
}

/// A ramp of greys for accounts, none of them black or white: darkest for the biggest share in light mode,
/// lightest in dark mode, fading towards the card for the smallest.
enum InsightsAccountShade {
    private static func level(rank: Int, count: Int, dark: Bool) -> CGFloat {
        let step = count > 1 ? CGFloat(min(rank, count - 1)) / CGFloat(count - 1) : 0
        return dark ? 0.72 - step * 0.4 : 0.42 + step * 0.4
    }

    static func colour(rank: Int, count: Int) -> Color {
        Color(UIColor { traits in
            UIColor(white: level(rank: rank, count: count, dark: traits.userInterfaceStyle == .dark), alpha: 1)
        })
    }

    /// Black or white, whichever reads on the account's grey.
    static func iconColour(rank: Int, count: Int) -> Color {
        Color(UIColor { traits in
            level(rank: rank, count: count, dark: traits.userInterfaceStyle == .dark) > 0.55 ? .black : .white
        })
    }
}

// A period still in progress is measured against the same stretch of the previous one, not all of it.
func insightsCategoryChange(_ dataController: DataController, period: InsightsPeriod, slice: CategorySlice, amount: Double) -> Int? {
    let previous = period.shifted(by: -1)
    let cutoff = period.isCurrent ? previous.start.addingTimeInterval(Date.now.timeIntervalSince(period.start)) : period.start
    let base = insightsTransactions(dataController, from: previous.start, to: cutoff, income: slice.income, slice: slice).total(using: .current()).value

    guard base > 0, amount > 0 else { return nil }

    let percent = Int(((amount - base) / base * 100).rounded())
    return percent == 0 ? nil : percent
}

func insightsAccountChange(_ dataController: DataController, period: InsightsPeriod, account: AccountChoice, amount: Double) -> Int? {
    let previous = period.shifted(by: -1)
    let cutoff = period.isCurrent ? previous.start.addingTimeInterval(Date.now.timeIntervalSince(period.start)) : period.start
    let base = insightsTransactions(dataController, from: previous.start, to: cutoff, income: false, account: account).total(using: .current()).value

    guard base > 0, amount > 0 else { return nil }

    let percent = Int(((amount - base) / base * 100).rounded())
    return percent == 0 ? nil : percent
}

struct InsightsProjection {
    let amount: Double
    let change: Double?

    // Recurring charges are added as scheduled rather than extrapolated, so rent paid on the 1st doesn't inflate the pace.
    static func make(period: InsightsPeriod, expenses: [Transaction], previous: Double, firstDay: Date?, recurring: [InsightsRecurringCharge]) -> InsightsProjection? {
        guard period.isCurrent, expenses.count >= 3 else { return nil }

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date.now)
        let trackedStart = calendar.startOfDay(for: max(period.start, firstDay ?? period.start))
        let elapsed = (calendar.dateComponents([.day], from: trackedStart, to: today).day ?? 0) + 1

        guard elapsed > 2, let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) else { return nil }

        let remaining = max(0, calendar.dateComponents([.day], from: tomorrow, to: period.end).day ?? 0)
        let converter = CurrencyConverter.current()
        let spent = expenses.total(using: converter).value
        let discretionary = expenses.filter { !$0.onceRecurring }.total(using: converter).value
        let scheduled = recurring.reduce(0) { $0 + $1.total(from: period.start, to: period.end) }
        let amount = spent + discretionary / Double(elapsed) * Double(remaining) + scheduled

        return InsightsProjection(amount: amount, change: previous > 0 ? (amount - previous) / previous : nil)
    }
}

struct InsightsCashFlowPoint: Identifiable {
    let start: Date
    let end: Date
    let label: String
    let title: String
    let inPeriod: Bool
    var income = 0.0
    var spent = 0.0

    var id: Date { start }

    var net: Double { income - spent }

    var hasData: Bool { income > 0 || spent > 0 }

    var isFuture: Bool { start > Date.now }

    var isCurrent: Bool { start <= Date.now && Date.now < end }
}

struct InsightsCashFlow {
    let period: InsightsPeriod
    let points: [InsightsCashFlowPoint]
    let usesPeriods: Bool
    let income: Double
    let spent: Double
    let report: ConversionReport

    // The chart always has `count` slots. Whole periods are compared once tracking covers nearly all of them;
    // before that it steps down to days, weeks or months, and slots without data show as empty tracks.
    static func make(_ dataController: DataController, period: InsightsPeriod, count: Int, firstDay: Date?) -> InsightsCashFlow {
        let tracked = Calendar.current.startOfDay(for: firstDay ?? period.start)
        let primary = periods(endingAt: period, count: count)
        let usesPeriods = primary.filter { $0.end > tracked }.count >= count - 1
        var points = usesPeriods ? primary : finer(than: period, count: count)

        let from = min(points.first?.start ?? period.start, period.start)
        let transactions = insightsTransactions(dataController, from: from, to: period.queryEnd, income: nil)
        let converter = CurrencyConverter.current()
        var report = ConversionReport()
        var income = 0.0
        var spent = 0.0

        for transaction in transactions {
            let date = transaction.wrappedDate
            let amount = converter.amount(of: transaction.money, report: &report)

            if let index = points.firstIndex(where: { date >= $0.start && date < $0.end }) {
                if transaction.income {
                    points[index].income += amount
                } else {
                    points[index].spent += amount
                }
            }

            if date >= period.start {
                if transaction.income {
                    income += amount
                } else {
                    spent += amount
                }
            }
        }

        return InsightsCashFlow(period: period, points: points, usesPeriods: usesPeriods, income: income, spent: spent, report: report)
    }

    static func periods(endingAt period: InsightsPeriod, count: Int) -> [InsightsCashFlowPoint] {
        (0 ..< count).reversed().map { offset in
            let item = period.shifted(by: -offset)
            return InsightsCashFlowPoint(start: item.start, end: offset == 0 ? period.queryEnd : item.end, label: item.shortLabel, title: item.title, inPeriod: offset == 0)
        }
    }

    // Weeks step down to their days, so the rest of the week stays visible; months and years end at today.
    static func finer(than period: InsightsPeriod, count: Int) -> [InsightsCashFlowPoint] {
        let calendar = period.type == 2 ? InsightsPeriod.weekCalendar : Calendar.current
        let component: Calendar.Component = period.type == 1 ? .day : (period.type == 2 ? .weekOfYear : .month)
        let slots = period.type == 1 ? count / 6 * 7 : count
        let reference = period.type == 1 || !period.isCurrent ? period.end.addingTimeInterval(-1) : Date.now

        guard let last = calendar.dateInterval(of: component, for: reference)?.start else { return [] }

        return (0 ..< slots).reversed().compactMap { offset in
            guard let start = calendar.date(byAdding: component, value: -offset, to: last),
                  let end = calendar.date(byAdding: component, value: 1, to: start) else { return nil }

            let (label, title) = names(start: start, end: end, component: component)
            return InsightsCashFlowPoint(start: start, end: min(end, max(start, period.queryEnd)), label: label, title: title, inPeriod: end > period.start && start < period.end)
        }
    }

    static func names(start: Date, end: Date, component: Calendar.Component) -> (String, String) {
        if component == .day {
            let label = CachedFormatter.date(template: "EEE").string(from: start)
            let title = CachedFormatter.date(template: "EEEdMMM").string(from: start)
            return (label, title)
        } else if component == .weekOfYear {
            let last = Calendar.current.date(byAdding: .day, value: -1, to: end) ?? start
            let startText = CachedFormatter.date(template: "dMMM").string(from: start)
            let endText = CachedFormatter.date(template: "dMMM").string(from: last)
            return (startText, String(localized: "\(startText) – \(endText)"))
        } else {
            let label = CachedFormatter.date(template: "MMM").string(from: start)
            let title = CachedFormatter.date(template: "MMMMyyyy").string(from: start)
            return (label, title)
        }
    }
}

struct InsightsRecurringCharge: Identifiable {
    let transaction: Transaction
    let next: Date

    var id: NSManagedObjectID { transaction.objectID }

    // In the main currency at the latest rate known for the next charge, or nil without one.
    var amount: Double? {
        CurrencyConverter.current().convert(transaction.amount, from: transaction.currencyCode, on: next)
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
        let converter = CurrencyConverter.current()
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

// Compared in the main currency; amounts without a rate sort last.
func insightsLargestFirst(_ transactions: [Transaction], limit: Int? = nil) -> [Transaction] {
    let converter = CurrencyConverter.current()
    // Each amount is converted once. Sorting the transactions themselves looked both up by object ID in a
    // dictionary on every comparison, hashing NSManagedObjectIDs, which hung a long month for 4 s (DIME-IOS-1R).
    var amounts = transactions.indices.map { index in
        (index: index, amount: converter.convert(transactions[index].amount, from: transactions[index].currencyCode, on: transactions[index].wrappedDate) ?? -.infinity)
    }
    amounts.sort { $0.amount != $1.amount ? $0.amount > $1.amount : $0.index < $1.index }

    let kept = limit.map { amounts.prefix($0) } ?? amounts[...]
    return kept.map { transactions[$0.index] }
}

/// Spending or income in a period, in the account Insights shows. Transfers are neither.
func insightsTransactions(_ dataController: DataController, from start: Date, to end: Date, income: Bool?, slice: CategorySlice? = nil, account: AccountChoice? = nil) -> [Transaction] {
    let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()

    var predicates = [
        NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), start as CVarArg),
        NSPredicate(format: "%K < %@", #keyPath(Transaction.date), end as CVarArg),
        TransferPredicate.excluded
    ]

    if let accounts = InsightsAccountFilter.predicate(in: dataController) {
        predicates.append(accounts)
    }

    if let income {
        predicates.append(NSPredicate(format: "income = %d", income))
    }

    if let slice {
        predicates.append(slice.predicate)
    }

    if let account {
        predicates.append(account.predicate)
    }

    request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
    request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]

    return dataController.results(for: request)
}

func insightsFirstTransactionDate(_ dataController: DataController, from start: Date, to end: Date) -> Date? {
    let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
    request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
        NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), start as CVarArg),
        NSPredicate(format: "%K < %@", #keyPath(Transaction.date), end as CVarArg),
        TransferPredicate.excluded
    ] + [InsightsAccountFilter.predicate(in: dataController)].compactMap { $0 })
    request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: true)]
    request.fetchLimit = 1

    return dataController.results(for: request).first?.date
}

// An average's divisor: days for weeks and months, months for years, skipping time before the first transaction.
func insightsAverageSpan(_ dataController: DataController, period: InsightsPeriod, firstDay: Date?) -> Int {
    let calendar = Calendar.current
    let last = calendar.startOfDay(for: min(period.end.addingTimeInterval(-1), Date.now))

    if period.type == 3 {
        let first = insightsFirstTransactionDate(dataController, from: period.start, to: period.queryEnd) ?? period.start
        let monthStart = { (date: Date) in calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date }
        let months = calendar.dateComponents([.month], from: monthStart(first), to: monthStart(last)).month ?? 0
        return max(1, months + 1)
    }

    let start = calendar.startOfDay(for: max(period.start, firstDay ?? period.start))
    return max(1, (calendar.dateComponents([.day], from: start, to: last).day ?? 0) + 1)
}

// MARK: - Dashboard

struct InsightsDashboard: View {
    let period: InsightsPeriod
    let side: InsightsSide
    let incomeTracking: Bool
    let formatter: InsightsFormatter
    /// Picks another card in the top row.
    let onSide: (InsightsSide) -> Void
    let onSelect: (InsightsRoute) -> Void
    /// The account Insights shows, or nil for every account.
    let selection: AccountChoice?
    /// The chart and cards below show income rather than spending.
    let showsIncome: Bool
    let buckets: [InsightsBucket]
    let amount: Double
    let amountReport: ConversionReport
    let spent: Double
    let average: Double
    let income: Double
    let net: Double
    let netChange: Double?
    let change: Double?
    let projection: InsightsProjection?
    let categories: [InsightsCategoryTotal]
    let largest: [Transaction]
    let recurring: [InsightsRecurringCharge]
    let accountTotals: [InsightsAccountTotal]
    let setAside: InsightsSetAside?
    let overview: InsightsOverview

    /// The chart card's width, which the top row's cards are a share of once it scrolls.
    @State private var rowWidth: CGFloat = 0

    static let accountsCardID = "accountsCard"
    static let setAsideCardID = "setAsideCard"

    static let keptColour = Color(hex: "3D7BF7")
    static let setAsideColour = Color(hex: "7A5AF8")
    static let paidOffColour = Color(hex: "F59E0B")
    static let transferColour = Color(hex: "3D7BF7")

    /// Without income tracking every account is spending alone, as it always was: no top row.
    var hasTiles: Bool {
        incomeTracking || selection != nil
    }

    // A period in progress compares its projected total; one still too young to project compares as is.
    var changePercent: Int? {
        guard let comparison = projection.map(\.change) ?? change else { return nil }

        let percent = Int((comparison * 100).rounded())
        return percent == 0 ? nil : percent
    }

    var netChangePercent: Int? {
        guard let netChange else { return nil }

        let percent = Int((netChange * 100).rounded())
        return percent == 0 ? nil : percent
    }

    var body: some View {
        VStack(spacing: 12) {
            if hasTiles {
                tileRow

                // An account's balance has no chart: How it moved tells it from start to end.
                if side != .overview || selection == nil {
                    chartCard
                }
            } else {
                topCard
            }

            cards
        }
    }

    @ViewBuilder
    var cards: some View {
        switch side {
        case .overview:
            if selection == nil {
                if overview.kept != 0 || overview.setAside != 0 || overview.paidOff != 0 {
                    whereItWentCard
                }

                if !overview.balances.isEmpty {
                    balancesCard
                }

                if let setAside {
                    setAsideCard(setAside)
                        .id(Self.setAsideCardID)
                }

                if !overview.debts.isEmpty {
                    debtsCard
                }
            } else {
                howItMovedCard

                if !recurring.isEmpty {
                    recurringCard
                }
            }
        case .transfers:
            transfersCard
        case .spent, .income:
            // Without the top row, Set Aside sits under spending as it always has.
            if !hasTiles, let setAside {
                setAsideCard(setAside)
                    .id(Self.setAsideCardID)
            }

            if !categories.isEmpty {
                categoriesCard
            }

            // Only worth a card once it's spread over more than one account.
            if accountTotals.count > 1 {
                accountsCard
                    .id(Self.accountsCardID)
            }

            if !largest.isEmpty {
                largestCard
            }

            if !showsIncome, !recurring.isEmpty {
                recurringCard
            }
        }
    }

    // MARK: Top row

    struct Tile: Identifiable {
        let side: InsightsSide
        let title: LocalizedStringKey
        let symbol: String
        /// Nil is neutral: the icon in the text colour.
        let tint: Color?
        let amount: Double
        var sign = ""

        var id: String { side.rawValue }
    }

    var tiles: [Tile] {
        var tiles: [Tile] = []

        if selection == nil {
            tiles.append(Tile(side: .overview, title: "Net", symbol: "chart.line.uptrend.xyaxis", tint: nil, amount: abs(net), sign: net < -0.005 ? "−" : (net > 0.005 ? "+" : "")))
        } else {
            let balance = overview.endBalance
            tiles.append(Tile(side: .overview, title: "Balance", symbol: "building.columns", tint: nil, amount: abs(balance), sign: balance < -0.005 ? "−" : ""))
        }

        tiles.append(Tile(side: .spent, title: "Spent", symbol: "arrow.down.right", tint: Color.AlertRed, amount: spent))

        if incomeTracking {
            tiles.append(Tile(side: .income, title: "Income", symbol: "arrow.up.right", tint: Color.IncomeGreen, amount: income))
        }

        if selection != nil {
            let moved = overview.transfersNet
            tiles.append(Tile(side: .transfers, title: "Transfers", symbol: "arrow.left.arrow.right", tint: Self.transferColour, amount: abs(moved), sign: moved < -0.005 ? "−" : (moved > 0.005 ? "+" : "")))
        }

        return tiles
    }

    // Two cards share the width; more scroll, each 3/8 of it so the next one peeks in.
    @ViewBuilder
    var tileRow: some View {
        let tiles = tiles

        if tiles.count > 2 {
            let available = rowWidth > 0 ? rowWidth : UIScreen.main.bounds.width - 32
            let width = (available * 3 / 8).rounded(.down)

            ScrollViewReader { scroller in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(tiles) { tile in
                            tileView(tile)
                                .frame(width: width)
                                .id(tile.id)
                        }
                    }
                    .modifier(InsightsTileRowLayout())
                }
                .modifier(InsightsTileRowScrolling())
                // A card chosen earlier, past the edge, is brought into view.
                .onAppear {
                    if tiles.last?.side == side {
                        scroller.scrollTo(side.rawValue, anchor: .trailing)
                    }
                }
            }
            // Bleeds to the screen's edges, starting in line with the cards below.
            .padding(.horizontal, -16)
        } else {
            HStack(spacing: 10) {
                ForEach(tiles) { tile in
                    tileView(tile)
                        .frame(maxWidth: .infinity)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    func tileView(_ tile: Tile) -> some View {
        let selected = tile.side == side
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let iconColour = tile.tint ?? (selected ? Color.PrimaryBackground : Color.PrimaryText)
        let iconBackground = selected ? Color.PrimaryBackground.opacity(0.18) : (tile.tint ?? Color.PrimaryText).opacity(tile.tint == nil ? 0.08 : 0.18)

        return Button {
            if !selected {
                onSide(tile.side)
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: tile.symbol)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(iconColour)
                    .frame(width: 28, height: 28)
                    .background(iconBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(tile.title)
                        .font(.app(.footnote, weight: .semibold))
                        .foregroundColor(selected ? Color.PrimaryBackground.opacity(0.7) : Color.SubtitleText)
                        .lineLimit(1)

                    InsightsAmountText(amount: tile.amount, sign: tile.sign, formatter: formatter, font: .app(.headline, weight: .bold), colour: selected ? Color.PrimaryBackground : Color.PrimaryText)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.PrimaryText : Color.SettingsBackground, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: Chart

    var chartCard: some View {
        InsightsCard {
            VStack(alignment: .leading, spacing: 0) {
                chart

                // Both sides keep to one line; the change label never gives way.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let footer {
                        footer
                            .font(.app(.subheadline, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else {
                        // Holds the row's height.
                        Text(verbatim: " ")
                            .font(.app(.subheadline, weight: .medium))
                            .accessibilityHidden(true)
                    }

                    Spacer(minLength: 0)

                    if let footerChange {
                        footerChange
                            .layoutPriority(1)
                    }
                }
                .padding(.top, 14)

                if side == .spent || side == .income {
                    ConversionNote(report: amountReport)
                        .padding(.top, 4)
                }
            }
            .padding(16)
        }
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: InsightsRowWidthKey.self, value: proxy.size.width)
            }
        }
        .onPreferenceChange(InsightsRowWidthKey.self) { width in
            if abs(width - rowWidth) > 0.5 {
                rowWidth = width
            }
        }
    }

    @ViewBuilder
    var chart: some View {
        switch side {
        case .spent, .income:
            InsightsBarChart(buckets: buckets, average: average, colour: showsIncome ? Color.IncomeGreen : Color.PrimaryText, formatter: formatter) { bucket in
                onSelect(.bucket(bucket.date, income: showsIncome))
            }
            .id("\(period.start.timeIntervalSince1970)-\(side.rawValue)")
        case .overview:
            InsightsNetBarChart(buckets: buckets, values: overview.bars, formatter: formatter)
                .id("\(period.start.timeIntervalSince1970)-\(side.rawValue)")
        case .transfers:
            InsightsSplitChart(buckets: buckets, incoming: overview.transfersIn, outgoing: overview.transfersOut, formatter: formatter)
                .id("\(period.start.timeIntervalSince1970)-\(side.rawValue)")
        }
    }

    var footer: Text? {
        switch side {
        case .overview:
            if selection != nil {
                let moved = overview.endBalance - overview.startBalance
                return periodChange(signed(moved))
                    .foregroundColor(moved > 0.005 ? Color.IncomeGreen : Color.SubtitleText)
            }
            guard income > 0 else {
                return Text("No income this period").foregroundColor(Color.SubtitleText)
            }
            let percent = Int((abs(net) / income * 100).rounded())
            return (net >= 0 ? Text("Kept \(percent)% of income") : Text("Spent \(percent)% more than earned"))
                .foregroundColor(Color.SubtitleText)
        case .spent, .income:
            return summary?.foregroundColor(Color.SubtitleText)
        case .transfers:
            let incoming = overview.transfersIn.reduce(0, +)
            let outgoing = overview.transfersOut.reduce(0, +)
            return Text("\(formatter.rounded(incoming)) in · \(formatter.rounded(outgoing)) out")
                .foregroundColor(Color.SubtitleText)
        }
    }

    var footerChange: InsightsChangeLabel? {
        switch side {
        case .overview:
            guard selection == nil, let netChangePercent else { return nil }
            return InsightsChangeLabel(percent: netChangePercent, comparison: period.comparisonLabel, increaseIsGood: true)
        case .spent, .income:
            guard let changePercent else { return nil }
            return InsightsChangeLabel(percent: changePercent, comparison: period.comparisonLabel, increaseIsGood: showsIncome)
        case .transfers:
            return nil
        }
    }

    // Income has no forecast, so its average sits where spending's forecast does.
    var summary: Text? {
        if showsIncome {
            return amount == 0 ? Text("No income this period") : Text("avg ") + Text(verbatim: formatter.rounded(average))
        }
        if let projection {
            return Text("~\(formatter.rounded(projection.amount)) forecasted")
        }
        return amount == 0 ? Text("No spending in this period") : nil
    }

    func signed(_ amount: Double) -> String {
        (amount < -0.005 ? "−" : (amount > 0.005 ? "+" : "")) + formatter.string(abs(amount))
    }

    /// "+$120.00 this month", or "in Nov" for a period that's over.
    func periodChange(_ amount: String) -> Text {
        guard period.isCurrent else {
            return Text("\(amount) in \(period.shortLabel)")
        }
        if period.type == 1 {
            return Text("\(amount) this week")
        } else if period.type == 3 {
            return Text("\(amount) this year")
        } else {
            return Text("\(amount) this month")
        }
    }

    // MARK: Without income tracking

    // Pace and comparison share a footer row; either one alone sits beside the title instead.
    var topCard: some View {
        let summary = summary
        let labelCount = (summary == nil ? 0 : 1) + (changePercent == nil ? 0 : 1)
        let hasFooter = labelCount == 2

        return InsightsCard {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        InsightsCardTitle("Spent")
                            .layoutPriority(1)

                        Spacer(minLength: 0)

                        if !hasFooter {
                            topLabels(summary: summary)
                        }
                    }

                    InsightsAmountText(amount: amount, formatter: formatter, font: .app(.largeTitle, weight: .semibold))

                    ConversionNote(report: amountReport)
                }

                InsightsBarChart(buckets: buckets, average: average, colour: Color.PrimaryText, formatter: formatter) { bucket in
                    onSelect(.bucket(bucket.date, income: false))
                }
                .id("\(period.start.timeIntervalSince1970)-spent")
                .padding(.top, 12)

                if hasFooter {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        topLabels(summary: summary)
                    }
                    .padding(.top, 14)
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder
    func topLabels(summary: Text?) -> some View {
        if let summary {
            summary
                .font(.app(.subheadline, weight: .medium))
                .foregroundColor(Color.SubtitleText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }

        if summary != nil && changePercent != nil {
            Spacer(minLength: 0)
        }

        if let changePercent {
            InsightsChangeLabel(percent: changePercent, comparison: period.comparisonLabel, increaseIsGood: false)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
        }
    }

    // MARK: Net

    /// Net, by where it ended up: kept in everyday accounts, put into goals, or paid off debts.
    var whereItWentCard: some View {
        let parts: [(title: LocalizedStringKey, amount: Double, colour: Color)] = [
            ("Kept in accounts", overview.kept, Self.keptColour),
            ("Set Aside", overview.setAside, Self.setAsideColour),
            ("Paid off debt", overview.paidOff, Self.paidOffColour)
        ]
        let positive = parts.filter { $0.amount > 0.005 }
        let positiveTotal = positive.reduce(0) { $0 + $1.amount }

        return InsightsCard {
            VStack(alignment: .leading, spacing: 0) {
                InsightsCardTitle("Where it went")

                if positiveTotal > 0 {
                    InsightsShareBar(segments: positive.enumerated().map { index, part in
                        InsightsShareBar.Segment(id: "\(index)", share: part.amount / positiveTotal, colour: part.colour)
                    })
                    .padding(.top, 12)
                }

                VStack(spacing: 12) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                        HStack(spacing: 10) {
                            Circle()
                                .fill(part.colour)
                                .frame(width: 10, height: 10)
                                .accessibilityHidden(true)

                            Text(part.title)
                                .font(.app(.body, weight: .medium))
                                .foregroundColor(Color.PrimaryText)
                                .lineLimit(1)

                            Spacer(minLength: 8)

                            if part.amount > 0.005, positiveTotal > 0 {
                                Text(verbatim: "\(Int((part.amount / positiveTotal * 100).rounded()))%")
                                    .font(.app(.subheadline, weight: .medium))
                                    .foregroundColor(Color.SubtitleText)
                                    .lineLimit(1)
                            }

                            Text(signed(part.amount))
                                .font(.app(.body, weight: .medium))
                                .foregroundColor(Color.PrimaryText)
                                .monospacedDigit()
                                .lineLimit(1)
                                .layoutPriority(1)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.top, 14)
            }
            .padding(16)
        }
    }

    /// Everyday accounts' balances, and what each moved by.
    var balancesCard: some View {
        let total = overview.balances.reduce(0) { $0 + $1.balance }
        let moved = overview.balances.reduce(0) { $0 + $1.change }

        return InsightsCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    InsightsCardTitle("Balances")
                        .layoutPriority(1)

                    Spacer(minLength: 0)

                    if abs(moved) >= 0.005 {
                        periodChange(signed(moved))
                            .font(.app(.subheadline, weight: .medium))
                            .foregroundColor(moved > 0 ? Color.IncomeGreen : Color.SubtitleText)
                            .lineLimit(1)
                    }
                }

                InsightsAmountText(amount: abs(total), sign: total < -0.005 ? "−" : "", formatter: formatter, font: .app(.title2, weight: .semibold))
                    .padding(.top, 6)

                VStack(spacing: 12) {
                    ForEach(overview.balances) { row in
                        balanceRow(row) {
                            if abs(row.change) >= 0.005 {
                                periodChange(signed(row.change))
                                    .foregroundColor(row.change > 0 ? Color.IncomeGreen : Color.SubtitleText)
                            } else {
                                Text("No change")
                                    .foregroundColor(Color.SubtitleText)
                            }
                        }
                    }
                }
                .padding(.top, 16)
            }
            .padding(16)
        }
    }

    /// What went to debts this period, and what each still has left.
    var debtsCard: some View {
        InsightsCard {
            VStack(alignment: .leading, spacing: 0) {
                InsightsCardTitle("Paid off")

                InsightsAmountText(amount: abs(overview.paidOff), sign: overview.paidOff < -0.005 ? "−" : "", formatter: formatter, font: .app(.title2, weight: .semibold))
                    .padding(.top, 6)

                VStack(spacing: 12) {
                    ForEach(overview.debts) { row in
                        balanceRow(row, amount: signed(row.change)) {
                            if row.balance < -0.005 {
                                Text("\(formatter.string(abs(row.balance))) left")
                                    .foregroundColor(Color.SubtitleText)
                            } else {
                                Text("Paid off")
                                    .foregroundColor(Color.SubtitleText)
                            }
                        }
                    }
                }
                .padding(.top, 14)
            }
            .padding(16)
        }
    }

    func balanceRow<Subtitle: View>(_ row: InsightsBalanceRow, amount: String? = nil, @ViewBuilder subtitle: () -> Subtitle) -> some View {
        HStack(spacing: 12) {
            InsightsSymbolTile(symbol: row.choice.symbol)

            VStack(alignment: .leading, spacing: 2) {
                Text(row.choice.name)
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)

                subtitle()
                    .font(.app(.subheadline, weight: .medium))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(amount ?? ((row.balance < -0.005 ? "−" : "") + formatter.string(abs(row.balance))))
                .font(.app(.body, weight: .medium))
                .foregroundColor(Color.PrimaryText)
                .monospacedDigit()
                .lineLimit(1)
                .layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }

    /// What went into goals this period, as a share of income, then each goal.
    func setAsideCard(_ setAside: InsightsSetAside) -> some View {
        InsightsCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    InsightsCardTitle("Set Aside")
                        .layoutPriority(1)

                    Spacer(minLength: 0)

                    if incomeTracking, income > 0, setAside.total > 0 {
                        Text("\(Int((setAside.total / income * 100).rounded()))% of income")
                            .font(.app(.subheadline, weight: .medium))
                            .foregroundColor(Color.SubtitleText)
                            .lineLimit(1)
                    }
                }

                InsightsAmountText(amount: abs(setAside.total), sign: setAside.total < 0 ? "−" : "", formatter: formatter, font: .app(.title2, weight: .semibold))
                    .padding(.top, 6)

                if setAside.goals.isEmpty {
                    Text("Nothing put into goals in this period")
                        .font(.app(.subheadline, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .padding(.top, 8)
                } else {
                    VStack(spacing: 10) {
                        ForEach(setAside.goals) { goal in
                            HStack(spacing: 10) {
                                AccountIconView(symbol: goal.account.wrappedSymbol)
                                    .font(.app(.body, weight: .semibold))
                                    .foregroundColor(Color.SubtitleText)
                                    .frame(width: 24)

                                Text(goal.account.wrappedName)
                                    .font(.app(.body, weight: .medium))
                                    .foregroundColor(Color.PrimaryText)
                                    .lineLimit(1)

                                Spacer(minLength: 8)

                                Text((goal.amount < 0 ? "−" : "") + formatter.string(abs(goal.amount)))
                                    .font(.app(.body, weight: .medium))
                                    .foregroundColor(Color.SubtitleText)
                                    .monospacedDigit()
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.top, 14)
                }
            }
            .padding(16)
        }
    }

    // MARK: One account

    /// From the balance at the start of the period to the one at its end.
    var howItMovedCard: some View {
        InsightsCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    InsightsCardTitle("How it moved")
                        .layoutPriority(1)

                    Spacer(minLength: 0)

                    let moved = overview.endBalance - overview.startBalance
                    if abs(moved) >= 0.005 {
                        periodChange(signed(moved))
                            .font(.app(.subheadline, weight: .medium))
                            .foregroundColor(moved > 0 ? Color.IncomeGreen : Color.SubtitleText)
                            .lineLimit(1)
                    }
                }

                VStack(spacing: 14) {
                    movedRow("Starting balance", amount: (overview.startBalance < -0.005 ? "−" : "") + formatter.string(abs(overview.startBalance)), symbol: "minus", tint: nil)

                    if incomeTracking || overview.income > 0.005 {
                        movedRow("Income", amount: signed(overview.income), symbol: "arrow.up.right", tint: Color.IncomeGreen, amountColour: Color.IncomeGreen)
                    }

                    movedRow("Spent", amount: signed(-overview.spent), symbol: "arrow.down.right", tint: Color.AlertRed)

                    movedRow("Transfers", amount: signed(overview.transfersNet), symbol: "arrow.left.arrow.right", tint: Self.transferColour)
                }
                .padding(.top, 14)

                Divider()
                    .padding(.vertical, 12)

                movedRow("Ending balance", amount: (overview.endBalance < -0.005 ? "−" : "") + formatter.string(abs(overview.endBalance)), symbol: "equal", tint: nil, bold: true)
            }
            .padding(16)
        }
    }

    func movedRow(_ title: LocalizedStringKey, amount: String, symbol: String, tint: Color?, amountColour: Color = .PrimaryText, bold: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(tint ?? Color.SubtitleText)
                .frame(width: 28, height: 28)
                .background((tint ?? Color.PrimaryText).opacity(tint == nil ? 0.07 : 0.18), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)

            Text(title)
                .font(.app(.body, weight: bold ? .semibold : .medium))
                .foregroundColor(Color.PrimaryText)
                .lineLimit(1)

            Spacer(minLength: 8)

            Text(amount)
                .font(.app(.body, weight: bold ? .bold : .medium))
                .foregroundColor(amountColour)
                .monospacedDigit()
                .lineLimit(1)
                .layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }

    /// Each transfer in or out of the account, newest first, with the account on its other side.
    var transfersCard: some View {
        InsightsCard {
            VStack(alignment: .leading, spacing: 0) {
                InsightsCardTitle("Transfers")

                if overview.transfers.isEmpty {
                    Text("No transfers in this period")
                        .font(.app(.subheadline, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .padding(.top, 8)
                } else {
                    VStack(spacing: 12) {
                        ForEach(overview.transfers.prefix(20)) { transfer in
                            transferRow(transfer)
                        }
                    }
                    .padding(.top, 14)
                }
            }
            .padding(16)
        }
    }

    func transferRow(_ transfer: InsightsTransferRow) -> some View {
        HStack(spacing: 12) {
            InsightsSymbolTile(symbol: transfer.other?.symbol ?? "arrow.left.arrow.right")

            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if let other = transfer.other {
                        transfer.amount > 0 ? Text("From \(other.name)") : Text("To \(other.name)")
                    } else {
                        Text("Transfer")
                    }
                }
                .font(.app(.body, weight: .medium))
                .foregroundColor(Color.PrimaryText)
                .lineLimit(1)

                Text(CachedFormatter.date(template: "dMMM").string(from: transfer.date))
                    .font(.app(.subheadline, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(signed(transfer.amount))
                .font(.app(.body, weight: .medium))
                .foregroundColor(transfer.amount > 0 ? Color.IncomeGreen : Color.PrimaryText)
                .monospacedDigit()
                .lineLimit(1)
                .layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Spent and income

    var categoriesCard: some View {
        InsightsTappableCard {
            onSelect(.allCategories(income: showsIncome))
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    InsightsCardTitle("Top categories")

                    InsightsShareBar(categories: categories)
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 13)

                ForEach(categories.prefix(3)) { total in
                    InsightsCategoryRow(total: total, formatter: formatter) {
                        onSelect(.category(total.slice))
                    }
                }
            }
            .padding(.bottom, 10)
        }
    }

    // Laid out like Top categories, in greys: the card opens the breakdown, a row opens that account. The
    // breakdown is spending's, so income's card doesn't open one.
    @ViewBuilder
    var accountsCard: some View {
        if showsIncome {
            InsightsCard {
                accountsContent
            }
        } else {
            InsightsTappableCard {
                onSelect(.allAccounts)
            } content: {
                accountsContent
            }
        }
    }

    var accountsContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                InsightsCardTitle(showsIncome ? "Income by account" : "Spending by account")

                InsightsShareBar(accounts: accountTotals)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 13)

            ForEach(accountTotals.prefix(3)) { total in
                if showsIncome {
                    InsightsAccountRow(total: total, formatter: formatter, income: true)
                } else {
                    InsightsAccountRow(total: total, formatter: formatter) {
                        onSelect(.account(total.account))
                    }
                }
            }
        }
        .padding(.bottom, 10)
    }

    var largestCard: some View {
        InsightsTappableCard {
            onSelect(.largest(income: showsIncome))
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                InsightsCardTitle(showsIncome ? "Largest income" : "Largest expenses")
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 10)

                ForEach(largest, id: \.objectID) { transaction in
                    InsightsLogRow(transaction: transaction, dateFormat: "dMMM")
                }
                .padding(.horizontal, 6)
            }
            .padding(.bottom, 10)
        }
    }

    var recurringCard: some View {
        let monthly = recurring.reduce(0) { $0 + $1.monthly }

        return InsightsTappableCard {
            onSelect(.recurring)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        InsightsCardTitle("Recurring")

                        Spacer(minLength: 8)

                        Text("\(formatter.rounded(monthly * 12))/year")
                            .font(.app(.subheadline, weight: .medium))
                            .foregroundColor(Color.SubtitleText)
                            .lineLimit(1)
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        InsightsAmountText(amount: monthly, formatter: formatter, font: .app(.title2, weight: .semibold))

                        Text("/month")
                            .font(.app(.body, weight: .medium))
                            .foregroundColor(Color.SubtitleText)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)

                    ConversionNote(report: InsightsRecurringCharge.report(for: recurring))
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 10)

                ForEach(recurring.prefix(3)) { charge in
                    InsightsLogRow(transaction: charge.transaction, subtitle: charge.due)
                }
                .padding(.horizontal, 6)
            }
            .padding(.bottom, 10)
        }
    }

    init(data: InsightsDashboardData, side: InsightsSide, incomeTracking: Bool, formatter: InsightsFormatter, onSide: @escaping (InsightsSide) -> Void, onSelect: @escaping (InsightsRoute) -> Void) {
        let showsIncome = side == .income && data.incomeSide != nil
        let shown = showsIncome ? data.incomeSide ?? data.spentSide : data.spentSide
        period = data.period
        self.side = showsIncome || side != .income ? side : .spent
        self.incomeTracking = incomeTracking
        self.formatter = formatter
        self.onSide = onSide
        self.onSelect = onSelect
        self.showsIncome = showsIncome
        selection = data.selection
        buckets = shown.buckets
        amount = shown.amount
        amountReport = shown.amountReport
        spent = data.spent
        average = shown.average
        income = data.income
        net = data.net
        netChange = data.netChange
        change = shown.change
        projection = shown.projection
        overview = data.overview
        // The data can trail a save by a moment, so a record deleted in it, or synced away, is left out until
        // the totals catch up rather than drawn from a deleted object.
        categories = shown.categories.filter { $0.slice.category?.isGone != true }
        largest = shown.largest.filter { !$0.isGone }
        recurring = data.spentSide.recurring.filter { !$0.transaction.isGone }
        accountTotals = shown.accountTotals.filter { total in
            if case let .account(account) = total.account { return !account.isGone }
            return true
        }
        setAside = data.setAside.map { setAside in
            InsightsSetAside(total: setAside.total, goals: setAside.goals.filter { !$0.account.isGone })
        }
    }
}

private struct InsightsRowWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// The top row's cards snap into place on iOS 17; before it, the row just scrolls.
private struct InsightsTileRowLayout: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17, *) {
            content.scrollTargetLayout()
        } else {
            content.padding(.horizontal, 16)
        }
    }
}

private struct InsightsTileRowScrolling: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17, *) {
            content
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
        } else {
            content
        }
    }
}

/// What the dashboard shows. Each card fetches, so this is worked out when what it depends on changes, not
/// on every redraw of Insights: a menu opening or the stepper's width settling used to redo all of it.
struct InsightsDashboardData {
    /// What the top card's chart, categories and largest show for one side: spending or income.
    struct Side {
        let buckets: [InsightsBucket]
        let amount: Double
        let amountReport: ConversionReport
        let average: Double
        let change: Double?
        let projection: InsightsProjection?
        let categories: [InsightsCategoryTotal]
        let largest: [Transaction]
        let recurring: [InsightsRecurringCharge]
        let accountTotals: [InsightsAccountTotal]
    }

    let period: InsightsPeriod
    /// Both sides are worked out up front, so switching between them redraws without fetching.
    let spentSide: Side
    /// Nil without income tracking.
    let incomeSide: Side?
    let spent: Double
    let income: Double
    let net: Double
    /// Net against the last period up to the same point. Nil without income tracking, or when either is not above zero.
    let netChange: Double?
    let setAside: InsightsSetAside?
    /// The account Insights shows, or nil for every account.
    let selection: AccountChoice?
    /// Net's line and where it went across every account; one account's balance and transfers.
    let overview: InsightsOverview

    init(period: InsightsPeriod, dataController: DataController, incomeTracking: Bool, firstDay: Date?, breaksDownByAccount: Bool = false, selection: AccountChoice? = nil) {
        self.period = period
        self.selection = selection
        let accounts = InsightsAccountFilter.predicate(in: dataController)
        let span = Double(insightsAverageSpan(dataController, period: period, firstDay: firstDay))

        let spentInsights = dataController.getInsights(type: period.type, date: period.start, income: false, accounts: accounts)
        let previous = dataController.getInsights(type: period.type, date: period.shifted(by: -1).start, income: false, accounts: accounts).amount
        let expenses = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: false)
        let recurring = period.isCurrent ? InsightsRecurringCharge.make(dataController) : []
        spentSide = Side(
            buckets: InsightsBucket.make(dates: spentInsights.dates, values: spentInsights.dateDictionary, type: period.type),
            amount: spentInsights.amount,
            amountReport: spentInsights.report,
            average: spentInsights.amount / span,
            change: previous > 0 && spentInsights.amount > 0 ? (spentInsights.amount - previous) / previous : nil,
            projection: InsightsProjection.make(period: period, expenses: expenses, previous: previous, firstDay: firstDay, recurring: recurring),
            categories: InsightsCategoryTotal.make(from: expenses),
            largest: insightsLargestFirst(expenses, limit: 3),
            recurring: recurring,
            accountTotals: breaksDownByAccount ? InsightsAccountTotal.make(from: expenses) : []
        )

        if incomeTracking {
            let incomeInsights = dataController.getInsights(type: period.type, date: period.start, income: true, accounts: accounts)
            // Income has no forecast, so a period in progress compares with the last one up to the same point:
            // a salary not paid yet isn't a drop.
            let last = period.shifted(by: -1)
            let cutoff = period.isCurrent ? last.start.addingTimeInterval(Date.now.timeIntervalSince(period.start)) : period.start
            let base = insightsTransactions(dataController, from: last.start, to: cutoff, income: true).total(using: .current()).value
            let items = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: true)
            // Recurring charges are about spending, so the income side leaves them out.
            incomeSide = Side(
                buckets: InsightsBucket.make(dates: incomeInsights.dates, values: incomeInsights.dateDictionary, type: period.type),
                amount: incomeInsights.amount,
                amountReport: incomeInsights.report,
                average: incomeInsights.amount / span,
                change: base > 0 && incomeInsights.amount > 0 ? (incomeInsights.amount - base) / base : nil,
                projection: nil,
                categories: InsightsCategoryTotal.make(from: items),
                largest: insightsLargestFirst(items, limit: 3),
                recurring: [],
                accountTotals: breaksDownByAccount ? InsightsAccountTotal.make(from: items) : []
            )
        } else {
            incomeSide = nil
        }

        spent = spentInsights.amount
        income = incomeSide?.amount ?? 0
        net = income - spentInsights.amount

        // Net, like income, compares with the last period up to the same point.
        if incomeTracking {
            let last = period.shifted(by: -1)
            let cutoff = period.isCurrent ? last.start.addingTimeInterval(Date.now.timeIntervalSince(period.start)) : period.start
            let baseIncome = insightsTransactions(dataController, from: last.start, to: cutoff, income: true).total(using: .current()).value
            let baseSpent = insightsTransactions(dataController, from: last.start, to: cutoff, income: false).total(using: .current()).value
            let baseNet = baseIncome - baseSpent
            netChange = baseNet > 0 && net > 0 ? (net - baseNet) / baseNet : nil
        } else {
            netChange = nil
        }

        let buckets = spentSide.buckets
        let incomeValues = incomeSide?.buckets.map(\.value) ?? []
        let netPerBucket = buckets.indices.map { index in
            (index < incomeValues.count ? incomeValues[index] : 0) - buckets[index].value
        }
        overview = InsightsOverview.make(dataController, period: period, dates: buckets.map(\.date), netPerBucket: netPerBucket, selection: selection)
        // Across every account only: what moved into goals isn't one account's.
        setAside = InsightsAccountFilter.selection.isEmpty ? InsightsSetAside.make(dataController, from: period.start, to: period.queryEnd) : nil
    }
}

/// What Insights' top row has selected, kept between launches. Overview is Net across every account and Balance
/// in one, so the choice carries between them.
enum InsightsSide: String {
    case overview
    case spent
    case income
    case transfers

    static let key = "insightsSide"

    /// What a saved choice shows. Without income tracking every account is spending alone, as before; income needs
    /// income tracking, and transfers one account.
    static func resolved(_ key: String, incomeTracking: Bool, account: Bool) -> InsightsSide {
        let side = InsightsSide(rawValue: key) ?? .overview
        if !incomeTracking, !account {
            return .spent
        }
        if side == .income, !incomeTracking {
            return .overview
        }
        if side == .transfers, !account {
            return .overview
        }
        return side
    }
}

/// An account's balance at the end of a period, and how much it moved in it.
struct InsightsBalanceRow: Identifiable {
    let choice: AccountChoice
    let balance: Double
    let change: Double

    var id: String { choice.key }
}

/// One transfer in or out of the account Insights shows, with the account on its other side.
struct InsightsTransferRow: Identifiable {
    let id: NSManagedObjectID
    let other: AccountChoice?
    let date: Date
    /// Positive came in.
    let amount: Double
}

/// Balances in a period. Every transaction, transfers included, counts towards its account's balance, so what
/// accounts moved by adds up to income less spending: across every account, that's where net went.
struct InsightsOverview {
    /// Every account: net so far at the end of each bucket, for buckets up to now; later ones are zero.
    var bars: [Double] = []
    // Every account: net's parts, by kind of account.
    var kept = 0.0
    var setAside = 0.0
    var paidOff = 0.0
    var balances: [InsightsBalanceRow] = []
    var debts: [InsightsBalanceRow] = []
    // One account.
    var startBalance = 0.0
    var endBalance = 0.0
    var income = 0.0
    var spent = 0.0
    var transfersIn: [Double] = []
    var transfersOut: [Double] = []
    var transfers: [InsightsTransferRow] = []

    var transfersNet: Double {
        transfersIn.reduce(0, +) - transfersOut.reduce(0, +)
    }

    static func make(_ dataController: DataController, period: InsightsPeriod, dates: [Date], netPerBucket: [Double], selection: AccountChoice?) -> InsightsOverview {
        let converter = CurrencyConverter.current()
        let end = period.queryEnd
        var overview = InsightsOverview()

        func signed(_ transactions: [Transaction]) -> Double {
            transactions.total(using: converter, signed: true).value
        }

        func bucket(of date: Date) -> Int? {
            guard let first = dates.first, date >= first else { return nil }
            return dates.lastIndex { $0 <= date }
        }

        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        var predicates = [NSPredicate(format: "%K < %@", #keyPath(Transaction.date), end as NSDate)]
        if let selection {
            predicates.append(selection.predicate)
        }
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        request.relationshipKeyPathsForPrefetching = ["account"]
        let everything = dataController.results(for: request)
        let inPeriod = everything.filter { $0.wrappedDate >= period.start }

        guard let selection else {
            let elapsed = dates.filter { $0 <= end }.count
            var running = 0.0
            overview.bars = netPerBucket.enumerated().map { index, value in
                guard index < elapsed else { return 0 }
                running += value
                return running
            }

            let totals = Dictionary(grouping: everything) { AccountBalancesSummary.key(for: $0) }.mapValues(signed)
            let changes = Dictionary(grouping: inPeriod) { AccountBalancesSummary.key(for: $0) }.mapValues(signed)

            func row(_ choice: AccountChoice) -> InsightsBalanceRow {
                InsightsBalanceRow(choice: choice, balance: (totals[choice.key] ?? 0) + (choice.account?.startingBalance ?? 0), change: changes[choice.key] ?? 0)
            }

            let everyday = ([AccountChoice.main] + dataController.accounts(of: .everyday).map(AccountChoice.account)).map(row)
            let goals = dataController.accounts(of: .goal).map { row(.account($0)) }
            let debts = dataController.accounts(of: .debt).map { row(.account($0)) }

            overview.kept = everyday.reduce(0) { $0 + $1.change }
            overview.setAside = goals.reduce(0) { $0 + $1.change }
            overview.paidOff = debts.reduce(0) { $0 + $1.change }
            overview.balances = everyday.filter { abs($0.balance) >= 0.005 || abs($0.change) >= 0.005 }
            overview.debts = debts.filter { abs($0.change) >= 0.005 || ($0.choice.account?.closedAt == nil && $0.balance < -0.005) }
            return overview
        }

        overview.startBalance = signed(everything.filter { $0.wrappedDate < period.start }) + (selection.account?.startingBalance ?? 0)
        overview.endBalance = signed(everything) + (selection.account?.startingBalance ?? 0)

        overview.transfersIn = Array(repeating: 0.0, count: dates.count)
        overview.transfersOut = Array(repeating: 0.0, count: dates.count)
        var legs: [(transaction: Transaction, amount: Double)] = []

        for transaction in inPeriod {
            let amount = signed([transaction])
            if transaction.transferID != nil {
                legs.append((transaction, amount))
                if let index = bucket(of: transaction.wrappedDate) {
                    if amount > 0 {
                        overview.transfersIn[index] += amount
                    } else {
                        overview.transfersOut[index] -= amount
                    }
                }
            } else if amount > 0 {
                overview.income += amount
            } else {
                overview.spent -= amount
            }
        }


        // The account on each transfer's other side.
        let ids = legs.compactMap(\.transaction.transferID)
        var others: [UUID: AccountChoice] = [:]
        if !ids.isEmpty {
            let otherSide: NSFetchRequest<Transaction> = Transaction.fetchRequest()
            otherSide.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                NSPredicate(format: "%K IN %@", #keyPath(Transaction.transferID), ids as NSArray),
                NSCompoundPredicate(notPredicateWithSubpredicate: selection.predicate)
            ])
            for leg in dataController.results(for: otherSide) {
                if let id = leg.transferID, others[id] == nil {
                    others[id] = AccountChoice(leg.account)
                }
            }
        }

        overview.transfers = legs
            .map { InsightsTransferRow(id: $0.transaction.objectID, other: $0.transaction.transferID.flatMap { others[$0] }, date: $0.transaction.wrappedDate, amount: $0.amount) }
            .sorted { $0.date > $1.date }
        return overview
    }
}

/// What moved into goals in a period, less what came back out: transfers only, so spending from a goal isn't
/// counted here (it's spending). Nil without any goals.
struct InsightsSetAside {
    struct Goal: Identifiable {
        let account: Account
        let amount: Double

        var id: NSManagedObjectID { account.objectID }
    }

    let total: Double
    let goals: [Goal]

    static func make(_ dataController: DataController, from start: Date, to end: Date) -> InsightsSetAside? {
        guard !dataController.accounts(of: .goal).isEmpty else { return nil }

        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), start as CVarArg),
            NSPredicate(format: "%K < %@", #keyPath(Transaction.date), end as CVarArg),
            NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg),
            NSPredicate(format: "%K != nil", #keyPath(Transaction.transferID)),
            NSPredicate(format: "account.kind == %d", AccountKind.goal.rawValue)
        ])

        let converter = CurrencyConverter.current()
        var byGoal: [NSManagedObjectID: (account: Account, amount: Double)] = [:]

        for leg in dataController.results(for: request) {
            guard let account = leg.account, !account.isGone else { continue }
            // Between two goals, it was already set aside.
            if let other = leg.transferCounterpart?.account, other.isGoal { continue }

            let amount = converter.amountInBreakdown(of: leg.money)
            byGoal[account.objectID, default: (account, 0)].amount += leg.income ? amount : -amount
        }

        let goals = byGoal.values
            .filter { abs($0.amount) >= 0.005 }
            .sorted { $0.amount > $1.amount }
            .map { Goal(account: $0.account, amount: $0.amount) }

        return InsightsSetAside(total: goals.reduce(0) { $0 + $1.amount }, goals: goals)
    }
}

// MARK: - Building blocks

struct InsightsCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct InsightsCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.PrimaryText.opacity(configuration.isPressed ? 0.05 : 0))
                    .allowsHitTesting(false)
            }
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

// Rows inside keep their own buttons; tapping anywhere else on the card opens its sheet.
struct InsightsTappableCard<Content: View>: View {
    let action: () -> Void
    let content: Content

    init(action: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.action = action
        self.content = content()
    }

    var body: some View {
        Button(action: action) {
            InsightsCard {
                content
            }
        }
        .buttonStyle(InsightsCardButtonStyle())
    }
}

struct InsightsCategoryTile: View {
    let slice: CategorySlice
    var large = false

    var body: some View {
        EmojiLogView(category: slice.category, income: slice.income, future: false, huge: large)
            .fixedSize(horizontal: true, vertical: true)
            .accessibilityHidden(true)
    }
}

enum InsightsSavingsText {
    static func text(income: Double, spent: Double) -> Text {
        guard income > 0 else { return Text("No income this period") }

        let kept = (income - spent) / income
        let percent = Int((abs(kept) * 100).rounded())

        if kept >= 0 {
            var highlight = AttributedString(localized: "\(percent)%")
            highlight.foregroundColor = Color.IncomeGreen
            highlight.font = .app(.body, weight: .semibold)
            return Text(AttributedString(localized: "You kept \(highlight) of income"))
        } else {
            var highlight = AttributedString(localized: "\(percent)% more")
            highlight.foregroundColor = Color.AlertRed
            highlight.font = .app(.body, weight: .semibold)
            return Text(AttributedString(localized: "You spent \(highlight) than you earned"))
        }
    }
}

struct InsightsChangeLabel: View {
    let percent: Int
    let comparison: LocalizedStringKey
    var increaseIsGood = false

    var tint: Color {
        (percent > 0) == increaseIsGood ? Color.IncomeGreen : Color.AlertRed
    }

    var body: some View {
        (Text(Image(systemName: percent > 0 ? "arrow.up" : "arrow.down")).fontWeight(.semibold) + Text(" \(abs(percent))%"))
            .font(.app(.subheadline, weight: .medium))
            .foregroundColor(tint)
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(percent > 0 ? "up \(abs(percent)) percent" : "down \(abs(percent)) percent") + Text(" ") + Text(comparison))
    }
}

struct InsightsCategoryRing: View {
    let categories: [InsightsCategoryTotal]
    let formatter: InsightsFormatter
    let caption: Text
    let onSelect: (CategorySlice) -> Void

    var body: some View {
        let shown = categories.filter { $0.share >= 0.01 }
        let shownTotal = shown.reduce(0) { $0 + $1.share }
        var cursor = 0.0
        let segments: [ArcRingSegment] = shownTotal > 0 ? shown.map { total in
            let start = cursor
            cursor += total.share / shownTotal
            return ArcRingSegment(id: total.id, start: start, end: cursor, colour: total.slice.tokenColour, label: "\(total.slice.name), \(formatter.string(total.amount))")
        } : []

        ArcRing(segments: segments, onSelect: { id in
            if let total = shown.first(where: { $0.id == id }) {
                onSelect(total.slice)
            }
        }) {
            InsightsAmountText(amount: categories.reduce(0) { $0 + $1.amount }, formatter: formatter, font: .app(.title, weight: .semibold))

            caption
                .font(.app(.subheadline, weight: .medium))
                .foregroundColor(Color.SubtitleText)
        }
    }
}

struct InsightsAccountRing: View {
    let accounts: [InsightsAccountTotal]
    let formatter: InsightsFormatter
    let onSelect: (AccountChoice) -> Void

    var body: some View {
        let shown = accounts.filter { $0.share >= 0.01 }
        let shownTotal = shown.reduce(0) { $0 + $1.share }
        var cursor = 0.0
        let segments: [ArcRingSegment] = shownTotal > 0 ? shown.map { total in
            let start = cursor
            cursor += total.share / shownTotal
            return ArcRingSegment(id: total.id, start: start, end: cursor, colour: total.shade, label: "\(total.account.name), \(formatter.string(total.amount))")
        } : []

        ArcRing(segments: segments, onSelect: { id in
            if let total = shown.first(where: { $0.id == id }) {
                onSelect(total.account)
            }
        }) {
            InsightsAmountText(amount: accounts.reduce(0) { $0 + $1.amount }, formatter: formatter, font: .app(.title, weight: .semibold))

            (Text("\(accounts.count) ") + Text(accounts.count == 1 ? "account" : "accounts"))
                .font(.app(.subheadline, weight: .medium))
                .foregroundColor(Color.SubtitleText)
        }
    }
}

struct ArcRingSegment: Identifiable {
    let id: String
    /// Where the segment starts and ends, as fractions of the whole arc.
    let start: Double
    let end: Double
    let colour: Color
    let label: String
}

/// A 70% ring open at the bottom: flat-ended segments with hairline gaps and rounded outer ends,
/// filling one after another, with an optional pace triangle on the outer edge.
struct ArcRing<Center: View>: View {
    let segments: [ArcRingSegment]
    var showsTrack = false
    var tick: Double?
    var onSelect: ((String) -> Void)?
    @ViewBuilder let center: Center

    @ScaledMetric(relativeTo: .title) private var diameter: CGFloat = 220
    @AppStorage("animated", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var animated: Bool = true
    @State private var revealed = false

    private let arc: Double = 0.7
    private let gap: CGFloat = 2
    private let lineWidth: CGFloat = 16
    private let sweep: Double = 0.8

    private var rotation: Angle {
        .degrees(90 + (1 - arc) * 180)
    }

    var body: some View {
        let size = min(diameter, 260)
        let circumference = 2 * .pi * Double(size - lineWidth) / 2
        let cap = Double(lineWidth / 2) / circumference
        let halfGap = Double(gap / 2) / circumference
        let ring = Circle().inset(by: lineWidth / 2)
        let filled = segments.last?.end ?? 0

        ZStack {
            ZStack {
                if showsTrack {
                    ring
                        .trim(from: 0, to: arc)
                        .stroke(Color.PrimaryText.opacity(0.12), style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                        .rotationEffect(rotation)
                }

                ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                    let joinsNext = index < segments.count - 1 || (showsTrack && filled < 0.999)
                    let from = segment.start * arc + (index == 0 ? 0 : halfGap)
                    let to = max(from + 0.0001, segment.end * arc - (joinsNext ? halfGap : 0))

                    ring
                        .trim(from: from, to: revealed || !animated ? to : from)
                        .stroke(segment.colour, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                        .rotationEffect(rotation)
                        .animation(animated ? .easeOut(duration: max(0.18, (segment.end - segment.start) * sweep)).delay(segment.start * sweep) : nil, value: revealed)
                        .contentShape(ring.trim(from: from, to: to).rotation(rotation).stroke(style: StrokeStyle(lineWidth: lineWidth + 12)))
                        .onTapGesture {
                            onSelect?(segment.id)
                        }
                        .allowsHitTesting(onSelect != nil)
                        .accessibilityElement()
                        .accessibilityLabel(segment.label)
                        .accessibilityAddTraits(onSelect != nil ? .isButton : [])
                }
            }
            .mask(
                ring
                    .trim(from: cap, to: arc - cap)
                    .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(rotation)
            )

            if let tick {
                let angle = rotation.degrees + min(max(tick, 0), 1) * arc * 360
                let radius = size / 2 + 1
                let radians = angle * .pi / 180

                RoundedTriangle(cornerRadius: 1.3)
                    .fill(Color.PrimaryText)
                    .frame(width: 14, height: 6.5)
                    .rotationEffect(.degrees(angle + 90))
                    .offset(x: radius * cos(radians), y: radius * sin(radians))
                    .accessibilityHidden(true)
            }

            VStack(spacing: 4) {
                center
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, lineWidth + 12)
            .minimumScaleFactor(0.6)
            .lineLimit(1)
        }
        .frame(width: size, height: size)
        .padding(.bottom, -size * 0.16)
        .frame(maxWidth: .infinity)
        // Waits a tick for the first layout to settle, as in InsightsBarChart.
        .onAppear {
            DispatchQueue.main.async {
                revealed = true
            }
        }
    }
}

struct InsightsShareBar: View {
    struct Segment: Identifiable {
        let id: String
        let share: Double
        let colour: Color
    }

    let segments: [Segment]

    private let spacing: CGFloat = 2
    private let height: CGFloat = 14

    init(segments: [Segment]) {
        self.segments = segments
    }

    init(categories: [InsightsCategoryTotal]) {
        segments = categories.map { Segment(id: $0.id, share: $0.share, colour: $0.slice.tokenColour) }
    }

    init(accounts: [InsightsAccountTotal]) {
        segments = accounts.map { Segment(id: $0.id, share: $0.share, colour: $0.shade) }
    }

    var body: some View {
        let shown = segments.filter { $0.share >= 0.01 }
        let shownTotal = shown.reduce(0) { $0 + $1.share }

        GeometryReader { proxy in
            let available = proxy.size.width - spacing * CGFloat(max(0, shown.count - 1))

            HStack(spacing: spacing) {
                ForEach(shown) { segment in
                    Rectangle()
                        .fill(segment.colour)
                        .frame(width: max(6, available * segment.share / max(shownTotal, 0.0001)))
                }
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: height / 2, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// An account's spending, laid out like a category row with its grey for a tile.
struct InsightsAccountRow: View {
    let total: InsightsAccountTotal
    let formatter: InsightsFormatter
    /// A share of income rather than of spending.
    var income = false
    var action: (() -> Void)?

    var share: Int {
        Int((total.share * 100).rounded())
    }

    var body: some View {
        Group {
            if let action {
                Button(action: action) {
                    content
                }
                .buttonStyle(.plain)
            } else {
                content
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(income ? Text("\(total.account.name), \(formatter.string(total.amount)), \(share) percent of income") : Text("\(total.account.name), \(formatter.string(total.amount)), \(share) percent of spending"))
        .accessibilityAddTraits(action != nil ? .isButton : [])
    }

    var content: some View {
        HStack(spacing: 12) {
            InsightsAccountTile(total: total)

            VStack(alignment: .leading, spacing: 2) {
                Text(total.account.name)
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)

                (income ? Text("\(share)% of income") : Text("\(share)% of spending"))
                    .font(.app(.subheadline))
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            InsightsAmountText(amount: total.amount, formatter: formatter, font: .app(.body, weight: .medium))
                .layoutPriority(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

/// An account's icon on a neutral tile, the size and shape of a category's emoji tile, for rows that list accounts.
struct InsightsSymbolTile: View {
    let symbol: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.PrimaryText.opacity(0.07))

            // A hidden emoji keeps the tile the same size as a category's.
            Text("😄")
                .font(.system(.title3))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(8)
                .hidden()
                .overlay {
                    AccountIconView(symbol: symbol)
                        .font(.app(.body, weight: .bold))
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .foregroundColor(Color.PrimaryText)
                }
        }
        .fixedSize(horizontal: true, vertical: true)
        .accessibilityHidden(true)
    }
}

/// The account's icon on its grey, the size and shape of a category's emoji tile.
struct InsightsAccountTile: View {
    let total: InsightsAccountTotal
    var large = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: large ? 18 : 12, style: .continuous)
                .fill(total.shade)

            // A hidden emoji keeps the tile the same size as a category's.
            Text("😄")
                .font(.system(large ? .title : .title3))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(8)
                .hidden()
                .overlay {
                    AccountIconView(symbol: total.account.symbol)
                        .font(.app(large ? .title2 : .body, weight: .bold))
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .foregroundColor(total.iconColour)
                }
        }
        .fixedSize(horizontal: true, vertical: true)
        .accessibilityHidden(true)
    }
}

struct InsightsCategoryRow: View {
    let total: InsightsCategoryTotal
    let formatter: InsightsFormatter
    var action: (() -> Void)?

    var share: Int {
        Int((total.share * 100).rounded())
    }

    var body: some View {
        Group {
            if let action {
                Button(action: action) {
                    content
                }
                .buttonStyle(.plain)
            } else {
                content
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(total.slice.income
            ? Text(verbatim: "\(total.slice.name), \(formatter.string(total.amount)), ") + Text("\(share)% of income")
            : Text("\(total.slice.name), \(formatter.string(total.amount)), \(share) percent of spending"))
        .accessibilityAddTraits(action != nil ? .isButton : [])
    }

    var content: some View {
        HStack(spacing: 12) {
            InsightsCategoryTile(slice: total.slice)

            VStack(alignment: .leading, spacing: 2) {
                Text(total.slice.name)
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)

                (total.slice.income ? Text("\(share)% of income") : Text("\(share)% of spending"))
                    .font(.app(.subheadline))
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            InsightsAmountText(amount: total.amount, formatter: formatter, font: .app(.body, weight: .medium))
                .layoutPriority(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

struct InsightsLogRow: View {
    let transaction: Transaction
    let subtitle: String

    @AppStorage("showCents", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var showCents: Bool = true
    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var currency: String = Locale.current.currencyCode ?? "USD"
    @AppStorage("showExpenseOrIncomeSign", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var showExpenseOrIncomeSign: Bool = true

    var body: some View {
        SingleTransactionView(transaction: transaction, showCents: showCents, currency: currency, swapTimeLabel: false, future: false, showExpenseOrIncomeSign: showExpenseOrIncomeSign, subtitle: subtitle)
    }
}

extension InsightsLogRow {
    init(transaction: Transaction, dateFormat: String) {
        let dateFormatter = DateFormatter()
        // "j" only exists in templates: the locale's hour, 12- or 24-hour.
        dateFormatter.setLocalizedDateFormatFromTemplate(dateFormat)
        self.init(transaction: transaction, subtitle: dateFormatter.string(from: transaction.wrappedDate).uppercased())
    }
}

struct InsightsTallyList: View {
    let title: String
    let items: [Transaction]
    let formatter: InsightsFormatter
    var sign = ""
    var dateFormat = "dMMM"
    var emptyTitle: LocalizedStringKey = "No transactions"

    var totalText: String {
        let money = items.total(using: .current())
        return money.report.marking(sign + formatter.string(money.value))
    }

    var body: some View {
        if items.isEmpty {
            EmptyStateView(systemImage: "tray", title: emptyTitle)
                .fillsScrollViewport()
        } else {
            VStack(spacing: 0) {
                VStack(spacing: 4) {
                    HStack {
                        Text(title.uppercased())
                            .lineLimit(1)

                        Spacer()

                        Text(totalText)
                            .layoutPriority(1)
                    }
                    .font(.app(.callout, weight: .semibold))
                    .foregroundColor(Color.SubtitleText)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)

                    Line()
                        .stroke(Color.Outline, style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 4)

                ForEach(items, id: \.objectID) { transaction in
                    InsightsLogRow(transaction: transaction, dateFormat: dateFormat)
                }
            }
            .padding(.horizontal, 10)
        }
    }
}

struct InsightsBarChart: View {
    let buckets: [InsightsBucket]
    var average: Double = 0
    var colour: Color = .PrimaryText
    let formatter: InsightsFormatter
    var onSelect: ((InsightsBucket) -> Void)?

    @AppStorage("animated", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var animated: Bool = true
    @State private var revealed = false
    @ScaledMetric(relativeTo: .footnote) private var averageLabelHeight: CGFloat = 22

    private let height: CGFloat = 150
    private let labelBackground = Color.SettingsBackground

    // Headroom keeps the tallest bar off the top of its track.
    private var maxValue: Double {
        let maximum = max(buckets.map(\.value).max() ?? 0, average)
        return maximum > 0 ? maximum * 1.1 : 1
    }

    private var spacing: CGFloat {
        buckets.count > 20 ? 3 : (buckets.count > 8 ? 6 : 10)
    }

    private var radius: CGFloat {
        buckets.count > 20 ? 3 : (buckets.count > 8 ? 6 : 8)
    }

    // Dim the other bars only while the period is still running, so today stands out.
    private var emphasisesCurrent: Bool {
        buckets.contains(where: \.isCurrent)
    }

    // An average of one or two scattered days is noise, so it needs a quarter of the elapsed buckets.
    private var showsAverage: Bool {
        let withData = buckets.filter { $0.value > 0 }.count
        let elapsed = buckets.filter { !$0.isFuture }.count
        return average > 0 && withData > 1 && Double(withData) >= Double(elapsed) * 0.25
    }

    private var trackOpacity: Double {
        buckets.count > 20 ? 0.055 : 0.07
    }

    private var averageY: CGFloat {
        height - height * average / maxValue
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(Array(buckets.enumerated()), id: \.element.id) { index, bucket in
                    bar(bucket, index: index)
                }
            }
            .frame(height: height)
            .overlay(alignment: .topTrailing) {
                if showsAverage {
                    averageOverlay
                }
            }

            HStack(spacing: spacing) {
                ForEach(buckets) { bucket in
                    Text(bucket.label)
                        .font(.app(.footnote, weight: .medium))
                        .foregroundColor(bucket.isCurrent ? Color.PrimaryText : Color.SubtitleText)
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
        }
        // Revealing waits a tick so the first layout settles unanimated. On a tab's first appearance
        // onAppear runs before the page has its final frame, and revealing then would also animate the
        // bars from that provisional frame, sliding them in from off screen.
        .onAppear {
            DispatchQueue.main.async {
                revealed = true
            }
        }
    }

    // The label sits just above the line, or just below it when the line is too close to the top.
    // Its card-coloured capsule masks the bars it crosses.
    var averageOverlay: some View {
        let gap: CGFloat = 3
        let above = averageY - gap - averageLabelHeight
        let labelY = above >= 0 ? above : min(averageY + gap, height - averageLabelHeight)

        return ZStack(alignment: .topTrailing) {
            Line()
                .stroke(Color.SubtitleText, style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [3, 3]))
                .frame(height: 1)
                .offset(y: averageY)

            (Text("avg ") + Text(formatter.compact(average)).fontWeight(.semibold))
                .font(.app(.footnote, weight: .medium))
                .foregroundColor(Color.SubtitleText)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6)
                .frame(height: averageLabelHeight)
                .background(labelBackground.opacity(0.9), in: Capsule())
                .offset(y: labelY)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Average") + Text(" ") + Text(formatter.string(average)))
    }

    func bar(_ bucket: InsightsBucket, index: Int) -> some View {
        let valueHeight = bucket.value > 0 ? max(6, height * bucket.value / maxValue) : 0
        let dimmed = emphasisesCurrent && !bucket.isCurrent

        return Button {
            onSelect?(bucket)
        } label: {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.PrimaryText.opacity(bucket.isFuture ? trackOpacity / 2 : trackOpacity))

                if valueHeight > 0 {
                    RoundedRectangle(cornerRadius: min(radius, valueHeight / 2), style: .continuous)
                        .fill(colour.opacity(dimmed ? 0.7 : 1))
                        .frame(height: revealed || !animated ? valueHeight : 0)
                        .animation(animated ? .spring(response: 0.55, dampingFraction: 0.85).delay(Double(index) * 0.02) : nil, value: revealed)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The fill can never draw outside its track, whatever the animation is doing.
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(onSelect == nil || bucket.value == 0 || bucket.isFuture)
        .accessibilityLabel("\(bucket.accessibilityDate), \(formatter.string(bucket.value))")
    }
}

/// Net so far at each bucket's end: above zero in green, below it in red, on the same empty tracks as spending's chart
/// so every bucket shows. Zero sits at the bottom until a bucket goes below it.
struct InsightsNetBarChart: View {
    let buckets: [InsightsBucket]
    let values: [Double]
    let formatter: InsightsFormatter

    @AppStorage("animated", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var animated: Bool = true
    @State private var revealed = false

    private let height: CGFloat = 150

    private var spacing: CGFloat {
        buckets.count > 20 ? 3 : (buckets.count > 8 ? 6 : 10)
    }

    private var radius: CGFloat {
        buckets.count > 20 ? 3 : (buckets.count > 8 ? 6 : 8)
    }

    private var trackOpacity: Double {
        buckets.count > 20 ? 0.055 : 0.07
    }

    private var emphasisesCurrent: Bool {
        buckets.contains(where: \.isCurrent)
    }

    func value(at index: Int) -> Double {
        index < values.count ? values[index] : 0
    }

    var body: some View {
        // Headroom keeps the tallest bar off the end of its track.
        let up = max(0, values.max() ?? 0) * 1.1
        let down = max(0, -(values.min() ?? 0)) * 1.1
        let scale = up + down > 0 ? up + down : 1
        let upHeight = up + down > 0 ? height * CGFloat(up / scale) : height

        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(Array(buckets.enumerated()), id: \.element.id) { index, bucket in
                    bar(bucket, value: value(at: index), index: index, scale: scale, upHeight: upHeight)
                }
            }
            .frame(height: height)
            .overlay(alignment: .top) {
                if down > 0 {
                    Line()
                        .stroke(Color.SubtitleText.opacity(0.6), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [3, 3]))
                        .frame(height: 1)
                        .offset(y: upHeight)
                        .allowsHitTesting(false)
                }
            }

            HStack(spacing: spacing) {
                ForEach(buckets) { bucket in
                    Text(bucket.label)
                        .font(.app(.footnote, weight: .medium))
                        .foregroundColor(bucket.isCurrent ? Color.PrimaryText : Color.SubtitleText)
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
        }
        // Waits a tick for the first layout to settle, as in InsightsBarChart.
        .onAppear {
            DispatchQueue.main.async {
                revealed = true
            }
        }
    }

    func bar(_ bucket: InsightsBucket, value: Double, index: Int, scale: Double, upHeight: CGFloat) -> some View {
        let shown = abs(value) >= 0.005
        let valueHeight = shown ? max(6, height * CGFloat(abs(value) / scale)) : 0
        let dimmed = emphasisesCurrent && !bucket.isCurrent

        return ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.PrimaryText.opacity(bucket.isFuture ? trackOpacity / 2 : trackOpacity))

            if shown {
                RoundedRectangle(cornerRadius: min(radius, valueHeight / 2), style: .continuous)
                    .fill((value > 0 ? Color.IncomeGreen : Color.AlertRed).opacity(dimmed ? 0.7 : 1))
                    .frame(height: revealed || !animated ? valueHeight : 0)
                    .animation(animated ? .spring(response: 0.55, dampingFraction: 0.85).delay(Double(index) * 0.02) : nil, value: revealed)
                    // Above zero it grows up from the line; below, down from it.
                    .frame(height: value > 0 ? upHeight : height - upHeight, alignment: value > 0 ? .bottom : .top)
                    .offset(y: value > 0 ? 0 : upHeight)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(bucket.accessibilityDate), \(value < 0 ? "−" : "")\(formatter.string(abs(value)))"))
    }
}

/// Transfers in above the line and out below it, per bucket.
struct InsightsSplitChart: View {
    let buckets: [InsightsBucket]
    let incoming: [Double]
    let outgoing: [Double]
    let formatter: InsightsFormatter

    @AppStorage("animated", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var animated: Bool = true
    @State private var revealed = false

    private let half: CGFloat = 74

    private var maxValue: Double {
        let maximum = max(incoming.max() ?? 0, outgoing.max() ?? 0)
        return maximum > 0 ? maximum * 1.05 : 1
    }

    private var spacing: CGFloat {
        buckets.count > 20 ? 3 : (buckets.count > 8 ? 6 : 10)
    }

    private var radius: CGFloat {
        buckets.count > 20 ? 2 : 4
    }

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                HStack(spacing: spacing) {
                    ForEach(Array(buckets.enumerated()), id: \.element.id) { index, bucket in
                        VStack(spacing: 2) {
                            bar(index < incoming.count ? incoming[index] : 0, colour: Color.IncomeGreen, index: index, alignment: .bottom)

                            bar(index < outgoing.count ? outgoing[index] : 0, colour: Color.PrimaryText, index: index, alignment: .top)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(bucket.accessibilityDate) + Text(", ") + Text("\(formatter.string(index < incoming.count ? incoming[index] : 0)) in · \(formatter.string(index < outgoing.count ? outgoing[index] : 0)) out"))
                    }
                }

                Rectangle()
                    .fill(Color.SubtitleText.opacity(0.25))
                    .frame(height: 1)
                    .allowsHitTesting(false)
            }
            .frame(height: half * 2 + 2)

            HStack(spacing: spacing) {
                ForEach(buckets) { bucket in
                    Text(bucket.label)
                        .font(.app(.footnote, weight: .medium))
                        .foregroundColor(bucket.isCurrent ? Color.PrimaryText : Color.SubtitleText)
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
        }
        .onAppear {
            DispatchQueue.main.async {
                revealed = true
            }
        }
    }

    func bar(_ value: Double, colour: Color, index: Int, alignment: Alignment) -> some View {
        let valueHeight = value > 0 ? max(4, half * value / maxValue) : 0

        return RoundedRectangle(cornerRadius: min(radius, valueHeight / 2), style: .continuous)
            .fill(colour)
            .frame(height: revealed || !animated ? valueHeight : 0)
            .animation(animated ? .spring(response: 0.55, dampingFraction: 0.85).delay(Double(index) * 0.02) : nil, value: revealed)
            .frame(maxWidth: .infinity, minHeight: half, maxHeight: half, alignment: alignment)
    }
}

struct InsightsCashFlowChart: View {
    let points: [InsightsCashFlowPoint]
    let selected: Int?
    let formatter: InsightsFormatter
    var height: CGFloat = 64
    var onSelect: ((Int) -> Void)?

    @AppStorage("animated", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var animated: Bool = true
    @State private var revealed = false

    private var maxValue: Double {
        let maximum = points.map { max($0.income, $0.spent) }.max() ?? 0
        return maximum > 0 ? maximum * 1.1 : 1
    }

    private var barWidth: CGFloat {
        points.count > 9 ? 8 : (points.count > 6 ? 10 : 12)
    }

    // Past seven points the labels would collide, so every other one is labelled, always including the latest.
    func showsLabel(_ index: Int) -> Bool {
        points.count <= 7 || (points.count - 1 - index) % 2 == 0
    }

    // With nothing selected the slots inside the period are in focus, and the one containing today is labelled.
    func isEmphasised(_ index: Int) -> Bool {
        selected.map { $0 == index } ?? points[index].isCurrent
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                    group(point, index: index)
                }
            }
            .frame(height: height)

            HStack(spacing: 0) {
                ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                    Text(showsLabel(index) ? point.label : "")
                        .font(.app(.footnote, weight: .medium))
                        .foregroundColor(isEmphasised(index) ? Color.PrimaryText : Color.SubtitleText)
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
        }
        // Waits a tick for the first layout to settle, as in InsightsBarChart.
        .onAppear {
            DispatchQueue.main.async {
                revealed = true
            }
        }
    }

    @ViewBuilder
    func group(_ point: InsightsCashFlowPoint, index: Int) -> some View {
        let bars = ZStack(alignment: .bottom) {
            if point.hasData {
                HStack(alignment: .bottom, spacing: 3) {
                    bar(point.income, colour: Color.IncomeGreen, index: index)
                    bar(point.spent, colour: Color.PrimaryText, index: index)
                }
                .opacity(selected.map { $0 == index } ?? point.inPeriod ? 1 : 0.45)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(point.title) + Text(", ") + Text("Income") + Text(" \(formatter.string(point.income)), ") + Text("Spent") + Text(" \(formatter.string(point.spent))"))

        if let onSelect {
            Button {
                onSelect(index)
            } label: {
                bars
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(index == selected ? .isSelected : [])
        } else {
            bars
        }
    }

    func bar(_ value: Double, colour: Color, index: Int) -> some View {
        let valueHeight = value > 0 ? max(4, height * value / maxValue) : 4

        return RoundedRectangle(cornerRadius: min(4, barWidth / 2), style: .continuous)
            .fill(value > 0 ? colour : colour.opacity(0.3))
            .frame(width: barWidth, height: revealed || !animated ? valueHeight : 0)
            .animation(animated ? .spring(response: 0.55, dampingFraction: 0.85).delay(Double(index) * 0.03) : nil, value: revealed)
    }
}

// MARK: - Detail sheet

enum InsightsRoute: Identifiable, Hashable {
    case bucket(Date, income: Bool)
    case categoryBucket(CategorySlice, Date)
    case category(CategorySlice)
    case allCategories(income: Bool)
    case account(AccountChoice)
    case allAccounts
    case largest(income: Bool)
    case cashFlow
    case recurring

    var id: String {
        switch self {
        case let .bucket(date, income):
            return "bucket-\(income)-\(date.timeIntervalSince1970)"
        case let .categoryBucket(slice, date):
            return "categoryBucket-\(slice.id)-\(date.timeIntervalSince1970)"
        case let .category(slice):
            return "category-\(slice.id)"
        case let .allCategories(income):
            return "allCategories-\(income)"
        case let .account(account):
            return "account-\(account.key)"
        case .allAccounts:
            return "allAccounts"
        case let .largest(income):
            return "largest-\(income)"
        case .cashFlow:
            return "cashFlow"
        case .recurring:
            return "recurring"
        }
    }
}

struct InsightsDetailSheet: View {
    let period: InsightsPeriod
    let firstDay: Date?
    let formatter: InsightsFormatter

    @State private var path: [InsightsRoute]
    @State private var refreshID = UUID()
    @StateObject private var sheetManager = OverallTransactionManager()

    @ObservedObject var dataController = DataController.shared
    @Environment(\.dismiss) var dismiss

    private let didSave = NSManagedObjectContext.recordsDidSave

    var route: InsightsRoute {
        path.last ?? .allCategories(income: false)
    }

    var body: some View {
        if #available(iOS 16.0, *) {
            content
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.hidden)
        } else {
            content
        }
    }

    var content: some View {
        ScrollView(showsIndicators: false) {
            routeContent
                .id(refreshID)
                .padding(.top, 16)
                .padding(.bottom, 24)
        }
        .tabHeader {
            GlassSheetHeader(title: title, showsBack: path.count > 1) {
                goBack()
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sheetBackground()
        .background {
            DeleteTransactionAlert()
        }
        .diagnosedSheet("insightsEditTransaction", item: $sheetManager.toEdit, onDismiss: {
            sheetManager.toEdit = nil
        }) { transaction in
            TransactionView(toEdit: transaction)
        }
        .environmentObject(sheetManager)
        .onReceive(didSave) { _ in
            refreshID = UUID()
        }
        .sideBarSheet {
            SideBarCloseItem(isBack: path.count > 1) { goBack() }
        }
    }

    func goBack() {
        if path.count > 1 {
            withAnimation(.easeInOut(duration: 0.2)) {
                _ = path.removeLast()
            }
        } else {
            dismiss()
        }
    }

    var title: Text {
        switch route {
        case let .bucket(date, _), let .categoryBucket(_, date):
            let dateFormatter = DateFormatter()
            dateFormatter.setLocalizedDateFormatFromTemplate(period.bucketDateFormat)
            return Text(dateFormatter.string(from: date))
        case let .category(slice):
            return Text(slice.name)
        case .allCategories:
            return Text("Categories")
        case let .account(account):
            return Text(account.name)
        case .allAccounts:
            return Text("Accounts")
        case let .largest(income):
            return Text(income ? "Largest Income" : "Largest Expenses")
        case .cashFlow:
            return Text("Cash flow")
        case .recurring:
            return Text("Recurring")
        }
    }

    @ViewBuilder
    var routeContent: some View {
        switch route {
        case let .bucket(date, income):
            bucketContent(date, income: income)
        case let .categoryBucket(slice, date):
            bucketContent(date, slice: slice)
        case let .category(slice):
            categoryContent(slice)
        case let .allCategories(income):
            allCategoriesContent(income: income)
        case let .account(account):
            accountContent(account)
        case .allAccounts:
            allAccountsContent
        case let .largest(income):
            largestContent(income: income)
        case .cashFlow:
            InsightsCashFlowDetail(cashFlow: InsightsCashFlow.make(dataController, period: period, count: 12, firstDay: firstDay), formatter: formatter)
        case .recurring:
            recurringContent
        }
    }

    func ratioCaption(_ ratio: Double, monthly: Bool) -> Text? {
        guard ratio > 0 else { return nil }
        let times = ratio.formatted(.number.precision(.fractionLength(1)))
        if monthly {
            return Text("\(times)× your monthly average")
        }
        return Text("\(times)× your daily average")
    }

    func bucketContent(_ date: Date, slice: CategorySlice? = nil, income: Bool = false) -> some View {
        let end = period.bucketEnd(for: date)
        let income = slice?.income ?? income
        let items = insightsTransactions(dataController, from: date, to: end, income: income, slice: slice).sorted { $0.wrappedDate > $1.wrappedDate }
        let converter = CurrencyConverter.current()
        let total = items.total(using: converter).value
        let periodItems = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: income, slice: slice)
        let spent = periodItems.total(using: converter).value
        let average = spent / Double(insightsAverageSpan(dataController, period: period, firstDay: firstDay))
        let ratio = average > 0 ? total / average : 0
        let dateFormatter = DateFormatter()
        dateFormatter.setLocalizedDateFormatFromTemplate(period.bucketDateFormat)

        return VStack(spacing: 20) {
            InsightsSheetSummary(amount: total, formatter: formatter, caption: ratioCaption(ratio, monthly: period.type == 3))

            InsightsTallyList(title: dateFormatter.string(from: date), items: items, formatter: formatter, sign: income ? "+" : "", dateFormat: period.type == 3 ? "dMMM" : "jmm")
        }
    }

    func changeCaption(_ change: Int?, increaseIsGood: Bool) -> Text {
        guard let change else { return Text("") }
        let tint = (change > 0) == increaseIsGood ? Color.IncomeGreen : Color.AlertRed

        return Text(" · ") + (Text(Image(systemName: change > 0 ? "arrow.up" : "arrow.down")).fontWeight(.semibold) + Text(" \(abs(change))%")).foregroundColor(tint)
    }

    func categoryContent(_ slice: CategorySlice) -> some View {
        let items = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: slice.income, slice: slice)
        let converter = CurrencyConverter.current()
        let total = items.total(using: converter).value
        let allTotal = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: slice.income).total(using: converter).value
        let share = allTotal > 0 ? Int((total / allTotal * 100).rounded()) : 0

        let dates = dataController.getInsights(type: period.type, date: period.start, income: slice.income, accounts: InsightsAccountFilter.predicate(in: dataController)).dates
        var values = [Date: Double]()
        for (index, bucketStart) in dates.enumerated() {
            let bucketEnd = index + 1 < dates.count ? dates[index + 1] : period.end
            values[bucketStart] = items.filter { $0.wrappedDate >= bucketStart && $0.wrappedDate < bucketEnd }.total(using: converter).value
        }
        let buckets = InsightsBucket.make(dates: dates, values: values, type: period.type)
        let average = total / Double(insightsAverageSpan(dataController, period: period, firstDay: firstDay))
        let change = insightsCategoryChange(dataController, period: period, slice: slice, amount: total)

        return VStack(spacing: 24) {
            VStack(spacing: 12) {
                InsightsCategoryTile(slice: slice, large: true)

                InsightsSheetSummary(amount: total, formatter: formatter, caption: Text("\(share)%") + Text(" ") + Text(slice.income ? "of income" : "of spending") + changeCaption(change, increaseIsGood: slice.income))
            }

            InsightsBarChart(buckets: buckets, average: average, colour: slice.tokenColour, formatter: formatter) { bucket in
                withAnimation(.easeInOut(duration: 0.2)) {
                    path.append(.categoryBucket(slice, bucket.date))
                }
            }
            .padding(.horizontal, 20)

            InsightsTallyList(title: period.title, items: items.sorted { $0.wrappedDate > $1.wrappedDate }, formatter: formatter, sign: slice.income ? "+" : "")
        }
    }

    @ViewBuilder
    func allCategoriesContent(income: Bool) -> some View {
        let items = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: income)
        let categories = InsightsCategoryTotal.make(from: items)

        if categories.isEmpty {
            EmptyStateView(systemImage: "tray", title: "No transactions")
                .fillsScrollViewport()
        } else {
            VStack(spacing: 20) {
                InsightsCategoryRing(categories: categories, formatter: formatter, caption: Text("\(categories.count) ") + Text(categories.count == 1 ? "category" : "categories")) { slice in
                    withAnimation(.easeInOut(duration: 0.2)) {
                        path.append(.category(slice))
                    }
                }

                ConversionNote(report: items.total(using: .current()).report)

                categoryRows(categories)
            }
        }
    }

    func categoryRows(_ categories: [InsightsCategoryTotal]) -> some View {
        VStack(spacing: 0) {
                ForEach(categories) { total in
                    InsightsCategoryRow(total: total, formatter: formatter) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            path.append(.category(total.slice))
                        }
                    }
                }
            }
            .padding(.horizontal, 4)
    }

    // Spending only, like the card it opens from, coloured with the account's grey.
    func accountContent(_ account: AccountChoice) -> some View {
        let converter = CurrencyConverter.current()
        let expenses = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: false)
        let totals = InsightsAccountTotal.make(from: expenses)
        let summary = totals.first { $0.account == account } ?? InsightsAccountTotal(account: account, amount: 0, share: 0)
        let items = expenses.filter { $0.accountChoice == account }
        let share = Int((summary.share * 100).rounded())

        let dates = dataController.getInsights(type: period.type, date: period.start, income: false, accounts: InsightsAccountFilter.predicate(in: dataController)).dates
        var values = [Date: Double]()
        for (index, bucketStart) in dates.enumerated() {
            let bucketEnd = index + 1 < dates.count ? dates[index + 1] : period.end
            values[bucketStart] = items.filter { $0.wrappedDate >= bucketStart && $0.wrappedDate < bucketEnd }.total(using: converter).value
        }
        let buckets = InsightsBucket.make(dates: dates, values: values, type: period.type)
        let average = summary.amount / Double(insightsAverageSpan(dataController, period: period, firstDay: firstDay))
        let change = insightsAccountChange(dataController, period: period, account: account, amount: summary.amount)

        return VStack(spacing: 24) {
            VStack(spacing: 12) {
                InsightsAccountTile(total: summary, large: true)

                InsightsSheetSummary(amount: summary.amount, formatter: formatter, caption: Text("\(share)%") + Text(" ") + Text("of spending") + changeCaption(change, increaseIsGood: false))
            }

            InsightsBarChart(buckets: buckets, average: average, colour: summary.shade, formatter: formatter)
                .padding(.horizontal, 20)

            InsightsTallyList(title: period.title, items: items.sorted { $0.wrappedDate > $1.wrappedDate }, formatter: formatter)
        }
    }

    @ViewBuilder
    var allAccountsContent: some View {
        let expenses = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: false)
        let accounts = InsightsAccountTotal.make(from: expenses)

        if accounts.isEmpty {
            EmptyStateView(systemImage: "tray", title: "No transactions")
                .fillsScrollViewport()
        } else {
            VStack(spacing: 20) {
                InsightsAccountRing(accounts: accounts, formatter: formatter) { account in
                    withAnimation(.easeInOut(duration: 0.2)) {
                        path.append(.account(account))
                    }
                }

                ConversionNote(report: expenses.total(using: .current()).report)

                VStack(spacing: 0) {
                    ForEach(accounts) { total in
                        InsightsAccountRow(total: total, formatter: formatter) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                path.append(.account(total.account))
                            }
                        }
                    }
                }
                .padding(.horizontal, 4)
            }
        }
    }

    @ViewBuilder
    func largestContent(income: Bool) -> some View {
        let items = insightsLargestFirst(insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: income), limit: 25)

        if items.isEmpty {
            EmptyStateView(systemImage: "tray", title: "No transactions")
                .fillsScrollViewport()
        } else {
            VStack(spacing: 0) {
                ForEach(items, id: \.objectID) { transaction in
                    InsightsLogRow(transaction: transaction, dateFormat: "dMMM")
                }
            }
            .padding(.horizontal, 10)
        }
    }

    @ViewBuilder
    var recurringContent: some View {
        let charges = InsightsRecurringCharge.make(dataController)
        let monthly = charges.reduce(0) { $0 + $1.monthly }

        if charges.isEmpty {
            EmptyStateView(systemImage: "repeat", title: "No recurring transactions")
                .fillsScrollViewport()
        } else {
            VStack(spacing: 20) {
                InsightsSheetSummary(amount: monthly, formatter: formatter, caption: Text("/month"))

                ConversionNote(report: InsightsRecurringCharge.report(for: charges))

                VStack(spacing: 0) {
                    ForEach(charges) { charge in
                        InsightsLogRow(transaction: charge.transaction, subtitle: charge.subtitle)
                    }
                }
                .padding(.horizontal, 10)
            }
        }
    }

    init(route: InsightsRoute, period: InsightsPeriod, firstDay: Date?, formatter: InsightsFormatter) {
        _path = State(initialValue: [route])
        self.period = period
        self.firstDay = firstDay
        self.formatter = formatter
    }
}

struct InsightsSheetSummary<Detail: View>: View {
    let amount: Double
    let sign: String
    let formatter: InsightsFormatter
    let caption: Text?
    let detail: Detail

    var body: some View {
        VStack(spacing: 4) {
            InsightsAmountText(amount: amount, sign: sign, formatter: formatter, font: .app(.title, weight: .semibold))

            detail

            if let caption {
                caption
                    .font(.app(.subheadline, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
    }

    init(amount: Double, sign: String = "", formatter: InsightsFormatter, caption: Text?, @ViewBuilder detail: () -> Detail) {
        self.amount = amount
        self.sign = sign
        self.formatter = formatter
        self.caption = caption
        self.detail = detail()
    }
}

extension InsightsSheetSummary where Detail == EmptyView {
    init(amount: Double, sign: String = "", formatter: InsightsFormatter, caption: Text?) {
        self.init(amount: amount, sign: sign, formatter: formatter, caption: caption) {
            EmptyView()
        }
    }
}

// Finer slots open on the whole period's total; tapping a slot focuses it, and tapping it again goes back.
struct InsightsCashFlowDetail: View {
    let cashFlow: InsightsCashFlow
    let formatter: InsightsFormatter

    @ObservedObject var dataController = DataController.shared
    @EnvironmentObject var sheetManager: OverallTransactionManager

    @State private var selected: Int?

    var body: some View {
        let point = selected.flatMap { cashFlow.points.indices.contains($0) ? cashFlow.points[$0] : nil }
        let income = point?.income ?? cashFlow.income
        let spent = point?.spent ?? cashFlow.spent
        let net = income - spent
        let start = point?.start ?? cashFlow.period.start
        let end = point?.end ?? cashFlow.period.queryEnd

        VStack(spacing: 24) {
            InsightsSheetSummary(amount: abs(net), sign: net < 0 ? "−" : "+", formatter: formatter, caption: InsightsSavingsText.text(income: income, spent: spent))

            VStack(alignment: .leading, spacing: 16) {
                InsightsCashFlowChart(points: cashFlow.points, selected: selected, formatter: formatter, height: 150) { index in
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selected = !cashFlow.usesPeriods && selected == index ? nil : index
                    }
                }

                HStack(spacing: 16) {
                    legendItem("Income", amount: income, colour: Color.IncomeGreen)

                    legendItem("Spent", amount: spent, colour: Color.PrimaryText)
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 20)

            InsightsTallyList(title: point?.title ?? cashFlow.period.title, items: insightsTransactions(dataController, from: start, to: end, income: true).sorted { $0.wrappedDate > $1.wrappedDate }, formatter: formatter, sign: "+")
                .id(start)
                .padding(.top, 8)
        }
    }

    func legendItem(_ title: LocalizedStringKey, amount: Double, colour: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(colour)
                .frame(width: 8, height: 8)

            (Text(title) + Text(" ") + Text(formatter.string(amount)).foregroundColor(Color.PrimaryText))
                .font(.app(.subheadline, weight: .medium))
                .foregroundColor(Color.SubtitleText)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    init(cashFlow: InsightsCashFlow, formatter: InsightsFormatter) {
        self.cashFlow = cashFlow
        self.formatter = formatter
        _selected = State(initialValue: cashFlow.usesPeriods && !cashFlow.points.isEmpty ? cashFlow.points.count - 1 : nil)
    }
}

// MARK: - Shared

struct FilteredPeriodView: View {
    @FetchRequest<Transaction> private var transactions: FetchedResults<Transaction>
    let emptyTitle: LocalizedStringKey

    var body: some View {
        if transactions.isEmpty {
            EmptyStateView(systemImage: "calendar", title: emptyTitle)
                .fillsScrollViewport()
        } else {
            ListView(transactions: _transactions)
                .frame(maxHeight: .infinity)
        }
    }

    init(period: InsightsPeriod) {
        self.init(
            start: period.start,
            end: period.queryEnd,
            emptyTitle: period.type == 1 ? "No logs this week" : (period.type == 2 ? "No logs this month" : "No logs this year")
        )
    }

    init(start: Date, end: Date, emptyTitle: LocalizedStringKey) {
        self.emptyTitle = emptyTitle
        let predicate = NSPredicate(
            format: "%K >= %@ AND %K < %@",
            #keyPath(Transaction.date), start as CVarArg,
            #keyPath(Transaction.date), end as CVarArg
        )

        _transactions = FetchRequest<Transaction>(sortDescriptors: [
            SortDescriptor(\.day, order: .reverse),
            SortDescriptor(\.date, order: .reverse)
        ], predicate: predicate)
    }
}

struct DatePeriodBar: View {
    @Binding var selection: ChartTimeFrame
    @Binding var showMenu: Bool
    let options: [ChartTimeFrame]
    let period: InsightsPeriod
    let earliestStart: Date
    let latestStart: Date
    let onSelectStart: (Date) -> Void

    @State private var menuWidth: CGFloat = 0
    @State private var isScrubbing = false

    private func shifted(by offset: Int) -> InsightsPeriod? {
        let shifted = period.shifted(by: offset)
        guard offset == 0 || (shifted.start >= earliestStart && shifted.start <= latestStart) else { return nil }
        return shifted
    }

    var body: some View {
        HStack(spacing: 8) {
            DatePeriodMenu(selection: $selection, showMenu: $showMenu, options: options)
                .background(GeometryReader { proxy in
                    Color.clear
                        .onAppear { menuWidth = proxy.size.width }
                        .onChange(of: proxy.size.width) { menuWidth = $0 }
                })
                .opacity(isScrubbing ? 0 : 1)
                .allowsHitTesting(!isScrubbing)
                .accessibilityHidden(isScrubbing)
                .animation(.easeInOut(duration: 0.2), value: isScrubbing)

            GlassStepperCapsule(
                reservedWidth: menuWidth + 8,
                previousLabel: period.previousLabel,
                nextLabel: period.nextLabel
            ) { offset in
                shifted(by: offset)?.title
            } onStep: { offset in
                guard let shifted = shifted(by: offset) else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    onSelectStart(shifted.start)
                }
            } onScrubbingChange: { scrubbing in
                isScrubbing = scrubbing
            }
        }
    }
}

struct DatePeriodMenu: View {
    @Binding var selection: ChartTimeFrame
    @Binding var showMenu: Bool
    let options: [ChartTimeFrame]

    var body: some View {
        GlassIconButton(systemName: "calendar", accessibilityLabel: "Time frame") {
            showMenu = true
        }
        .accessibilityValue(Text(LocalizedStringKey(selection.rawValue)))
        .fixedSize()
        .popover(present: $showMenu, attributes: {
            $0.position = .absolute(originAnchor: .topLeft, popoverAnchor: .bottomLeft)
            $0.rubberBandingMode = .none
            $0.sourceFrameInset = UIEdgeInsets(top: -10, left: 0, bottom: 0, right: 0)
            $0.presentation.animation = .easeInOut(duration: 0.2)
            $0.dismissal.animation = .easeInOut(duration: 0.3)
            $0.dismissesOnTapOutside($showMenu)
        }) {
            GlassPopoverMenu {
                ForEach(options, id: \.self) { frame in
                    GlassPopoverRow(LocalizedStringKey(frame.rawValue), isSelected: frame == selection) {
                        selection = frame
                        showMenu = false
                    }
                }
            }
        }
    }
}

/// Every account, with All Accounts first; picking one scopes the whole dashboard.
struct InsightsAccountMenu: View {
    let choices: [AccountChoice]
    let selectedKey: String
    @Binding var showMenu: Bool
    let onSelect: (String) -> Void

    @State private var picked: String?

    var current: String {
        picked ?? selectedKey
    }

    var body: some View {
        GlassPopoverMenu {
            GlassPopoverRow("All Accounts", systemImage: "rectangle.stack", isSelected: current.isEmpty) {
                pick("")
            }

            Divider()
                .padding(.horizontal, 16)
                .padding(.vertical, 4)

            ForEach(choices, id: \.key) { choice in
                GlassPopoverRow(verbatim: choice.name, systemImage: AccountIcons.displayable(choice.symbol), isSelected: current == choice.key) {
                    pick(choice.key)
                }
            }
        }
    }

    func pick(_ key: String) {
        guard key != current else {
            showMenu = false
            return
        }

        // Like the time frame menu: the tick moves, then the menu closes.
        withAnimation(.easeIn(duration: 0.15)) {
            picked = key
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            showMenu = false
            withAnimation(.easeInOut(duration: 0.2)) {
                onSelect(key)
            }
        }
    }
}
