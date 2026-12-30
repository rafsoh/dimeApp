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
    // Not observed: its sync state changes on every trip to the background and back, and Insights
    // doesn't show any of it. New exchange rates and saved records arrive as notifications below.
    let dataController = DataController.shared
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
    /// A custom range, picked as the log's date filter picks one. Not kept between launches: Insights opens on the
    /// time frame picked before it.
    @State private var showsCustom = false
    @State private var customDates: ClosedRange<Date>?
    @State private var route: InsightsRoute?
    @State private var refreshID = UUID()
    @State private var dashboard: LoadedDashboard?
    /// What the top row has picked: Spent, Income or Transfers. Kept between launches.
    @AppStorage(InsightsSide.key, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var sideKey = InsightsSide.spent.rawValue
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
            showsCustom ? ChartTimeFrame.custom : ChartTimeFrame.insightsOptions.first(where: { $0.periodType == chartType }) ?? .week
        } set: { frame in
            guard let type = frame.periodType else {
                showsCustom = true
                return
            }
            showsCustom = false
            chartType = type
        }
    }

    var customDateSelection: Binding<ClosedRange<Date>> {
        Binding {
            InsightsPeriod.customSelection(customDates)
        } set: { customDates = $0 }
    }

    /// One account with a currency of its own is shown in that currency throughout; otherwise the main currency.
    var formatter: InsightsFormatter {
        InsightsFormatter(layout: CurrencyLayout.of(selectedAccount?.currency(mainCurrency: currency) ?? currency), showCents: showCents)
    }

    var currentStart: Date {
        InsightsPeriod.currentStart(type: chartType, firstDayOfMonth: firstDayOfMonth)
    }

    var earliestStart: Date {
        guard let first = transactions.first?.day else { return currentStart }
        return min(currentStart, InsightsPeriod.start(containing: first, type: chartType, firstDayOfMonth: firstDayOfMonth))
    }

    var period: InsightsPeriod {
        if showsCustom {
            return .custom(customDateSelection.wrappedValue)
        }
        return InsightsPeriod(type: chartType, start: periodStart ?? currentStart)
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
                                // A new account starts the charts over. New data for the same one updates them where
                                // they stand: replaying their entrance after a sync or a save looks like a reload.
                                .id(dashboard.key.account)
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
                        // `-insightsScroll accounts` brings the accounts card into view, `-insightsScroll setAside`
                        // the goals card, for screenshots, and `-insightsScroll largest` the Largest expenses card, for
                        // the UI tests. Only once: a second scroll could land on a test's tap and cancel it.
                        let arguments = ProcessInfo.processInfo.arguments
                        if let index = arguments.firstIndex(of: "-insightsScroll") {
                            let name = index + 1 < arguments.count ? arguments[index + 1] : ""
                            let targets = ["setAside": InsightsDashboard.setAsideCardID, "largest": InsightsDashboard.largestCardID]
                            let target = targets[name] ?? InsightsDashboard.accountsCardID
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                scroller.scrollTo(target, anchor: .center)
                            }
                        }
                    }
                    #endif
                }
                .tabBarClearance()
                .floatingAboveTabBar {
                    if showsCustom {
                        // No stepping through a custom range: the range is picked as a whole.
                        CustomDatePeriodBar(
                            selection: timeFrame,
                            showMenu: $showTimeMenu,
                            options: ChartTimeFrame.insightsOptions,
                            dates: customDateSelection,
                            firstLoggedDate: firstDay
                        )
                    } else {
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
        // Amounts in other currencies can move.
        .onReceive(NotificationCenter.default.publisher(for: ExchangeRateStore.didChangeNotification)) { _ in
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
        // Main's name and symbol, from another device.
        .onChange(of: mainAccountName) { _ in
            refreshID = UUID()
        }
        .onChange(of: mainAccountSymbol) { _ in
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
            // `-insightsSheet category|categories|accounts|account|cashFlow|recurring|largest` opens that sheet, for screenshots and UI tests.
            let arguments = ProcessInfo.processInfo.arguments

            // `-insightsSide spent|income|transfers` picks the top row's card (`-insightsIncome` is income),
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
            // `-insightsTimeFrame 4` is quarters and `5` a custom range, of the last `-insightsCustomDays` days (14 by default).
            if let index = arguments.firstIndex(of: "-insightsTimeFrame"), index + 1 < arguments.count, let value = Int(arguments[index + 1]) {
                if value == InsightsPeriod.customType {
                    showsCustom = true
                    if let index = arguments.firstIndex(of: "-insightsCustomDays"), index + 1 < arguments.count, let days = Int(arguments[index + 1]), days > 0 {
                        let today = Calendar.current.startOfDay(for: .now)
                        customDates = (Calendar.current.date(byAdding: .day, value: 1 - days, to: today) ?? today)...today
                    }
                } else {
                    chartType = value
                }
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
            } else if value == "largest" {
                route = .largest(income: income)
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

// MARK: - Period

struct InsightsPeriod: Equatable {
    let type: Int
    let start: Date
    /// A custom period's end: the day after its last. Nil for the others, which are a day, week, month, quarter or year.
    var customEnd: Date? = nil

    /// Calendar quarters: January to March, April to June and so on.
    static let quarterType = 4
    static let customType = 5

    /// A custom period, from the first day to the end of the last, as the log's date filter picks them.
    static func custom(_ dates: ClosedRange<Date>) -> InsightsPeriod {
        let calendar = Calendar.current
        let first = calendar.startOfDay(for: dates.lowerBound)
        let last = calendar.startOfDay(for: max(dates.lowerBound, dates.upperBound))
        return InsightsPeriod(type: customType, start: first, customEnd: calendar.date(byAdding: .day, value: 1, to: last) ?? last)
    }

    /// The last two weeks up to today, until a custom range is picked.
    static func customSelection(_ dates: ClosedRange<Date>?) -> ClosedRange<Date> {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        if let dates {
            return min(dates.lowerBound, today)...min(dates.upperBound, today)
        }
        let start = calendar.date(byAdding: .day, value: -13, to: today) ?? today
        return start...today
    }

    var isQuarter: Bool { type == Self.quarterType }

    var isCustom: Bool { customEnd != nil }

    /// Quarters and custom ranges, whose bars are worked out here rather than in `getInsights`.
    var hasFlexibleBars: Bool { isQuarter || isCustom }

    /// A custom range has no last one of its own, so it isn't compared with anything.
    var comparesWithPrevious: Bool { !isCustom }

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
        } else if type == quarterType {
            // Calendar quarters, whatever day the user's months start on.
            let calendar = Calendar(identifier: .gregorian)
            let parts = calendar.dateComponents([.year, .month], from: date)
            let month = ((parts.month ?? 1) - 1) / 3 * 3 + 1
            return calendar.date(from: DateComponents(year: parts.year, month: month, day: 1)) ?? date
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
        } else if type == 2 || type == Self.quarterType {
            return .month
        } else {
            return .year
        }
    }

    /// How many of `component` one period is: three months for a quarter. (Foundation can't add quarters.)
    private var step: Int {
        isQuarter ? 3 : 1
    }

    var end: Date {
        if let customEnd { return customEnd }
        if type == 2 { return monthPeriodStart(after: start) }
        return Calendar.current.date(byAdding: component, value: step, to: start) ?? start
    }

    var queryEnd: Date {
        min(end, Date.now)
    }

    var isCurrent: Bool {
        start <= Date.now && Date.now < end
    }

    /// Whole days from start to end.
    var dayCount: Int {
        max(1, Calendar.current.dateComponents([.day], from: start, to: end).day ?? 1)
    }

    func previousComparisonEnd(now: Date = .now) -> Date {
        guard now >= start, now < end else { return start }
        let previous = shifted(by: -1)
        let calendar = Calendar.current
        let elapsed = calendar.dateComponents([.day, .hour, .minute, .second, .nanosecond], from: start, to: now)
        return min(start, calendar.date(byAdding: elapsed, to: previous.start) ?? start)
    }

    /// A custom range moves by its own length.
    func shifted(by value: Int) -> InsightsPeriod {
        let calendar = Calendar.current
        if let customEnd {
            let days = dayCount * value
            return InsightsPeriod(
                type: type,
                start: calendar.date(byAdding: .day, value: days, to: start) ?? start,
                customEnd: calendar.date(byAdding: .day, value: days, to: customEnd) ?? customEnd
            )
        }
        if type == 2 {
            return InsightsPeriod(type: type, start: monthPeriodStart(after: start, months: value))
        }
        return InsightsPeriod(type: type, start: calendar.date(byAdding: component, value: value * step, to: start) ?? start)
    }

    var title: String {
        let calendar = Calendar.current

        if type == 0 {
            return CachedFormatter.date(template: "dMMMyyyy").string(from: start)
        } else if isCustom {
            // As the custom range's picker shows it.
            let last = calendar.date(byAdding: .day, value: -1, to: end) ?? start
            let endText = CachedFormatter.date(template: "dMMMyyyy").string(from: last)
            guard !calendar.isDate(start, inSameDayAs: last) else { return endText }
            let template = calendar.isDate(start, equalTo: last, toGranularity: .year) ? "dMMM" : "dMMMyyyy"
            let startText = CachedFormatter.date(template: template).string(from: start)
            return String(localized: "\(startText) – \(endText)")
        } else if isQuarter {
            // "Oct – Dec 2026"
            let last = calendar.date(byAdding: .month, value: 2, to: start) ?? start
            let startText = CachedFormatter.date(template: "MMM").string(from: start)
            let endText = CachedFormatter.date(template: "MMMyyyy").string(from: last)
            return String(localized: "\(startText) – \(endText)")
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
        } else if isQuarter {
            return "Previous quarter"
        } else if isCustom {
            return "Previous period"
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
        } else if isQuarter {
            return "Next quarter"
        } else if isCustom {
            return "Next period"
        } else {
            return "Next year"
        }
    }

    /// The period's shortest name: "W48", "Nov", "Q4", "2025".
    var name: String {
        if type == 1 {
            let week = InsightsPeriod.weekCalendar.component(.weekOfYear, from: start)
            return String(localized: "W\(week)")
        } else if isQuarter {
            return CachedFormatter.date(template: "QQQ").string(from: start)
        } else if isCustom {
            return title
        }
        return shortLabel
    }

    /// The last period's, to compare with.
    var previousName: String {
        shifted(by: -1).name
    }

    // A month that starts late in the calendar month is named after the month most of it falls in.
    var shortLabel: String {
        if type == 1 || isCustom {
            return CachedFormatter.date(template: "dMMM").string(from: start)
        } else if type == 2 {
            return CachedFormatter.date(template: "MMM").string(from: monthPeriodNamedMonth(start: start))
        } else if isQuarter {
            return CachedFormatter.date(template: "QQQyy").string(from: start)
        } else {
            return CachedFormatter.date(template: "yyyy").string(from: start)
        }
    }

    var bucketDateFormat: String {
        type == 3 ? "MMMMyyyy" : "EEEdMMM"
    }

    // MARK: Bars

    /// What a bar of the chart is.
    enum BarUnit {
        case day, week, month, year
    }

    /// A custom range up to a month has a bar a day; up to 26 weeks, a bar a week; up to two years, a bar a month;
    /// past that, a bar a year. A quarter has a bar a week.
    var barUnit: BarUnit {
        if type == 1 {
            return .day
        } else if type == 2 || isQuarter {
            return .week
        } else if isCustom {
            if dayCount <= 31 {
                return .day
            } else if dayCount <= 26 * 7 {
                return .week
            } else {
                return monthsSpanned <= 24 ? .month : .year
            }
        } else {
            return .month
        }
    }

    /// The calendar months the period touches.
    private var monthsSpanned: Int {
        let calendar = Calendar.current
        let last = end.addingTimeInterval(-1)
        let first = calendar.dateComponents([.year, .month], from: start)
        let final = calendar.dateComponents([.year, .month], from: last)
        return ((final.year ?? 0) - (first.year ?? 0)) * 12 + (final.month ?? 0) - (first.month ?? 0) + 1
    }

    /// Whether the chart's data comes in months rather than days: a year's, and a long custom range's.
    var countsMonths: Bool {
        type == 3 || (isCustom && (barUnit == .month || barUnit == .year))
    }

    /// Each bar adds up several of the data's days or months: a week's days, or a year's months.
    var barsAreGroups: Bool {
        barUnit == .week || barUnit == .year
    }

    /// A month's bars are its weeks, counted from its first day: 1–7, 8–14 and so on, the last one shorter.
    var barsAreWeeks: Bool {
        barUnit == .week
    }

    /// Amounts in the bars, only where there are few enough for them to fit: a month's weeks, or a custom range of
    /// six weeks or so. A quarter's thirteen are too thin.
    var showsBarValues: Bool {
        type == 2 || (isCustom && barUnit == .week && dayCount <= 6 * 7 + 3)
    }

    /// The start of each day or month of a quarter or custom range, which the bars are made from. A custom range
    /// counted in months starts part of the way into its first.
    var dataDates: [Date] {
        let calendar = Calendar.current
        var dates: [Date] = []
        var date = start
        while date < end {
            dates.append(date)
            if countsMonths {
                let month = calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
                date = calendar.date(byAdding: .month, value: 1, to: month) ?? end
            } else {
                date = calendar.date(byAdding: .day, value: 1, to: date) ?? end
            }
        }
        return dates
    }

    /// Which of the data's days or months each bar adds up. Weeks count from the period's first day, as a month's
    /// do; a quarter or custom range folds a last stub of three days or fewer into the week before, so a quarter
    /// always has thirteen bars.
    func barRanges(for dates: [Date]) -> [Range<Int>] {
        switch barUnit {
        case .day, .month:
            return dates.indices.map { $0 ..< $0 + 1 }
        case .week:
            var ranges = stride(from: 0, to: dates.count, by: 7).map { $0 ..< min($0 + 7, dates.count) }
            if hasFlexibleBars, ranges.count > 1, let last = ranges.last, last.count <= 3 {
                ranges.removeLast()
                ranges[ranges.count - 1] = ranges[ranges.count - 1].lowerBound ..< last.upperBound
            }
            return ranges
        case .year:
            let calendar = Calendar.current
            var ranges: [Range<Int>] = []
            for index in dates.indices {
                if let last = ranges.last, calendar.isDate(dates[last.lowerBound], equalTo: dates[index], toGranularity: .year) {
                    ranges[ranges.count - 1] = last.lowerBound ..< index + 1
                } else {
                    ranges.append(index ..< index + 1)
                }
            }
            return ranges
        }
    }

    /// Where the bar starting at `date` ends: the next bar's start, or the period's end.
    private func barEnd(for date: Date) -> Date {
        let dates = dataDates
        let starts = barRanges(for: dates).map { dates[$0.lowerBound] }
        return starts.first { $0 > date } ?? end
    }

    func bucketEnd(for date: Date) -> Date {
        if hasFlexibleBars {
            return min(barEnd(for: date), Date.now)
        }
        if barsAreWeeks {
            let next = Calendar.current.date(byAdding: .day, value: 7, to: date) ?? date
            return min(next, end, Date.now)
        }
        if type == 3 {
            // A year's bars are the user's months, which can start on any day.
            let next = yearMonthBarStarts(year: start).first { $0 > date } ?? end
            return min(next, Date.now)
        }
        let next = Calendar.current.date(byAdding: .day, value: 1, to: date) ?? date
        return min(next, Date.now)
    }

    /// The calendar month a year's bar starting on `date` is named after.
    func yearBarMonth(for date: Date) -> Date {
        let index = yearMonthBarStarts(year: start).lastIndex { $0 <= date } ?? 0
        return Calendar.current.date(byAdding: .month, value: index, to: start) ?? date
    }

    /// How many days of a bar have gone by, or months for a bar of months, for comparing it with an average.
    func elapsedDays(in date: Date) -> Int {
        let calendar = Calendar.current
        if countsMonths {
            let end = bucketEnd(for: date)
            return max(1, dataDates.filter { $0 >= date && $0 < end }.count)
        }
        let last = calendar.startOfDay(for: bucketEnd(for: date).addingTimeInterval(-1))
        return max(1, (calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: last).day ?? 0) + 1)
    }

    /// The bar's name: its day, its month, or a month's week as "1 – 7 Dec".
    func bucketTitle(for date: Date) -> String {
        if hasFlexibleBars {
            return flexibleBarTitle(for: date)
        }
        if barsAreWeeks {
            let calendar = Calendar.current
            let next = min(calendar.date(byAdding: .day, value: 7, to: date) ?? date, end)
            let last = calendar.date(byAdding: .day, value: -1, to: next) ?? date
            let formatter = CachedFormatter.date(template: "dMMM")
            if calendar.isDate(date, inSameDayAs: last) {
                return formatter.string(from: date)
            }
            let startText = formatter.string(from: date)
            let endText = formatter.string(from: last)
            return String(localized: "\(startText) – \(endText)")
        }
        return CachedFormatter.date(template: bucketDateFormat).string(from: type == 3 ? yearBarMonth(for: date) : date)
    }

    /// A day, a whole month or year by name, or else its first and last days.
    private func flexibleBarTitle(for date: Date) -> String {
        let calendar = Calendar.current
        if barUnit == .day {
            return CachedFormatter.date(template: "EEEdMMM").string(from: date)
        }
        let next = barEnd(for: date)
        let last = calendar.date(byAdding: .day, value: -1, to: next) ?? date
        let startsMonth = calendar.component(.day, from: date) == 1
        let endsMonth = calendar.component(.day, from: next) == 1
        if startsMonth, endsMonth, calendar.isDate(date, equalTo: last, toGranularity: .month) {
            return CachedFormatter.date(template: "MMMMyyyy").string(from: date)
        }
        if startsMonth, endsMonth, calendar.component(.month, from: date) == 1, calendar.component(.month, from: next) == 1,
           calendar.isDate(date, equalTo: last, toGranularity: .year) {
            return CachedFormatter.date(template: "yyyy").string(from: date)
        }
        if calendar.isDate(date, inSameDayAs: last) {
            return CachedFormatter.date(template: "dMMM").string(from: date)
        }
        let template = calendar.isDate(date, equalTo: last, toGranularity: .year) ? "dMMM" : "dMMMyyyy"
        let startText = CachedFormatter.date(template: template).string(from: date)
        let endText = CachedFormatter.date(template: template).string(from: last)
        return String(localized: "\(startText) – \(endText)")
    }

    /// The period's days or months as buckets, before they're made into bars.
    func buckets(dates: [Date], values: [Date: Double]) -> [InsightsBucket] {
        guard hasFlexibleBars else {
            return InsightsBucket.make(dates: dates, values: values, type: type)
        }
        let months = countsMonths
        let label = CachedFormatter.date(format: months ? "MMMMM" : "d")
        let spoken = CachedFormatter.date(template: months ? "MMMMyyyy" : "EEEEdMMMM")
        // A bar a day has room for every day's number up to ten days, then every seventh.
        let every = months || dates.count <= 10 ? 1 : 7
        return dates.enumerated().map { index, date in
            InsightsBucket(
                date: date,
                value: values[date] ?? 0,
                label: index % every == 0 ? label.string(from: date) : "",
                accessibilityDate: spoken.string(from: date),
                isCurrent: Calendar.current.isDate(date, equalTo: Date.now, toGranularity: months ? .month : .day)
            )
        }
    }

    /// The chart's bars from the period's days or months.
    func chartBuckets(_ buckets: [InsightsBucket]) -> [InsightsBucket] {
        guard hasFlexibleBars else {
            return barsAreWeeks ? InsightsBucket.byWeek(buckets) : buckets
        }
        guard barsAreGroups else { return buckets }

        let calendar = Calendar.current
        let ranges = barRanges(for: buckets.map(\.date))
        let spoken = CachedFormatter.date(template: "dMMMM")
        let month = CachedFormatter.date(template: "MMM")
        let year = CachedFormatter.date(template: "yyyy")

        // Weeks are labelled with the month they start, on the bar holding its first day, so a quarter reads
        // "Oct", "Nov", "Dec" under its thirteen bars.
        func holdsFirstOfMonth(_ range: Range<Int>) -> Bool {
            buckets[range].contains { calendar.component(.day, from: $0.date) == 1 }
        }

        return ranges.enumerated().map { index, range in
            let group = buckets[range]
            let first = group.first?.date ?? start
            let last = group.last?.date ?? first
            let label: String
            let accessibilityDate: String
            if barUnit == .year {
                label = year.string(from: first)
                accessibilityDate = year.string(from: first)
            } else {
                // The first bar is named after its month too, unless the next bar soon names the next one.
                let leads = index == 0 && !ranges.dropFirst().prefix(1).contains(where: holdsFirstOfMonth)
                let firstDay = buckets[range].first { calendar.component(.day, from: $0.date) == 1 }?.date
                label = firstDay.map { month.string(from: $0) } ?? (leads ? month.string(from: first) : "")
                accessibilityDate = first == last ? spoken.string(from: first) : String(localized: "\(spoken.string(from: first)) – \(spoken.string(from: last))")
            }
            return InsightsBucket(
                date: first,
                value: group.reduce(0) { $0 + $1.value },
                label: label,
                accessibilityDate: accessibilityDate,
                isCurrent: group.contains(where: \.isCurrent)
            )
        }
    }

    /// A value per day or month, added up the same way as the bars.
    func chartValues(_ values: [Double]) -> [Double] {
        if hasFlexibleBars {
            let dates = dataDates
            guard barsAreGroups, dates.count == values.count else { return values }
            return barRanges(for: dates).map { values[$0].reduce(0, +) }
        }
        guard barsAreWeeks else { return values }
        return stride(from: 0, to: values.count, by: 7).map { start in
            values[start ..< min(start + 7, values.count)].reduce(0, +)
        }
    }

    /// An average per day or month, as one per bar.
    func chartAverage(_ average: Double) -> Double {
        switch barUnit {
        case .week: return average * 7
        case .year: return average * 12
        case .day, .month: return average
        }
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

    /// A month's days, seven to a bar.
    static func byWeek(_ days: [InsightsBucket]) -> [InsightsBucket] {
        let number = DateFormatter()
        number.dateFormat = "d"
        let spoken = DateFormatter()
        spoken.setLocalizedDateFormatFromTemplate("dMMMM")

        return stride(from: 0, to: days.count, by: 7).map { start in
            let week = days[start ..< min(start + 7, days.count)]
            let first = week.first?.date ?? Date.now
            let last = week.last?.date ?? first
            let one = first == last
            let firstName = spoken.string(from: first)
            let lastName = spoken.string(from: last)
            return InsightsBucket(
                date: first,
                value: week.reduce(0) { $0 + $1.value },
                label: one ? number.string(from: first) : number.string(from: first) + "–" + number.string(from: last),
                accessibilityDate: one ? firstName : String(localized: "\(firstName) – \(lastName)"),
                isCurrent: week.contains(where: \.isCurrent)
            )
        }
    }

    static func make(dates: [Date], values: [Date: Double], type: Int) -> [InsightsBucket] {
        let labelFormatter = DateFormatter()
        labelFormatter.dateFormat = type == 1 ? "EEEEE" : (type == 2 ? "d" : "MMMMM")

        let accessibilityFormatter = DateFormatter()
        if type == 3 {
            accessibilityFormatter.dateFormat = "MMMM"
        } else {
            accessibilityFormatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        }

        // A year's bars are the user's months, starting on their own day, each named after the calendar month
        // it mostly falls in.
        let currentBar = type == 3 ? yearMonthBarIndex(of: Date.now, in: dates) : nil

        return dates.enumerated().map { index, date in
            let showsLabel = type != 2 || index % 7 == 0
            let named = type == 3 ? Calendar.current.date(byAdding: .month, value: index, to: dates[0]) ?? date : date
            return InsightsBucket(
                date: date,
                value: values[date] ?? 0,
                label: showsLabel ? labelFormatter.string(from: named) : "",
                accessibilityDate: accessibilityFormatter.string(from: named),
                isCurrent: type == 3 ? currentBar == index : Calendar.current.isDate(date, inSameDayAs: Date.now)
            )
        }
    }
}

/// One category's transactions, those without a category, or a group's (all of its categories').
enum CategorySlice: Hashable {
    case categorised(Category)
    case uncategorised(income: Bool)
    /// A group and the categories it held when it was picked.
    case group(CategoryGroup, members: [Category])

    /// A transaction's own slice: its category, never a group, so totals keep their keys.
    init(_ transaction: Transaction) {
        if let category = transaction.category {
            self = .categorised(category)
        } else {
            self = .uncategorised(income: transaction.income)
        }
    }

    /// The category, for a category slice. Nil for No Category and for a group.
    var category: Category? {
        if case let .categorised(category) = self { return category }
        return nil
    }

    var group: CategoryGroup? {
        if case let .group(group, _) = self { return group }
        return nil
    }

    /// The categories whose transactions this slice holds.
    var members: [Category] {
        switch self {
        case let .categorised(category): return [category]
        case .uncategorised: return []
        case let .group(_, members): return members
        }
    }

    var isUncategorised: Bool {
        if case .uncategorised = self { return true }
        return false
    }

    var income: Bool {
        switch self {
        case let .categorised(category): return category.income
        case let .uncategorised(income): return income
        case let .group(group, _): return group.income
        }
    }

    var id: String {
        switch self {
        case let .categorised(category): return category.objectID.uriRepresentation().absoluteString
        case let .uncategorised(income): return income ? "uncategorised-income" : "uncategorised"
        case let .group(group, _): return group.objectID.uriRepresentation().absoluteString
        }
    }

    var name: String {
        switch self {
        case let .categorised(category): return category.wrappedName
        case .uncategorised: return Uncategorised.name
        case let .group(group, _): return group.wrappedName
        }
    }

    var tokenColour: Color {
        switch self {
        case let .categorised(category): return category.tokenColour
        case .uncategorised: return Color(hex: Uncategorised.colour)
        case let .group(group, members): return group.tint(members: members)
        }
    }

    /// The colour's hex, for tiles that tint by hex.
    var colourHex: String {
        switch self {
        case let .categorised(category): return category.wrappedColour
        case .uncategorised: return Uncategorised.colour
        case let .group(group, members): return group.wrappedColour(members: members)
        }
    }

    var predicate: NSPredicate {
        switch self {
        case let .categorised(category):
            return NSPredicate(format: "%K == %@", #keyPath(Transaction.category), category)
        case let .uncategorised(income):
            // Transfers have no category either, but they're neither spending nor income.
            return NSPredicate(format: "%K == nil AND income = %d AND %K == nil", #keyPath(Transaction.category), income, #keyPath(Transaction.transferID))
        case let .group(_, members):
            return CategoryGroups.transactionPredicate(members: members)
        }
    }
}

struct InsightsCategoryTotal: Identifiable {
    let slice: CategorySlice
    let amount: Double
    let share: Double

    var id: String { slice.id }

    /// Shares are of `denominator`, or of these transactions' own total without one.
    static func make(from transactions: [Transaction], of denominator: Double? = nil, using converter: CurrencyConverter = .current()) -> [InsightsCategoryTotal] {
        var totals = [CategorySlice: Double]()

        for transaction in transactions {
            totals[CategorySlice(transaction), default: 0] += converter.amountInBreakdown(of: transaction.money)
        }

        let total = denominator ?? totals.values.reduce(0, +)

        return totals
            .map { InsightsCategoryTotal(slice: $0.key, amount: $0.value, share: total > 0 ? $0.value / total : 0) }
            .sorted { $0.amount > $1.amount }
    }

    /// Folds categories that are in a group into one row for the group, from the category totals already worked
    /// out, so nothing is fetched again and each transaction is counted once. Without groups, the totals as they are.
    static func grouped(_ totals: [InsightsCategoryTotal], by resolved: CategoryGroups.Resolved) -> [InsightsCategoryTotal] {
        guard resolved.hasGroups else { return totals }
        var byGroup: [NSManagedObjectID: (group: CategoryGroup, amount: Double, share: Double)] = [:]
        var rows: [InsightsCategoryTotal] = []
        for total in totals {
            if let category = total.slice.category, let group = resolved.group(of: category) {
                let entry = byGroup[group.objectID] ?? (group, 0, 0)
                byGroup[group.objectID] = (group, entry.amount + total.amount, entry.share + total.share)
            } else {
                rows.append(total)
            }
        }
        for entry in byGroup.values {
            rows.append(InsightsCategoryTotal(slice: .group(entry.group, members: resolved.members(of: entry.group)), amount: entry.amount, share: entry.share))
        }
        return rows.sorted { $0.amount != $1.amount ? $0.amount > $1.amount : $0.slice.name < $1.slice.name }
    }

    /// Category totals with groups folded in, for one type.
    static func make(from transactions: [Transaction], groupedIn context: NSManagedObjectContext, income: Bool, using converter: CurrencyConverter = .current()) -> [InsightsCategoryTotal] {
        grouped(make(from: transactions, using: converter), by: CategoryGroups.resolve(in: context, income: income))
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
    guard period.comparesWithPrevious else { return nil }
    let previous = period.shifted(by: -1)
    let cutoff = period.previousComparisonEnd()
    let base = insightsTransactions(dataController, from: previous.start, to: cutoff, income: slice.income, slice: slice).total(using: .current()).value

    guard base > 0, amount > 0 else { return nil }

    let percent = Int(((amount - base) / base * 100).rounded())
    return percent == 0 ? nil : percent
}

func insightsAccountChange(_ dataController: DataController, period: InsightsPeriod, account: AccountChoice, amount: Double) -> Int? {
    guard period.comparesWithPrevious else { return nil }
    let previous = period.shifted(by: -1)
    let cutoff = period.previousComparisonEnd()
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
        // A custom range ends today at the latest, so there's nothing left of it to forecast.
        guard period.isCurrent, !period.isCustom, expenses.count >= 3 else { return nil }

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date.now)
        let trackedStart = calendar.startOfDay(for: max(period.start, firstDay ?? period.start))
        let elapsed = (calendar.dateComponents([.day], from: trackedStart, to: today).day ?? 0) + 1

        guard elapsed > 2, let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) else { return nil }

        let remaining = max(0, calendar.dateComponents([.day], from: tomorrow, to: period.end).day ?? 0)
        let converter = InsightsAccountFilter.converter()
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
        let converter = InsightsAccountFilter.converter()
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

        if period.type == 3 {
            // The user's months, which can start on any day, named as the year's bars are.
            let startDay = monthStartDaySetting()
            let last = calculateStartOfMonthPeriod(earliestDate: reference, startOfMonthDay: startDay)
            return (0 ..< slots).reversed().map { offset in
                let start = monthPeriodStart(after: last, months: -offset, startDay: startDay)
                let end = monthPeriodStart(after: start, startDay: startDay)
                let named = monthPeriodNamedMonth(start: start, startDay: startDay)
                let label = CachedFormatter.date(template: "MMM").string(from: named)
                let title = CachedFormatter.date(template: "MMMMyyyy").string(from: named)
                return InsightsCashFlowPoint(start: start, end: min(end, max(start, period.queryEnd)), label: label, title: title, inPeriod: end > period.start && start < period.end)
            }
        }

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

// Compared in the main currency; amounts without a rate sort last.
func insightsLargestFirst(_ transactions: [Transaction], limit: Int? = nil) -> [Transaction] {
    let converter = InsightsAccountFilter.converter()
    // Each amount is converted once. Sorting the transactions themselves looked both up by object ID in a
    // dictionary on every comparison, hashing NSManagedObjectIDs, which hung a long month for 4 s (DIME-IOS-1R).
    var amounts = transactions.indices.map { index in
        (index: index, amount: converter.convert(transactions[index].amount, from: transactions[index].currencyCode, on: transactions[index].wrappedDate) ?? -.infinity)
    }
    amounts.sort { $0.amount != $1.amount ? $0.amount > $1.amount : $0.index < $1.index }

    let kept = limit.map { amounts.prefix($0) } ?? amounts[...]
    return kept.map { transactions[$0.index] }
}

/// A period's spending or income by day, or by month for a year, as the chart's data. Quarters and custom ranges are
/// added up here; the others come from `getInsights`, as they always have.
struct InsightsSeries {
    let amount: Double
    let dates: [Date]
    let values: [Date: Double]
    let report: ConversionReport

    static func make(_ dataController: DataController, period: InsightsPeriod, income: Bool, accounts: NSPredicate?) -> InsightsSeries {
        guard period.hasFlexibleBars else {
            let insights = dataController.getInsights(type: period.type, date: period.start, income: income, accounts: accounts)
            return InsightsSeries(amount: insights.amount, dates: insights.dates, values: insights.dateDictionary, report: insights.report)
        }

        let dates = period.dataDates
        let converter = InsightsAccountFilter.converter()
        var groups = Array(repeating: [Transaction](), count: dates.count)
        for transaction in insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: income) {
            let date = transaction.wrappedDate
            if let index = dates.lastIndex(where: { $0 <= date }) {
                groups[index].append(transaction)
            }
        }

        var amount = 0.0
        var values = [Date: Double]()
        var report = ConversionReport()
        for (date, group) in zip(dates, groups) {
            let total = group.total(using: converter)
            values[date] = total.value
            amount += total.value
            report.merge(total.report)
        }
        return InsightsSeries(amount: amount, dates: dates, values: values, report: report)
    }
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
        // The user's months, from the one the first transaction is in.
        let first = insightsFirstTransactionDate(dataController, from: period.start, to: period.queryEnd) ?? period.start
        let starts = yearMonthBarStarts(year: period.start)
        let from = yearMonthBarIndex(of: first, in: starts) ?? 0
        let to = yearMonthBarIndex(of: last, in: starts) ?? starts.count - 1
        return max(1, to - from + 1)
    }

    if period.countsMonths {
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
    /// What the chart and the cards below it show: spending or income.
    let shown: InsightsDashboardData.Side
    let spentSide: InsightsDashboardData.Side
    let incomeSide: InsightsDashboardData.Side?
    let net: Double
    let categories: [InsightsCategoryTotal]
    let largest: [Transaction]
    let recurring: [InsightsRecurringCharge]
    let accountTotals: [InsightsAccountTotal]
    let setAside: InsightsSetAside?
    let overview: InsightsOverview
    let pace: InsightsPace?

    static let accountsCardID = "accountsCard"
    static let setAsideCardID = "setAsideCard"
    static let largestCardID = "largestCard"

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.largeScreen) private var largeScreen

    /// Every day or month, for the lines.
    var buckets: [InsightsBucket] { shown.buckets }
    var amount: Double { shown.amount }
    var average: Double { shown.average }
    /// The bars: a month's by week.
    var chartBuckets: [InsightsBucket] { period.chartBuckets(buckets) }
    var chartAverage: Double { period.chartAverage(average) }
    var projection: InsightsProjection? { shown.projection }
    var spent: Double { spentSide.amount }
    var income: Double { incomeSide?.amount ?? 0 }

    /// Without income tracking every account is spending alone, as it always was: no top row.
    var hasTiles: Bool {
        incomeTracking || selection != nil
    }

    var body: some View {
        if largeScreen.isWide {
            // iPad and the unfolded Duo: the totals and chart on the left with the shorter cards under them, and
            // what the period is made of on the right, so the two columns end at about the same height.
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 12) {
                    summary

                    wideLeadingCards
                }
                .frame(maxWidth: .infinity)

                VStack(spacing: 12) {
                    wideTrailingCards
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            VStack(spacing: 12) {
                summary

                cards
            }
        }
    }

    /// The totals and the chart, above the cards on iPhone.
    @ViewBuilder
    var summary: some View {
        if hasTiles {
            // Net worth across every account; one account's balance in its place.
            if selection != nil {
                balanceRow

                if let pace {
                    InsightsPaceCard(pace: pace, formatter: formatter)
                }
            } else {
                netWorthRow
            }

            // A lone Spent card picks nothing: an account without income tracking or transfers skips the row.
            if tiles.count > 1 {
                tileRow
            }

            chartCard
        } else {
            topCard
        }
    }

    /// On a wide screen, the cards under the totals and chart: recurring charges, goals and debts.
    @ViewBuilder
    var wideLeadingCards: some View {
        switch side {
        case .transfers:
            EmptyView()
        case .spent, .income:
            // Without the accounts card the other column is short, so recurring charges go there instead.
            if !showsIncome, !recurring.isEmpty, accountTotals.count > 1 {
                recurringCard
            }

            if !showsIncome || !hasTiles, let setAside {
                setAsideCard(setAside)
                    .id(Self.setAsideCardID)
            }
        }
    }

    /// On a wide screen, the column beside the totals: what the period is made of.
    @ViewBuilder
    var wideTrailingCards: some View {
        switch side {
        case .transfers:
            if !overview.transfers.isEmpty {
                transfersCard
            }
        case .spent, .income:
            if !categories.isEmpty {
                categoriesCard
            }

            if accountTotals.count > 1 {
                accountsCard
                    .id(Self.accountsCardID)
            }

            if !largest.isEmpty {
                largestCard
                    .id(Self.largestCardID)
            }

            if !showsIncome, !recurring.isEmpty, accountTotals.count <= 1 {
                recurringCard
            }
        }
    }

    @ViewBuilder
    var cards: some View {
        switch side {
        case .transfers:
            if !overview.transfers.isEmpty {
                transfersCard
            }
        case .spent, .income:
            // Without the top row, goals and debts sit under spending as they always have.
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
                    .id(Self.largestCardID)
            }

            if !showsIncome, !recurring.isEmpty {
                recurringCard
            }

            // What moved into goals and debts is spending's neighbour: money that left everyday accounts.
            if hasTiles, !showsIncome, let setAside {
                setAsideCard(setAside)
                    .id(Self.setAsideCardID)
            }
        }
    }

    // MARK: Net and balance

    /// Every account's balance together, how it moved through the period, and the period's net beside it.
    var netWorthRow: some View {
        summaryRow(title: "Net worth", amount: overview.endBalance, sign: signOf(overview.endBalance, plus: false), pill: netPill, note: carriedOverNote) {
            balanceChart
        }
    }

    /// Early in a period in progress, before its middle, a line starts halfway through the last period, faded, so
    /// it isn't a stub at the left edge.
    func lead(from previous: [Double], current: [Double]) -> [Double] {
        let points = buckets.count + 1
        guard period.isCurrent, previous.count > 2, (current.count - 1) * 2 < points - 1 else { return [] }
        return Array(previous[((previous.count - 1) / 2)...])
    }

    /// One account's balance at the end of the period, and how it moved through it.
    var balanceRow: some View {
        summaryRow(title: "Balance", amount: overview.endBalance, sign: signOf(overview.endBalance, plus: false), pill: balancePill, note: carriedOverNote) {
            balanceChart
        }
    }

    /// The balance, or net worth across every account, at the start of the period and the end of each bucket.
    var balanceChart: some View {
        InsightsLineChart(lead: lead(from: overview.previousBalanceLine, current: overview.balanceLine), start: period.name, values: overview.balanceLine, previous: [], slots: buckets.count + 1, includesZero: false)
    }

    /// What the balance started the period at, carried over from before it, "$1,200 carried over", so the
    /// balance isn't read as this period's alone. Nothing when it started at zero.
    var carriedOverNote: Text? {
        let start = overview.startBalance
        guard abs(start) >= 0.005 else { return nil }
        return Text("\(signOf(start, plus: false) + formatter.string(abs(start))) carried over")
    }

    func summaryRow<Chart: View>(title: LocalizedStringKey, amount: Double, sign: String, pill: InsightsPill?, note: Text? = nil, @ViewBuilder chart: () -> Chart) -> some View {
        InsightsCard {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    InsightsCardTitle(title)

                    InsightsAmountText(amount: abs(amount), sign: sign, formatter: formatter, font: .app(.title, weight: .semibold))
                        .padding(.top, 4)

                    if let pill {
                        pill
                            .padding(.top, 8)
                    }

                    if let note {
                        note
                            .font(.app(.footnote, weight: .medium))
                            .foregroundColor(Color.SubtitleText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.top, 6)
                    }
                }
                .accessibilityElement(children: .combine)
                .layoutPriority(1)

                // As tall as the text beside it, so the card's padding is the same all round.
                chart()
                    .frame(minWidth: 96, maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityHidden(true)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
        }
    }

    // MARK: Top row

    struct Tile: Identifiable {
        let side: InsightsSide
        let title: LocalizedStringKey
        let amount: Double
        var sign = ""

        var id: String { side.rawValue }
    }

    var tiles: [Tile] {
        var tiles = [Tile(side: .spent, title: "Spent", amount: spent)]

        if incomeTracking {
            tiles.append(Tile(side: .income, title: "Income", amount: income))
        }

        // No tile for transfers that came to nothing, so an account that only spends keeps the two-across row.
        if selection != nil, overview.hasTransfers {
            let moved = overview.transfersNet
            tiles.append(Tile(side: .transfers, title: "Transfers", amount: abs(moved), sign: signOf(moved, plus: true)))
        }

        return tiles
    }

    // Every card shares the width: two across every account, three for one.
    var tileRow: some View {
        let tiles = tiles

        return HStack(alignment: .top, spacing: tiles.count > 2 ? 8 : 12) {
            ForEach(tiles) { tile in
                tileView(tile, compact: tiles.count > 2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // The picked card is inverted: filled with the text colour, its contents drawn as in the other appearance, so
    // its pill keeps a green or red that reads on it. The others keep their colours.
    //
    // Both looks are laid out at once, one over the other, and picking a card only fades between them. Switching
    // the appearance of one look instead rebuilt the card's text and pill mid-animation, and the card visibly
    // jumped as they were laid out again.
    func tileView(_ tile: Tile, compact: Bool) -> some View {
        let selected = tile.side == side
        let inverted: ColorScheme = colorScheme == .dark ? .light : .dark
        let tilePill = pill(for: tile.side, compact: compact)
        let shape = RoundedRectangle(cornerRadius: compact ? 20 : 22, style: .continuous)
        // Three across has no room for cents.
        let amountFormatter = compact ? InsightsFormatter(layout: formatter.layout, showCents: false) : formatter

        return Button {
            if !selected {
                onSide(tile.side)
            }
        } label: {
            ZStack {
                tileContent(tile, pill: tilePill, compact: compact, formatter: amountFormatter, titleColour: Color.SubtitleText)
                    .background(Color.SettingsBackground, in: shape)
                    .accessibilityHidden(selected)

                tileContent(tile, pill: tilePill, compact: compact, formatter: amountFormatter, titleColour: Color.PrimaryText)
                    .environment(\.colorScheme, inverted)
                    .background(Color.PrimaryText, in: shape)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(!selected)
            }
            .contentShape(shape)
            .animation(.easeOut(duration: 0.2), value: selected)
        }
        .buttonStyle(InsightsTileButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    func tileContent(_ tile: Tile, pill tilePill: InsightsPill?, compact: Bool, formatter amountFormatter: InsightsFormatter, titleColour: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(tile.title)
                .font(.app(.subheadline, weight: .semibold))
                .foregroundColor(titleColour)
                .lineLimit(1)

            InsightsAmountText(amount: tile.amount, sign: tile.sign, formatter: amountFormatter, font: .app(compact ? .title3 : .title2, weight: .semibold))
                .padding(.top, 2)

            Spacer(minLength: 0)

            if let tilePill {
                tilePill
                    .padding(.top, 8)
            }
        }
        .padding(compact ? 12 : 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Pills

    /// "Same as Nov".
    var sameText: Text {
        Text("Same as \(period.previousName)")
    }

    /// "vs Nov", "vs W48", "vs 2025".
    var comparisonText: Text {
        Text("vs \(period.previousName)")
    }

    /// Up or down by a share of the last period, coloured by whether that's good; grey when it's neither.
    func percentPill(_ change: Double, increaseIsGood: Bool?, compact: Bool) -> InsightsPill {
        let percent = Int((change * 100).rounded())
        guard percent != 0 else {
            return InsightsPill(text: compact ? Text("No change") : sameText, tone: .neutral)
        }

        let arrow = Text(Image(systemName: percent > 0 ? "arrow.up" : "arrow.down")).fontWeight(.bold)
        let figure = Text("\(abs(percent))%")
        let label = percent > 0 ? Text("up \(abs(percent)) percent") : Text("down \(abs(percent)) percent")
        var tone = InsightsPill.Tone.neutral
        if let increaseIsGood {
            tone = (percent > 0) == increaseIsGood ? .good : .bad
        }
        return InsightsPill(
            text: compact ? arrow + Text(verbatim: " ") + figure : arrow + Text(verbatim: " ") + figure + Text(verbatim: " ") + comparisonText,
            tone: tone,
            accessibility: label + Text(verbatim: " ") + comparisonText
        )
    }

    /// Nil with nothing to compare: nothing this period, or nothing last period.
    func pill(for side: InsightsSide, compact: Bool) -> InsightsPill? {
        switch side {
        case .transfers:
            // Against the last period up to the same point. Moving money isn't good or bad, so it stays grey.
            let moved = overview.transfersNet
            guard abs(moved) >= 0.005, let before = overview.previousTransfersNet, abs(before) >= 0.005 else { return nil }
            return percentPill((moved - before) / abs(before), increaseIsGood: nil, compact: compact)
        case .spent, .income:
            let figures = side == .income ? incomeSide ?? spentSide : spentSide
            guard figures.amount >= 0.005, figures.previous >= 0.005, let change = figures.change else { return nil }
            return percentPill(change, increaseIsGood: side == .income, compact: compact)
        }
    }

    /// The period's income less spending, "−$400 this week": green when more came in, red when more went out.
    var netPill: InsightsPill? {
        guard spent >= 0.005 || income >= 0.005 else { return nil }
        guard abs(net) >= 0.005 else {
            return InsightsPill(text: Text("No change"), tone: .neutral)
        }
        return InsightsPill(text: periodChange(signed(net)), tone: net > 0 ? .good : .bad)
    }

    /// What the balance moved by: green when it grew, plain when it fell, as spending is expected to.
    var balancePill: InsightsPill {
        let moved = overview.endBalance - overview.startBalance
        guard abs(moved) >= 0.005 else {
            return InsightsPill(text: Text("No change"), tone: .neutral)
        }
        return InsightsPill(text: periodChange(signed(moved)), tone: moved > 0 ? .good : .neutral)
    }

    // MARK: Chart

    var emptyChartText: Text {
        if showsIncome {
            return Text("No income this period")
        }
        return period.isCurrent ? Text("Nothing spent yet") : Text("No spending in this period")
    }

    var chartCard: some View {
        InsightsCard {
            VStack(alignment: .leading, spacing: 0) {
                chart

                if side != .transfers {
                    ConversionNote(report: shown.amountReport)
                        .padding(.top, 4)
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder
    var chart: some View {
        switch side {
        case .spent, .income:
            InsightsBarChart(buckets: chartBuckets, average: chartAverage, formatter: formatter, emptyText: emptyChartText, title: chartTitle, note: forecast, showsValues: period.showsBarValues) { bucket in
                onSelect(.bucket(bucket.date, income: showsIncome))
            }
            .id("\(period.start.timeIntervalSince1970)-\(period.end.timeIntervalSince1970)-\(side.rawValue)")
        case .transfers:
            chartTitle
                .font(.app(.subheadline, weight: .semibold))
                .foregroundColor(Color.SubtitleText)
                .lineLimit(1)
                .padding(.bottom, 14)

            InsightsSplitChart(buckets: chartBuckets, incoming: period.chartValues(overview.transfersIn), outgoing: period.chartValues(overview.transfersOut), formatter: formatter, emptyText: Text("No transfers in this period"))
                .id("\(period.start.timeIntervalSince1970)-\(period.end.timeIntervalSince1970)-\(side.rawValue)")
        }
    }

    /// What each bar is, above the chart.
    var chartTitle: Text {
        let unit: Int
        switch period.barUnit {
        case .day: unit = 0
        case .week: unit = 1
        case .month: unit = 2
        case .year: unit = 3
        }
        switch side {
        case .spent:
            return [Text("Spent each day"), Text("Spent each week"), Text("Spent each month"), Text("Spent each year")][unit]
        case .income:
            return [Text("Income each day"), Text("Income each week"), Text("Income each month"), Text("Income each year")][unit]
        case .transfers:
            return [Text("Transfers each day"), Text("Transfers each week"), Text("Transfers each month"), Text("Transfers each year")][unit]
        }
    }

    /// Spending's forecast, above the chart when the average doesn't need the place.
    var forecast: Text? {
        guard amount > 0, !showsIncome, let projection else { return nil }
        return Text("~\(formatter.rounded(projection.amount)) forecasted")
    }

    func signOf(_ amount: Double, plus: Bool) -> String {
        amount < -0.005 ? "−" : (plus && amount > 0.005 ? "+" : "")
    }

    func signed(_ amount: Double) -> String {
        signOf(amount, plus: true) + formatter.string(abs(amount))
    }

    /// "+$120.00 this month", "in Nov" for a period that's over, or "in this range" for a custom one.
    func periodChange(_ amount: String) -> Text {
        if period.isCustom {
            return Text("\(amount) in this range")
        }
        guard period.isCurrent else {
            return Text("\(amount) in \(period.name)")
        }
        if period.type == 1 {
            return Text("\(amount) this week")
        } else if period.isQuarter {
            return Text("\(amount) this quarter")
        } else if period.type == 3 {
            return Text("\(amount) this year")
        } else {
            return Text("\(amount) this month")
        }
    }

    // MARK: Without income tracking

    var topCard: some View {
        InsightsCard {
            VStack(alignment: .leading, spacing: 0) {
                InsightsCardTitle("Spent")

                InsightsAmountText(amount: amount, formatter: formatter, font: .app(.largeTitle, weight: .semibold))
                    .padding(.top, 4)

                ConversionNote(report: shown.amountReport)

                if let spentPill = pill(for: .spent, compact: false) {
                    spentPill
                        .padding(.top, 8)
                }

                InsightsBarChart(buckets: chartBuckets, average: chartAverage, formatter: formatter, emptyText: emptyChartText, title: chartTitle, note: forecast, showsValues: period.showsBarValues) { bucket in
                    onSelect(.bucket(bucket.date, income: false))
                }
                .id("\(period.start.timeIntervalSince1970)-\(period.end.timeIntervalSince1970)-spent")
                .padding(.top, 20)
            }
            .padding(16)
        }
    }

    // MARK: Goals and debts

    /// What went into goals and debts this period, as a share of income, then each one that moved forward.
    func setAsideCard(_ setAside: InsightsSetAside) -> some View {
        InsightsCard {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        InsightsCardTitle(setAside.title)
                            .layoutPriority(1)

                        Spacer(minLength: 0)

                        // Only beside income it covers: with no income in the period, or less than went in, a
                        // share of it says nothing.
                        if incomeTracking, income > 0, setAside.total <= income {
                            Text("\(Int((setAside.total / income * 100).rounded()))% of income")
                                .font(.app(.subheadline, weight: .medium))
                                .foregroundColor(Color.SubtitleText)
                                .lineLimit(1)
                        }
                    }

                    InsightsAmountText(amount: setAside.total, formatter: formatter, font: .app(.title2, weight: .semibold))
                }
                .accessibilityElement(children: .combine)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 9)

                ForEach(setAside.items) { item in
                    InsightsSavingsRow(item: item, formatter: formatter)
                }
            }
            .padding(.bottom, 10)
        }
    }

    // MARK: One account

    /// Each transfer in or out of the account, newest first, with the account on its other side.
    var transfersCard: some View {
        InsightsCard {
            VStack(alignment: .leading, spacing: 0) {
                InsightsCardTitle("Transfers")
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 6)

                ForEach(overview.transfers.prefix(20)) { transfer in
                    transferRow(transfer)
                }
            }
            .padding(.bottom, 10)
        }
    }

    func transferRow(_ transfer: InsightsTransferRow) -> some View {
        InsightsIconRow {
            InsightsSymbolTile(symbol: transfer.other?.symbol ?? "arrow.left.arrow.right", side: $0)
        } title: {
            Group {
                if let other = transfer.other {
                    transfer.amount > 0 ? Text("From \(other.name)") : Text("To \(other.name)")
                } else {
                    Text("Transfer")
                }
            }
        } subtitle: {
            Text(CachedFormatter.date(template: "dMMM").string(from: transfer.date))
        } trailing: {
            Text(signed(transfer.amount))
                .font(.app(.body, weight: .medium))
                .foregroundColor(transfer.amount > 0 ? Color.IncomeGreen : Color.PrimaryText)
                .monospacedDigit()
                .lineLimit(1)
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
                    InsightsCardTitle(showsIncome ? "Income by category" : "Spending by category")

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

    // Laid out like the categories card, in greys: the card opens the breakdown, a row opens that account. The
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
        let showsTransfers = side == .transfers && data.selection != nil && data.overview.hasTransfers
        let shown = showsIncome ? data.incomeSide ?? data.spentSide : data.spentSide
        period = data.period
        self.side = showsIncome ? .income : (showsTransfers ? .transfers : .spent)
        self.incomeTracking = incomeTracking
        self.formatter = formatter
        self.onSide = onSide
        self.onSelect = onSelect
        self.showsIncome = showsIncome
        self.shown = shown
        spentSide = data.spentSide
        incomeSide = data.incomeSide
        selection = data.selection
        net = data.net
        overview = data.overview
        pace = data.pace
        // The data can trail a save by a moment, so a record deleted in it, or synced away, is left out until
        // the totals catch up rather than drawn from a deleted object.
        categories = shown.categories.filter { $0.slice.category?.isGone != true && $0.slice.group?.isGone != true }
        largest = shown.largest.filter { !$0.isGone }
        recurring = data.spentSide.recurring.filter { !$0.transaction.isGone }
        accountTotals = shown.accountTotals.filter { total in
            if case let .account(account) = total.account { return !account.isGone }
            return true
        }
        setAside = data.setAside.flatMap { setAside in
            let items = setAside.items.filter { !$0.account.isGone }
            return items.isEmpty ? nil : InsightsSetAside(items: items)
        }
    }
}

/// What the dashboard shows. Each card fetches, so this is worked out when what it depends on changes, not
/// on every redraw of Insights: a menu opening or the stepper's width settling used to redo all of it.
struct InsightsDashboardData {
    /// What the chart, categories and largest show for one side: spending or income.
    struct Side {
        let buckets: [InsightsBucket]
        let amount: Double
        let amountReport: ConversionReport
        let average: Double
        /// Against the last period, or nil when either is nothing.
        let change: Double?
        /// What it's compared with: zero when the last period had none.
        let previous: Double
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
    let setAside: InsightsSetAside?
    /// The account Insights shows, or nil for every account.
    let selection: AccountChoice?
    /// One account's balance and transfers, or net worth across every account.
    let overview: InsightsOverview
    /// Where the goal or debt shown is heading, in the period in progress.
    let pace: InsightsPace?

    init(period: InsightsPeriod, dataController: DataController, incomeTracking: Bool, firstDay: Date?, breaksDownByAccount: Bool = false, selection: AccountChoice? = nil) {
        self.period = period
        self.selection = selection
        let accounts = InsightsAccountFilter.predicate(in: dataController)
        let span = Double(insightsAverageSpan(dataController, period: period, firstDay: firstDay))
        let converter = InsightsAccountFilter.converter()

        // A period in progress compares with the last one up to the same point: a salary not paid yet isn't a
        // drop, and the first days of a month aren't a fall in spending. A custom range compares with nothing.
        let compares = period.comparesWithPrevious
        let last = period.shifted(by: -1)
        let cutoff = period.previousComparisonEnd()
        let baseSpent = compares ? insightsTransactions(dataController, from: last.start, to: cutoff, income: false).total(using: converter).value : 0

        let spentInsights = InsightsSeries.make(dataController, period: period, income: false, accounts: accounts)
        let lastSpent = compares ? InsightsSeries.make(dataController, period: last, income: false, accounts: accounts) : nil
        let expenses = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: false)
        let recurring = period.isCurrent ? InsightsRecurringCharge.make(dataController) : []
        let projection = InsightsProjection.make(period: period, expenses: expenses, previous: lastSpent?.amount ?? 0, firstDay: firstDay, recurring: recurring)
        // A forecast is of the whole period, so it compares with the whole of the last one.
        let spentBase = projection != nil ? lastSpent?.amount ?? 0 : baseSpent
        let spentCompared = projection?.amount ?? spentInsights.amount
        spentSide = Side(
            buckets: period.buckets(dates: spentInsights.dates, values: spentInsights.values),
            amount: spentInsights.amount,
            amountReport: spentInsights.report,
            average: spentInsights.amount / span,
            change: spentBase > 0 && spentInsights.amount > 0 ? (spentCompared - spentBase) / spentBase : nil,
            previous: spentBase,
            projection: projection,
            categories: InsightsCategoryTotal.make(from: expenses, groupedIn: dataController.container.viewContext, income: false),
            largest: insightsLargestFirst(expenses, limit: 3),
            recurring: recurring,
            accountTotals: breaksDownByAccount ? InsightsAccountTotal.make(from: expenses) : []
        )

        if incomeTracking {
            let incomeInsights = InsightsSeries.make(dataController, period: period, income: true, accounts: accounts)
            let base = compares ? insightsTransactions(dataController, from: last.start, to: cutoff, income: true).total(using: converter).value : 0
            let items = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: true)
            // Recurring charges are about spending, so the income side leaves them out.
            incomeSide = Side(
                buckets: period.buckets(dates: incomeInsights.dates, values: incomeInsights.values),
                amount: incomeInsights.amount,
                amountReport: incomeInsights.report,
                average: incomeInsights.amount / span,
                change: base > 0 && incomeInsights.amount > 0 ? (incomeInsights.amount - base) / base : nil,
                previous: base,
                projection: nil,
                categories: InsightsCategoryTotal.make(from: items, groupedIn: dataController.container.viewContext, income: true),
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

        // Without a last period there's no faded lead into the balance line, and no transfers to compare with.
        overview = InsightsOverview.make(dataController, period: period, dates: spentSide.buckets.map(\.date), previousDates: lastSpent?.dates ?? [], previousCutoff: cutoff, selection: selection)
        // Across every account only: what moved into goals and debts isn't one account's.
        setAside = selection == nil ? InsightsSetAside.make(dataController, from: period.start, to: period.queryEnd) : nil
        pace = period.isCurrent ? selection?.account.flatMap { InsightsPace.make(account: $0, converter: converter) } : nil
    }
}

/// What Insights' top row has picked, kept between launches: spending, income, or one account's transfers.
enum InsightsSide: String {
    case spent
    case income
    case transfers

    static let key = "insightsSide"

    /// What a saved choice shows. Income needs income tracking, and transfers one account; anything else, including
    /// a choice saved before Net stopped being one, shows spending.
    static func resolved(_ key: String, incomeTracking: Bool, account: Bool) -> InsightsSide {
        let side = InsightsSide(rawValue: key) ?? .spent
        if side == .income, !incomeTracking {
            return .spent
        }
        if side == .transfers, !account {
            return .spent
        }
        return side
    }
}

/// One transfer in or out of the account Insights shows, with the account on its other side.
struct InsightsTransferRow: Identifiable {
    let id: NSManagedObjectID
    let other: AccountChoice?
    let date: Date
    /// Positive came in.
    let amount: Double
}

/// One account in a period: its balance from start to end, and its transfers. Every transaction, transfers
/// included, counts towards the balance. Across every account: the net worth from start to end, without transfers.
struct InsightsOverview {
    var startBalance = 0.0
    var endBalance = 0.0
    /// The balance at the start of the period, then at the end of each bucket up to now.
    var balanceLine: [Double] = []
    /// The same across the whole of the last period.
    var previousBalanceLine: [Double] = []
    /// What transfers moved in, less out, in the last period up to the same point; nil when none did.
    var previousTransfersNet: Double?
    var transfersIn: [Double] = []
    var transfersOut: [Double] = []
    var transfers: [InsightsTransferRow] = []

    var transfersNet: Double {
        transfersIn.reduce(0, +) - transfersOut.reduce(0, +)
    }

    /// Shows the activity even when transfers in and out cancel each other.
    var hasTransfers: Bool {
        !transfers.isEmpty
    }

    static func make(_ dataController: DataController, period: InsightsPeriod, dates: [Date], previousDates: [Date], previousCutoff: Date, selection: AccountChoice?) -> InsightsOverview {
        var overview = InsightsOverview()

        let converter = InsightsAccountFilter.converter()
        let end = period.queryEnd

        func bucket(of date: Date) -> Int? {
            guard let first = dates.first, date >= first else { return nil }
            return dates.lastIndex { $0 <= date }
        }

        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        let before = NSPredicate(format: "%K < %@", #keyPath(Transaction.date), end as NSDate)
        request.predicate = selection.map { NSCompoundPredicate(andPredicateWithSubpredicates: [before, $0.predicate]) } ?? before
        request.relationshipKeyPathsForPrefetching = ["account"]
        // Across every account, one with a currency of its own counts at the latest rate, as the log's net worth
        // does. One such account on its own is in its currency already (`InsightsAccountFilter.converter`).
        let currencies = AccountCurrencies.load(in: dataController.container.viewContext, mainCurrency: converter.mainCurrency)
        func held(_ value: Double, inAccount key: String) -> Double {
            guard let currency = currencies.foreignCurrency(of: key) else { return value }
            var report = ConversionReport()
            return converter.heldValue(value, inAccountCurrency: currency, report: &report)
        }

        // Every account starts from what goals held and debts owed when they were added, as the log's net worth does.
        let opening = selection.map { held($0.account?.startingBalance ?? 0, inAccount: $0.key) }
            ?? dataController.startingBalances(in: dataController.container.viewContext).reduce(0.0) { $0 + held($1.value, inAccount: $1.key) }
        overview.startBalance = opening
        overview.endBalance = opening
        var previousOpening = opening
        var previousMoved = Array(repeating: 0.0, count: previousDates.count)

        overview.transfersIn = Array(repeating: 0.0, count: dates.count)
        overview.transfersOut = Array(repeating: 0.0, count: dates.count)
        var moved = Array(repeating: 0.0, count: dates.count)
        var legs: [(transaction: Transaction, amount: Double)] = []

        for transaction in dataController.results(for: request) {
            let date = transaction.wrappedDate
            let amount: Double
            if let currency = currencies.foreignCurrency(of: AccountChoice(transaction.account).key) {
                var report = ConversionReport()
                amount = converter.heldAmount(of: transaction.money, inAccountCurrency: currency, report: &report) * (transaction.income ? 1 : -1)
            } else {
                amount = converter.amountInBreakdown(of: transaction.money) * (transaction.income ? 1 : -1)
            }
            overview.endBalance += amount
            if date < period.start {
                overview.startBalance += amount
                if let first = previousDates.first, date >= first, let index = previousDates.lastIndex(where: { $0 <= date }) {
                    previousMoved[index] += amount
                    if selection != nil, transaction.isTransferBetweenAccounts, date < previousCutoff {
                        overview.previousTransfersNet = (overview.previousTransfersNet ?? 0) + amount
                    }
                } else {
                    previousOpening += amount
                }
                continue
            }
            let index = bucket(of: transaction.wrappedDate)
            if let index {
                moved[index] += amount
            }
            // Across every account a transfer's two sides cancel out, so only one account lists them. A balance
            // adjustment moves the balance line but isn't a transfer.
            if selection != nil, transaction.isTransferBetweenAccounts {
                legs.append((transaction, amount))
                if let index {
                    if amount > 0 {
                        overview.transfersIn[index] += amount
                    } else {
                        overview.transfersOut[index] -= amount
                    }
                }
            }
        }

        var running = overview.startBalance
        overview.balanceLine = [overview.startBalance] + zip(dates, moved).filter { $0.0 <= end }.map { _, amount in
            running += amount
            return running
        }

        if !previousDates.isEmpty {
            running = previousOpening
            overview.previousBalanceLine = [running] + previousMoved.map { amount in
                running += amount
                return running
            }
        }

        // The account on each transfer's other side.
        let ids = legs.compactMap(\.transaction.transferID)
        var others: [UUID: AccountChoice] = [:]
        if let selection, !ids.isEmpty {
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

/// What went into goals and debts in a period from everyday accounts: saved into a goal, or paid towards a debt.
/// Transfers only, so spending from a goal isn't counted here (it's spending), and only the ones that moved forward
/// are kept, largest first.
struct InsightsSetAside {
    struct Item: Identifiable {
        let account: Account
        /// What went in, above zero.
        let amount: Double
        /// Where it stood at the end of the period, or now for the one in progress.
        let progress: InsightsSavingsProgress

        var id: NSManagedObjectID { account.objectID }
    }

    let total: Double
    let items: [Item]

    init(items: [Item]) {
        self.items = items
        total = items.reduce(0) { $0 + $1.amount }
    }

    /// "Goals", "Debts", or both, by what's in the card.
    var title: LocalizedStringKey {
        if items.allSatisfy({ $0.account.isGoal }) {
            return "Goals"
        }
        if items.allSatisfy({ $0.account.isDebt }) {
            return "Debts"
        }
        return "Goals & debts"
    }

    /// Nil when nothing went into a goal or a debt: there's no card then.
    static func make(_ dataController: DataController, from start: Date, to end: Date) -> InsightsSetAside? {
        guard !dataController.accounts(of: .goal).isEmpty || !dataController.accounts(of: .debt).isEmpty else { return nil }

        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "%K >= %@", #keyPath(Transaction.date), start as CVarArg),
            NSPredicate(format: "%K < %@", #keyPath(Transaction.date), end as CVarArg),
            NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg),
            NSPredicate(format: "%K != nil", #keyPath(Transaction.transferID)),
            BalanceAdjustmentPredicate.excluded,
            NSPredicate(format: "account.kind == %d OR account.kind == %d", AccountKind.goal.rawValue, AccountKind.debt.rawValue)
        ])

        let converter = InsightsAccountFilter.converter()
        var byAccount: [NSManagedObjectID: (account: Account, amount: Double)] = [:]

        // Both legs of an internal transfer match this fetch. Group once instead of fetching
        // a counterpart separately for every transaction on the main thread.
        let legs = dataController.results(for: request)
        let grouped = Dictionary(grouping: legs, by: \.transferID)
        for pair in grouped.values {
            guard pair.count == 1, let leg = pair.first, let account = leg.account, !account.isGone else { continue }
            let amount = converter.amountInBreakdown(of: leg.money)
            byAccount[account.objectID, default: (account, 0)].amount += leg.income ? amount : -amount
        }

        // Only what moved forward: one taken out of, or charged to, isn't progress.
        let items = byAccount.values
            .filter { $0.amount >= 0.005 }
            .sorted { $0.amount > $1.amount }
            // As it stood when the period ended, or now for the one in progress.
            .map { Item(account: $0.account, amount: $0.amount, progress: InsightsSavingsProgress(account: $0.account, converter: converter, asOf: end.addingTimeInterval(-1))) }

        return items.isEmpty ? nil : InsightsSetAside(items: items)
    }
}

// MARK: - Pace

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
            let charge = InsightsRecurringCharge(transaction: leg, next: leg.wrappedDate > now ? leg.wrappedDate : leg.nextTransactionDate)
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

/// The Pace card: when a goal gets there or a debt is paid off, at the rate it's going, with how far along it is.
struct InsightsPaceCard: View {
    let pace: InsightsPace
    let formatter: InsightsFormatter

    var body: some View {
        InsightsCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    InsightsCardTitle("Pace")
                    Spacer(minLength: 0)
                    badge
                }
                .frame(minHeight: 26)

                headline
                    .font(.app(.title2, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.top, 4)

                if let detail {
                    Text(detail)
                        .font(.app(.subheadline, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }

                if pace.months.count > 1 {
                    monthStrip
                        .padding(.top, 14)
                } else if let month = pace.months.first {
                    // A monthly goal's first month: its bar alone, with nothing to tell apart.
                    InsightsPaceMeter(share: month.share, projected: month.share, colour: Color.IncomeGreen)
                        .padding(.top, 14)
                } else {
                    InsightsPaceMeter(share: pace.share, projected: pace.projected, colour: colour)
                        .padding(.top, 14)

                    HStack(spacing: 8) {
                        Text(progressText)
                        Spacer(minLength: 0)
                        Text(targetText)
                    }
                    .font(.app(.footnote, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
                    .padding(.top, 6)
                }
            }
            .padding(16)
        }
        .accessibilityElement(children: .combine)
    }

    /// Goals fill green and debts with the text colour, as on the Goals tab; anything finished is green.
    var colour: Color {
        pace.isDebt && !pace.isDone ? Color.PrimaryText : Color.IncomeGreen
    }

    // MARK: Badge

    @ViewBuilder
    var badge: some View {
        switch pace.state {
        case .onTrack:
            InsightsPill(text: Text("On track"), tone: .good)
        case .behind:
            InsightsPill(text: Text("Behind"), tone: .bad)
        case .notStarted:
            InsightsPill(text: Text("Not started"), tone: .neutral)
        case .paused:
            InsightsPill(text: Text("Paused"), tone: .neutral)
        case .overdue:
            InsightsPill(text: Text("Overdue"), tone: .bad)
        case .reached:
            InsightsPill(text: Self.done("Reached"), tone: .good, accessibility: Text("Reached"))
        case .monthDone:
            InsightsPill(text: Self.done("Done"), tone: .good, accessibility: Text("Done"))
        case .paidOff:
            InsightsPill(text: Self.done("Paid off"), tone: .good, accessibility: Text("Paid off"))
        case let .month(_, daysLeft, _, _):
            InsightsPill(text: Text("\(daysLeft) days left"), tone: .neutral)
        case .adding:
            note(String(localized: "with no deadline"))
        case .debt:
            if pace.yearlyRate > 0 {
                note(String(localized: "\(pace.yearlyRate.formatted(.number.precision(.fractionLength(0 ... 2))))% a year"))
            }
        }
    }

    static func done(_ title: LocalizedStringKey) -> Text {
        Text(Image(systemName: "checkmark")).font(.app(.caption, weight: .bold)) + Text(verbatim: " ") + Text(title)
    }

    func note(_ text: String) -> some View {
        Text(text)
            .font(.app(.subheadline, weight: .medium))
            .foregroundColor(Color.SubtitleText)
            .lineLimit(1)
    }

    // MARK: Headline

    var headline: Text {
        let remaining = formatter.rounded(pace.remaining)
        switch pace.state {
        case let .onTrack(reach, _, _):
            return Text(Self.month(reach))
        case let .behind(reach, _, _), let .overdue(reach, _), let .adding(reach, _):
            return reach.map { Text(Self.month($0)) } ?? Text("\(remaining) left")
        case let .notStarted(needed):
            return needed.map { Text("≈ \(formatter.rounded($0)) a month") } ?? Text("\(remaining) left")
        case .paused:
            return Text("\(remaining) left")
        case let .reached(on, _):
            return Text(Self.month(on))
        case let .month(saved, _, _, _), let .monthDone(saved, _, _, _):
            return Text(verbatim: formatter.rounded(saved) + " / " + formatter.rounded(pace.target))
        case let .debt(payoff, _, _):
            return Text(Self.month(payoff))
        case let .paidOff(last):
            return Text(Self.month(last))
        }
    }

    static func month(_ date: Date) -> String {
        date.formatted(.dateTime.month(.wide).year())
    }

    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }

    // MARK: Detail

    /// One short line under the headline: the rate behind it, or how it got there. Nil where the headline, the
    /// pill and the caption already say it all.
    var detail: String? {
        func rate(_ amount: Double) -> String {
            String(localized: "≈ \(formatter.rounded(amount)) a month")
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
            return rate(payment) + " · " + String(localized: "Interest") + " " + formatter.rounded(interest)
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
        let share = pace.isDone ? 100 : InsightsSavingsProgress.percent(pace.share)
        let percent = (Double(share) / 100).formatted(.percent)
        return pace.isDebt ? String(localized: "\(percent) paid off") : String(localized: "\(percent) saved")
    }

    var targetText: String {
        let amount = formatter.rounded(pace.target)
        if pace.isDebt { return String(localized: "\(amount) borrowed") }
        return pace.deadline.map { String(localized: "of \(amount) by \(Self.day($0))") } ?? amount
    }

    // MARK: Months

    /// A monthly goal's last six months, each filled as far as it got, under their names.
    var monthStrip: some View {
        VStack(spacing: 6) {
            HStack(spacing: 2) {
                ForEach(pace.months) { month in
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Color.PrimaryText.opacity(0.12)
                            Color.IncomeGreen
                                .frame(width: proxy.size.width * month.share)
                        }
                    }
                }
            }
            .frame(height: 14)
            .clipShape(Capsule())
            .accessibilityHidden(true)

            HStack(spacing: 2) {
                ForEach(pace.months) { month in
                    // The month in progress in the text colour, as the current bar is in the charts.
                    Text(month.start.formatted(.dateTime.month(.abbreviated)))
                        .font(.app(.footnote, weight: month.isCurrent ? .semibold : .medium))
                        .foregroundColor(month.isCurrent ? Color.PrimaryText : Color.SubtitleText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// How far along a goal or debt is, and, faded, where it gets to by its deadline at this pace, on a track with
/// hairline gaps between the parts.
struct InsightsPaceMeter: View {
    let share: Double
    let projected: Double
    let colour: Color

    private let gap: CGFloat = 2
    private let minimum: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            let parts = self.parts
            let available = max(0, proxy.size.width - gap * CGFloat(parts.count - 1))
            let widths = parts.dropLast().map { max(minimum, available * CGFloat($0.share)) }
            let last = max(0, available - widths.reduce(0, +))

            HStack(spacing: gap) {
                ForEach(parts.indices, id: \.self) { index in
                    Rectangle()
                        .fill(parts[index].colour)
                        .frame(width: index < widths.count ? widths[index] : last)
                }
            }
        }
        .frame(height: 14)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    private var parts: [(share: Double, colour: Color)] {
        let solid = min(max(share, 0), 1)
        let ghost = min(max(projected, solid), 1) - solid
        let track = 1 - solid - ghost
        let all: [(share: Double, colour: Color)] = [(solid, colour), (ghost, colour.opacity(0.3)), (track, Color.PrimaryText.opacity(0.12))]
        let kept = all.filter { $0.share > 0.0005 }
        return kept.isEmpty ? [(1, Color.PrimaryText.opacity(0.12))] : kept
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

/// The top row's cards: nothing on press. Picking one already changes it, and the plain style's dimming on top of
/// that read as a flicker.
struct InsightsTileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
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
    /// Exactly this square, for a row that sizes its tile to its text.
    var side: CGFloat?

    var body: some View {
        if case let .group(group, members) = slice {
            if let side {
                InsightsSquareTile(side: side, fill: group.tint(members: members).opacity(0.25)) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: side * 0.42, weight: .semibold))
                        .foregroundColor(group.tint(members: members))
                }
            } else {
                // The size of a category's tile, which its emoji sets.
                Text(verbatim: "😄")
                    .font(.system(large ? .title : .title3))
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .padding(8)
                    .hidden()
                    .overlay {
                        Image(systemName: "folder.fill")
                            .font(.app(large ? .title2 : .body, weight: .semibold))
                            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                            .foregroundColor(group.tint(members: members))
                    }
                    .background(RoundedRectangle(cornerRadius: large ? 18 : 12, style: .continuous).fill(group.tint(members: members).opacity(0.25)))
                    .fixedSize()
                    .accessibilityHidden(true)
            }
        } else if let side {
            InsightsSquareTile(side: side, fill: Color(hex: slice.category?.wrappedColour ?? Uncategorised.colour).opacity(0.25)) {
                if let category = slice.category {
                    Text(category.wrappedEmoji)
                        .font(.system(size: side * 0.48))
                } else {
                    Image(systemName: Uncategorised.symbol(income: slice.income))
                        .font(.app(.body, weight: .bold))
                        .foregroundColor(Color(hex: Uncategorised.colour))
                }
            }
        } else {
            EmojiLogView(category: slice.category, income: slice.income, future: false, huge: large)
                .fixedSize(horizontal: true, vertical: true)
                .accessibilityHidden(true)
        }
    }
}

/// A rounded square of one colour with its icon in the middle.
struct InsightsSquareTile<Icon: View>: View {
    let side: CGFloat
    let fill: Color
    @ViewBuilder let icon: Icon

    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(fill)
            .frame(width: side, height: side)
            .overlay {
                icon
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            }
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

/// A change or a state under a total, in a capsule of its own colour: green on light green, red on light red,
/// grey on grey.
struct InsightsPill: View {
    enum Tone {
        case good
        case bad
        case neutral
    }

    let text: Text
    let tone: Tone
    /// Read in place of the text, when it's arrows and figures.
    var accessibility: Text?

    @Environment(\.colorScheme) private var colorScheme

    var colour: Color {
        switch tone {
        case .good: return Color.IncomeGreen
        case .bad: return Color.AlertRed
        case .neutral: return Color.SubtitleText
        }
    }

    var background: Color {
        let dark = colorScheme == .dark
        switch tone {
        case .good, .bad: return colour.opacity(dark ? 0.16 : 0.12)
        case .neutral: return Color.PrimaryText.opacity(dark ? 0.1 : 0.06)
        }
    }

    var body: some View {
        text
            .font(.app(.footnote, weight: .semibold))
            .foregroundColor(colour)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .frame(minHeight: 26)
            .background(background, in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibility ?? text)
    }
}

/// A running total as a line: in the text colour above zero and red below it, ending on a dot, over the last
/// period's line dotted in grey. The first value is the period's start and each after it a bucket's end; `slots`
/// is how many points the whole period has, so a period in progress stops part of the way across.
struct InsightsLineChart: View {
    /// Points before the period, drawn faded: the second half of the last period, early in this one. Its last
    /// point is where this period starts.
    var lead: [Double] = []
    /// This period's short name, over the line where it starts after a lead: "Dec", "W49", "2026".
    var start: String?
    let values: [Double]
    let previous: [Double]
    let slots: Int
    /// Net keeps zero in view, with a dashed line at it; a balance far from zero would flatten against it.
    let includesZero: Bool

    @AppStorage("animated", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var animated: Bool = true
    @State private var revealed = false
    @State private var startWidth: CGFloat = 32
    @ScaledMetric(relativeTo: .caption2) private var startHeight: CGFloat = 18

    private let pad: CGFloat = 8
    private let inset: CGFloat = 7

    private var hasLead: Bool {
        lead.count > 1
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let all: [Double] = lead + values + previous + (includesZero ? [0.0] : [])
            let rawHigh = all.max() ?? 0
            let rawLow = all.min() ?? 0
            // A balance's line spans at least a third of its size, so a small move isn't drawn as a cliff; a flat
            // line sits in the middle.
            let least = includesZero ? 0 : max(abs(rawHigh), abs(rawLow)) / 3
            let widen = max(least - (rawHigh - rawLow), rawHigh > rawLow ? 0 : 2) / 2
            let high = rawHigh + widen
            let low = rawLow - widen
            let offset = max(lead.count - 1, 0)
            let count = max(offset + max(slots, values.count, previous.count), 2)

            let x = { (index: Int) -> CGFloat in
                inset + CGFloat(index) / CGFloat(count - 1) * (size.width - inset * 2)
            }
            // The period's name takes the top, so the line keeps clear of it.
            let top = hasLead && start != nil ? startHeight + 6 : pad
            let y = { (value: Double) -> CGFloat in
                top + CGFloat((high - value) / (high - low)) * (size.height - top - pad)
            }
            let zeroY = min(max(y(0), 0), size.height)
            let showsZero = includesZero || (low < 0 && high > 0)
            // Red below zero, only where zero is drawn: a balance that's always below it isn't alarming. A line
            // lying on zero stays in the text colour.
            let redFrom: CGFloat = showsZero ? min(zeroY + 1.5, size.height) : size.height
            let line = polyline(values, from: offset, x: x, y: y)
            let lastValue = values.last ?? 0
            let lastPoint = CGPoint(x: x(offset + max(values.count - 1, 0)), y: y(lastValue))

            ZStack(alignment: .topLeading) {
                if showsZero {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: zeroY))
                        path.addLine(to: CGPoint(x: size.width, y: zeroY))
                    }
                    .stroke(Color.SubtitleText.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }

                if hasLead {
                    // Where this period starts, under its name.
                    Path { path in
                        path.move(to: CGPoint(x: x(offset), y: start == nil ? 0 : startHeight + 2))
                        path.addLine(to: CGPoint(x: x(offset), y: size.height))
                    }
                    .stroke(Color.SubtitleText.opacity(0.45), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [2, 3]))

                    // The lead runs on to where this period's line starts, if it doesn't end there already.
                    leadPath(offset: offset, x: x, y: y)
                        .stroke(Color.PrimaryText.opacity(0.22), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                    if let start {
                        Text(verbatim: start)
                            .font(.app(.caption2, weight: .semibold))
                            .foregroundColor(Color.SubtitleText)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 7)
                            .frame(height: startHeight)
                            .background(Color.PrimaryText.opacity(0.06), in: Capsule())
                            .background {
                                GeometryReader { proxy in
                                    Color.clear
                                        .onAppear { startWidth = proxy.size.width }
                                        .onChange(of: proxy.size.width) { startWidth = $0 }
                                }
                            }
                            .position(x: min(max(x(offset), startWidth / 2), size.width - startWidth / 2), y: startHeight / 2)
                    }
                }

                if previous.count > 1 {
                    polyline(previous, from: offset, x: x, y: y)
                        .stroke(Color.SubtitleText.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round, dash: [1, 4]))
                }

                if values.count > 1 {
                    // A soft fill down to zero, or to the bottom for a balance that doesn't show it.
                    Path { path in
                        path.addPath(line)
                        path.addLine(to: CGPoint(x: lastPoint.x, y: showsZero ? zeroY : size.height))
                        path.addLine(to: CGPoint(x: x(offset), y: showsZero ? zeroY : size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [Color.PrimaryText.opacity(0.12), Color.PrimaryText.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .mask(alignment: .top) {
                        Rectangle().frame(height: showsZero ? zeroY : size.height)
                    }
                    .opacity(revealed || !animated ? 1 : 0)
                    .animation(animated ? .easeOut(duration: 0.4).delay(0.3) : nil, value: revealed)

                    ZStack {
                        line
                            .trim(from: 0, to: revealed || !animated ? 1 : 0)
                            .stroke(Color.PrimaryText, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                            .mask(alignment: .top) {
                                Rectangle().frame(height: redFrom)
                            }

                        line
                            .trim(from: 0, to: revealed || !animated ? 1 : 0)
                            .stroke(Color.AlertRed, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                            .mask(alignment: .bottom) {
                                Rectangle().frame(height: max(size.height - redFrom, 0))
                            }
                    }
                    .animation(animated ? .easeOut(duration: 0.6) : nil, value: revealed)
                }

                if !values.isEmpty {
                    Circle()
                        .fill(lastValue < -0.005 && showsZero ? Color.AlertRed : Color.PrimaryText)
                        .overlay(Circle().stroke(Color.SettingsBackground, lineWidth: 2.5))
                        .frame(width: 9, height: 9)
                        .position(lastPoint)
                        .opacity(revealed || !animated ? 1 : 0)
                        .animation(animated ? .easeOut(duration: 0.2).delay(0.5) : nil, value: revealed)
                }
            }
        }
        // Waits a tick for the first layout to settle, as in InsightsBarChart.
        .onAppear {
            DispatchQueue.main.async {
                revealed = true
            }
        }
    }

    func leadPath(offset: Int, x: (Int) -> CGFloat, y: (Double) -> CGFloat) -> Path {
        var path = polyline(lead, from: 0, x: x, y: y)
        if let first = values.first, let last = lead.last, abs(first - last) >= 0.005 {
            path.addLine(to: CGPoint(x: x(offset), y: y(first)))
        }
        return path
    }

    func polyline(_ series: [Double], from start: Int, x: (Int) -> CGFloat, y: (Double) -> CGFloat) -> Path {
        Path { path in
            for (index, value) in series.enumerated() {
                let point = CGPoint(x: x(start + index), y: y(value))
                if index == 0 {
                    path.move(to: point)
                } else {
                    path.addLine(to: point)
                }
            }
        }
    }
}

private struct InsightsTextHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// A row whose icon tile is exactly as tall as its title and subtitle together, at any text size.
struct InsightsIconRow<Icon: View, Title: View, Subtitle: View, Trailing: View>: View {
    let icon: (CGFloat) -> Icon
    let title: Title
    let subtitle: Subtitle
    let trailing: Trailing

    @ScaledMetric(relativeTo: .body) private var estimate: CGFloat = 44
    @State private var textHeight: CGFloat?

    init(@ViewBuilder icon: @escaping (CGFloat) -> Icon, @ViewBuilder title: () -> Title, @ViewBuilder subtitle: () -> Subtitle, @ViewBuilder trailing: () -> Trailing) {
        self.icon = icon
        self.title = title()
        self.subtitle = subtitle()
        self.trailing = trailing()
    }

    var body: some View {
        let side = textHeight ?? estimate

        HStack(spacing: 12) {
            icon(side)
                .frame(width: side, height: side)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                title
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)

                subtitle
                    .font(.app(.subheadline))
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
            }
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: InsightsTextHeightKey.self, value: proxy.size.height)
                }
            }

            Spacer(minLength: 8)

            trailing
                .layoutPriority(1)
        }
        .onPreferenceChange(InsightsTextHeightKey.self) { height in
            if height > 0, abs(height - (textHeight ?? 0)) > 0.5 {
                textHeight = height
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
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
        InsightsIconRow {
            InsightsAccountTile(total: total, side: $0)
        } title: {
            Text(total.account.name)
        } subtitle: {
            income ? Text("\(share)% of income") : Text("\(share)% of spending")
        } trailing: {
            InsightsAmountText(amount: total.amount, formatter: formatter, font: .app(.body, weight: .medium))
        }
    }
}

/// Where a goal or debt stood, for its row: how full its ring is and the words under its name. Worked out with the
/// dashboard's data rather than on every redraw, as each one fetches.
struct InsightsSavingsProgress {
    enum Status {
        case paidOff
        /// Percent of what was borrowed.
        case paidShare(Int)
        /// A debt without what was borrowed: what's still owed.
        case owed(Double)
        /// A goal without a target: what's in it.
        case saved(Double)
        /// A monthly goal's month: nil for this one, else the month the period ended in.
        case month(Double, of: Double, month: Date?)
        case doneForMonth(Date?)
        case reached(Double)
        /// Percent of the target.
        case share(Int, of: Double)
    }

    let share: Double
    let isDone: Bool
    let status: Status

    /// Where it stood at `date`: the end of a past period, or now.
    init(account: Account, converter: CurrencyConverter, asOf date: Date) {
        let now = min(date, .now)
        let month: Date? = Calendar.current.isDate(now, equalTo: .now, toGranularity: .month) ? nil : now

        if account.isDebt {
            let debt = account.debtStatus(using: converter, now: now)
            share = debt.paidShare
            isDone = debt.isPaidOff

            if debt.isPaidOff {
                status = .paidOff
            } else if debt.borrowed > 0 {
                status = .paidShare(Self.percent(debt.paidShare))
            } else {
                status = .owed(debt.owed)
            }
        } else {
            let goal = account.goalProgress(using: converter, now: now)
            share = goal.share
            isDone = goal.isReached

            if !goal.hasTarget {
                status = .saved(max(goal.saved, 0))
            } else if goal.repeatsMonthly {
                status = goal.isReached ? .doneForMonth(month) : .month(max(goal.savedThisMonth, 0), of: goal.target, month: month)
            } else if goal.isReached {
                status = .reached(goal.target)
            } else {
                status = .share(Self.percent(goal.share), of: goal.target)
            }
        }
    }

    /// Rounded down, so it doesn't say 100% before it's done.
    static func percent(_ share: Double) -> Int {
        Int((min(max(share, 0), 1) * 100).rounded(.down))
    }

    func text(_ formatter: InsightsFormatter) -> String {
        switch status {
        case .paidOff:
            return String(localized: "Paid off")
        case let .paidShare(percent):
            return String(localized: "\(percent)% paid off")
        case let .owed(owed):
            return String(localized: "\(formatter.rounded(owed)) left")
        case let .saved(saved):
            return String(localized: "\(formatter.rounded(saved)) saved")
        case let .month(saved, of: target, month: nil):
            return String(localized: "\(formatter.rounded(saved)) of \(formatter.rounded(target)) this month")
        case let .month(saved, of: target, month: month?):
            return String(localized: "\(formatter.rounded(saved)) of \(formatter.rounded(target)) in \(month.formatted(.dateTime.month(.wide)))")
        case .doneForMonth(nil):
            return String(localized: "Done this month")
        case let .doneForMonth(month?):
            return String(localized: "Done for \(month.formatted(.dateTime.month(.wide)))")
        case let .reached(target):
            return String(localized: "Reached \(formatter.rounded(target))")
        case let .share(percent, of: target):
            return String(localized: "\(percent)% of \(formatter.rounded(target))")
        }
    }
}

/// A goal or debt that moved forward in the period: its icon inside a ring of how far along it got, where it stood,
/// and what went in. Goals fill green and debts with the text colour, as on the Goals tab; anything
/// finished is green.
struct InsightsSavingsRow: View {
    let item: InsightsSetAside.Item
    let formatter: InsightsFormatter

    var body: some View {
        let progress = item.progress
        // What's saved or owed is in the goal's or debt's own currency; what moved this period is in the main one.
        let status = progress.text(formatter.inCurrency(of: item.account))

        InsightsIconRow { side in
            InsightsProgressRing(share: progress.share, colour: progress.isDone || item.account.isGoal ? Color.IncomeGreen : Color.PrimaryText, side: side) {
                AccountIconView(symbol: item.account.wrappedSymbol)
                    .font(.app(.subheadline, weight: .bold))
                    .foregroundColor(progress.isDone ? Color.IncomeGreen : Color.PrimaryText)
            }
        } title: {
            Text(item.account.wrappedName)
        } subtitle: {
            Text(status)
                .font(.app(.subheadline, weight: progress.isDone ? Font.Weight.semibold : Font.Weight.regular))
                .foregroundColor(progress.isDone ? Color.IncomeGreen : Color.SubtitleText)
        } trailing: {
            InsightsAmountText(amount: item.amount, formatter: formatter, font: .app(.body, weight: .medium))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(item.account.wrappedName), \(formatter.string(item.amount)), \(status)"))
    }
}

/// How far along a goal or debt is, as ArcRing's open ring drawn small around its icon: exactly the side of the
/// tile a row gives it, so it lines up with the emoji and icon tiles in the other cards.
struct InsightsProgressRing<Icon: View>: View {
    let share: Double
    let colour: Color
    let side: CGFloat
    @ViewBuilder let icon: Icon

    private let arc = 0.7
    private let gap: CGFloat = 1.5

    var body: some View {
        let lineWidth = max(3, (side * 0.1).rounded())
        let circumference = Double.pi * Double(side - lineWidth)
        let cap = Double(lineWidth / 2) / circumference
        let halfGap = Double(gap / 2) / circumference
        let filled = min(max(share, 0), 1) * arc
        let isFull = filled >= arc - 0.0001
        let ring = Circle().inset(by: lineWidth / 2)
        let rotation = Angle.degrees(90 + (1 - arc) * 180)

        ZStack {
            ZStack {
                if !isFull {
                    ring
                        .trim(from: filled > 0 ? filled + halfGap : 0, to: arc)
                        .stroke(Color.PrimaryText.opacity(0.12), style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                }

                if filled > 0 {
                    ring
                        .trim(from: 0, to: max(0.0001, filled - (isFull ? 0 : halfGap)))
                        .stroke(colour, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                }
            }
            .rotationEffect(rotation)
            // Rounded only at the ring's two outer ends, as ArcRing is.
            .mask(
                ring
                    .trim(from: cap, to: arc - cap)
                    .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(rotation)
            )

            icon
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

/// An account's icon on a neutral tile, the size and shape of a category's emoji tile, for rows that list accounts.
struct InsightsSymbolTile: View {
    let symbol: String
    /// Exactly this square, for a row that sizes its tile to its text.
    var side: CGFloat?

    var body: some View {
        if let side {
            InsightsSquareTile(side: side, fill: Color.PrimaryText.opacity(0.07)) {
                AccountIconView(symbol: symbol)
                    .font(.app(.body, weight: .bold))
                    .foregroundColor(Color.PrimaryText)
            }
        } else {
            tile
        }
    }

    var tile: some View {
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
    /// Exactly this square, for a row that sizes its tile to its text.
    var side: CGFloat?

    var body: some View {
        if let side {
            InsightsSquareTile(side: side, fill: total.shade) {
                AccountIconView(symbol: total.account.symbol)
                    .font(.app(.body, weight: .bold))
                    .foregroundColor(total.iconColour)
            }
        } else {
            tile
        }
    }

    var tile: some View {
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

    /// A group says it is one, so VoiceOver can tell it from a category.
    private var spokenName: String {
        total.slice.group == nil ? total.slice.name : String(localized: "\(total.slice.name), group")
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
            ? Text(verbatim: "\(spokenName), \(formatter.string(total.amount)), ") + Text("\(share)% of income")
            : Text("\(spokenName), \(formatter.string(total.amount)), \(share) percent of spending"))
        .accessibilityAddTraits(action != nil ? .isButton : [])
    }

    var content: some View {
        InsightsIconRow {
            InsightsCategoryTile(slice: total.slice, side: $0)
        } title: {
            Text(total.slice.name)
        } subtitle: {
            total.slice.income ? Text("\(share)% of income") : Text("\(share)% of spending")
        } trailing: {
            InsightsAmountText(amount: total.amount, formatter: formatter, font: .app(.body, weight: .medium))
        }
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
    /// Said over the empty tracks when there's nothing in the period.
    var emptyText: Text?
    /// Above the chart, on the left: what each bar is.
    var title: Text?
    /// Above the chart, on the right, when the average doesn't need that place: spending's forecast.
    var note: Text?
    /// Each bar's amount, inside it or just above it, without the currency. Only for a month's weeks: a week's days and
    /// a year's months are too thin for them.
    var showsValues = false
    var onSelect: ((InsightsBucket) -> Void)?

    @AppStorage("animated", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var animated: Bool = true
    @State private var revealed = false
    @State private var chartWidth: CGFloat = 0
    @State private var averageLabelWidth: CGFloat = 70
    @ScaledMetric(relativeTo: .footnote) private var averageLabelHeight: CGFloat = 22
    @ScaledMetric(relativeTo: .caption) private var valueHeight: CGFloat = 16

    private let height: CGFloat = 150
    private let labelBackground = Color.SettingsBackground

    // Headroom keeps the tallest bar off the top of its track.
    private var maxValue: Double {
        let maximum = max(buckets.map(\.value).max() ?? 0, average)
        return maximum > 0 ? maximum * 1.12 : 1
    }

    private var spacing: CGFloat {
        buckets.count > 20 ? 3 : (buckets.count > 8 ? 5 : (buckets.count > 5 ? 8 : 10))
    }

    private var radius: CGFloat {
        buckets.count > 20 ? 3 : (buckets.count > 8 ? 7 : (buckets.count > 5 ? 12 : 14))
    }

    private var barWidth: CGFloat {
        let count = CGFloat(max(buckets.count, 1))
        let width = chartWidth > 0 ? chartWidth : UIScreen.main.bounds.width - 64
        return (width - spacing * (count - 1)) / count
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

    // The label sits just above the line, or just below it when the line is too close to the top.
    private var averageLabelY: CGFloat {
        let gap: CGFloat = 3
        let above = averageY - gap - averageLabelHeight
        return above >= 0 ? above : min(averageY + gap, height - averageLabelHeight)
    }

    func barHeight(_ bucket: InsightsBucket) -> CGFloat {
        bucket.value > 0 ? max(8, height * bucket.value / maxValue) : 0
    }

    /// An amount fits inside its bar once the bar is a line of text and its margins tall.
    func valueInside(_ barHeight: CGFloat) -> Bool {
        barHeight >= valueHeight + 12
    }

    /// Whether the average's label, at the right end of its line, would cover a bar's amount. It moves above the
    /// chart then, and the line stays.
    var averageMovesUp: Bool {
        guard showsValues, showsAverage else { return false }
        let labelLeft = (chartWidth > 0 ? chartWidth : UIScreen.main.bounds.width - 64) - averageLabelWidth
        let labelTop = averageLabelY
        let labelBottom = labelTop + averageLabelHeight

        for (index, bucket) in buckets.enumerated() where bucket.value > 0 && !bucket.isFuture {
            let right = CGFloat(index) * (barWidth + spacing) + barWidth + 4
            guard right > labelLeft else { continue }
            let filled = barHeight(bucket)
            let top = valueInside(filled) ? height - filled + 7 : height - filled - 4 - valueHeight
            if top < labelBottom + 2, top + valueHeight > labelTop - 2 {
                return true
            }
        }
        return false
    }

    var averageText: Text {
        Text("avg ") + Text(formatter.compact(average)).fontWeight(.semibold)
    }

    var body: some View {
        VStack(spacing: 8) {
            if let title {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    title
                        .font(.app(.subheadline, weight: .semibold))
                        .foregroundColor(Color.SubtitleText)
                        .lineLimit(1)
                        .layoutPriority(1)

                    Spacer(minLength: 0)

                    Group {
                        if averageMovesUp {
                            averageText
                                .accessibilityLabel(Text("Average") + Text(" ") + Text(formatter.string(average)))
                        } else if let note {
                            note
                        }
                    }
                    .font(.app(.subheadline, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                }
                .padding(.bottom, 6)
            }

            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(Array(buckets.enumerated()), id: \.element.id) { index, bucket in
                    bar(bucket, index: index)
                }
            }
            .frame(height: height)
            // Behind the bars, as in the design: a bar covers the line, and its amount stays clear of it.
            .background(alignment: .topLeading) {
                if showsAverage {
                    Line()
                        .stroke(Color.SubtitleText, style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [3, 3]))
                        .frame(height: 1)
                        .offset(y: averageY)
                        .accessibilityHidden(true)
                }
            }
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { chartWidth = proxy.size.width }
                        .onChange(of: proxy.size.width) { chartWidth = $0 }
                }
            }
            .overlay(alignment: .topTrailing) {
                if showsAverage {
                    averageOverlay
                }
            }
            .overlay {
                if let emptyText, !buckets.contains(where: { $0.value > 0 }) {
                    InsightsEmptyChartLabel(text: emptyText)
                }
            }

            HStack(spacing: spacing) {
                ForEach(buckets) { bucket in
                    Text(bucket.label)
                        .font(.app(.footnote, weight: bucket.isCurrent ? .semibold : .medium))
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

    // The average's label, over the bars: its card-coloured capsule masks those it crosses. Moved above the chart,
    // it stays to be measured, unseen.
    var averageOverlay: some View {
        let movesUp = averageMovesUp

        return ZStack(alignment: .topTrailing) {
            averageText
                .font(.app(.footnote, weight: .medium))
                .foregroundColor(Color.SubtitleText)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6)
                .frame(height: averageLabelHeight)
                .background(labelBackground.opacity(0.9), in: Capsule())
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { averageLabelWidth = proxy.size.width }
                            .onChange(of: proxy.size.width) { averageLabelWidth = $0 }
                    }
                }
                .offset(y: averageLabelY)
                .opacity(movesUp ? 0 : 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Average") + Text(" ") + Text(formatter.string(average)))
        .accessibilityHidden(movesUp)
    }

    func bar(_ bucket: InsightsBucket, index: Int) -> some View {
        let filled = barHeight(bucket)
        let inside = valueInside(filled)
        let shown = revealed || !animated

        return Button {
            onSelect?(bucket)
        } label: {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.PrimaryText.opacity(bucket.isFuture ? trackOpacity / 2 : trackOpacity))

                if filled > 0 {
                    // On the card's colour, so a see-through colour still hides the average's line behind it.
                    // Every bar is drawn alike; only the current one's label stands out.
                    RoundedRectangle(cornerRadius: min(radius, filled / 2), style: .continuous)
                        .fill(colour)
                        .background(labelBackground, in: RoundedRectangle(cornerRadius: min(radius, filled / 2), style: .continuous))
                        .frame(height: shown ? filled : 0)
                        .animation(animated ? .spring(response: 0.55, dampingFraction: 0.85).delay(Double(index) * 0.02) : nil, value: revealed)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The fill can never draw outside its track, whatever the animation is doing.
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            // Outside the clip, so an amount a little wider than a thin bar isn't cut.
            .overlay(alignment: .bottom) {
                if showsValues, filled > 0, !bucket.isFuture {
                    Text(verbatim: formatter.bar(bucket.value))
                        .font(.app(.caption, weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(inside ? Color.PrimaryBackground : Color.PrimaryText)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(height: valueHeight)
                        // Above its bar, the amount breaks the average's line where they cross, in the track's
                        // own colour and no wider than it.
                        .background {
                            if !inside {
                                ZStack {
                                    labelBackground
                                    Color.PrimaryText.opacity(trackOpacity)
                                }
                                .frame(maxWidth: barWidth)
                            }
                        }
                        .padding(.bottom, inside ? filled - 7 - valueHeight : filled + 4)
                        .opacity(shown ? 1 : 0)
                        .animation(animated ? .easeOut(duration: 0.25).delay(0.3 + Double(index) * 0.02) : nil, value: revealed)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(onSelect == nil || bucket.value == 0 || bucket.isFuture)
        .accessibilityLabel("\(bucket.accessibilityDate), \(formatter.string(bucket.value))")
    }
}

/// Says a chart has nothing to show, on the card's colour over its empty tracks.
struct InsightsEmptyChartLabel: View {
    let text: Text

    var body: some View {
        text
            .font(.app(.subheadline, weight: .medium))
            .foregroundColor(Color.SubtitleText)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.SettingsBackground, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.PrimaryText.opacity(0.05), lineWidth: 1))
            .allowsHitTesting(false)
    }
}

/// Transfers in above the line and out below it, per bucket: in, in the text colour, out, softer.
struct InsightsSplitChart: View {
    let buckets: [InsightsBucket]
    let incoming: [Double]
    let outgoing: [Double]
    let formatter: InsightsFormatter
    /// Said over the chart when nothing moved in the period.
    var emptyText: Text?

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
                            bar(index < incoming.count ? incoming[index] : 0, colour: Color.PrimaryText, index: index, alignment: .bottom)

                            bar(index < outgoing.count ? outgoing[index] : 0, colour: Color.PrimaryText.opacity(0.35), index: index, alignment: .top)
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

                if let emptyText, !incoming.contains(where: { $0 > 0 }), !outgoing.contains(where: { $0 > 0 }) {
                    InsightsEmptyChartLabel(text: emptyText)
                }
            }
            .frame(height: half * 2 + 2)

            HStack(spacing: spacing) {
                ForEach(buckets) { bucket in
                    Text(bucket.label)
                        .font(.app(.footnote, weight: bucket.isCurrent ? .semibold : .medium))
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

    // With nothing selected, the one containing today is labelled in the text colour.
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
                        .font(.app(.footnote, weight: isEmphasised(index) ? .semibold : .medium))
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
                // Only a picked bar sets the others back.
                .opacity(selected.map { $0 == index ? 1 : 0.45 } ?? 1)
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
                .presentationDetents(SheetDetents.halfThenFull)
                .fullHeightSheetOnPad()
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
        .diagnosedSheet("insightsEditTransaction", item: $sheetManager.toEdit.unlessDeleted, onDismiss: {
            sheetManager.toEdit = nil
        }) { transaction in
            EntryEditor(transaction: transaction)
        }
        .environmentObject(sheetManager)
        .onReceive(didSave) { _ in
            refreshID = UUID()
        }
        .sideBarSheet {
            SideBarCloseItem(isBack: path.count > 1) { goBack() }
        }
        #if DEBUG
        .overlay(alignment: .bottomLeading) {
            // HomeView's count is under this sheet; UI tests read this one while it's open.
            if UITestProbe.isEnabled {
                UITestProbeLabel()
                    .padding(.leading, 4)
            }
        }
        #endif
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
            return Text(period.bucketTitle(for: date))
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
        let converter = InsightsAccountFilter.converter()
        let total = items.total(using: converter).value
        let periodItems = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: income, slice: slice)
        let spent = periodItems.total(using: converter).value
        let average = spent / Double(insightsAverageSpan(dataController, period: period, firstDay: firstDay))
        // A week compares its days with the daily average, and a year of a long custom range its months with the
        // monthly one.
        let perBar = period.barsAreGroups ? total / Double(period.elapsedDays(in: date)) : total
        let ratio = average > 0 ? perBar / average : 0

        return VStack(spacing: 20) {
            InsightsSheetSummary(amount: total, formatter: formatter, caption: ratioCaption(ratio, monthly: period.countsMonths))

            InsightsTallyList(title: period.bucketTitle(for: date), items: items, formatter: formatter, sign: income ? "+" : "", dateFormat: period.type == 1 ? "jmm" : "dMMM")
        }
    }

    func changeCaption(_ change: Int?, increaseIsGood: Bool) -> Text {
        guard let change else { return Text("") }
        let tint = (change > 0) == increaseIsGood ? Color.IncomeGreen : Color.AlertRed

        return Text(" · ") + (Text(Image(systemName: change > 0 ? "arrow.up" : "arrow.down")).fontWeight(.semibold) + Text(" \(abs(change))%")).foregroundColor(tint)
    }

    func categoryContent(_ slice: CategorySlice) -> some View {
        let items = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: slice.income, slice: slice)
        let converter = InsightsAccountFilter.converter()
        let total = items.total(using: converter).value
        let allTotal = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: slice.income).total(using: converter).value
        let share = allTotal > 0 ? Int((total / allTotal * 100).rounded()) : 0

        let dates = InsightsSeries.make(dataController, period: period, income: slice.income, accounts: InsightsAccountFilter.predicate(in: dataController)).dates
        var values = [Date: Double]()
        for (index, bucketStart) in dates.enumerated() {
            let bucketEnd = index + 1 < dates.count ? dates[index + 1] : period.end
            values[bucketStart] = items.filter { $0.wrappedDate >= bucketStart && $0.wrappedDate < bucketEnd }.total(using: converter).value
        }
        let buckets = period.chartBuckets(period.buckets(dates: dates, values: values))
        let average = period.chartAverage(total / Double(insightsAverageSpan(dataController, period: period, firstDay: firstDay)))
        let change = insightsCategoryChange(dataController, period: period, slice: slice, amount: total)

        return VStack(spacing: 24) {
            VStack(spacing: 12) {
                InsightsCategoryTile(slice: slice, large: true)

                InsightsSheetSummary(amount: total, formatter: formatter, caption: Text("\(share)%") + Text(" ") + Text(slice.income ? "of income" : "of spending") + changeCaption(change, increaseIsGood: slice.income))
            }

            if slice.group != nil {
                // A group is its split by category first, above the chart so the half-height sheet shows it. Each row
                // opens that category.
                let split = InsightsCategoryTotal.make(from: items, of: allTotal, using: converter)
                if !split.isEmpty {
                    VStack(spacing: 8) {
                        InsightsShareBar(categories: split)
                            .padding(.horizontal, 20)

                        categoryRows(split)
                    }
                }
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
        let categories = InsightsCategoryTotal.make(from: items, groupedIn: dataController.container.viewContext, income: income)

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
        let converter = InsightsAccountFilter.converter()
        let expenses = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: false)
        let totals = InsightsAccountTotal.make(from: expenses)
        let summary = totals.first { $0.account == account } ?? InsightsAccountTotal(account: account, amount: 0, share: 0)
        let items = expenses.filter { $0.accountChoice == account }
        let share = Int((summary.share * 100).rounded())

        let dates = InsightsSeries.make(dataController, period: period, income: false, accounts: InsightsAccountFilter.predicate(in: dataController)).dates
        var values = [Date: Double]()
        for (index, bucketStart) in dates.enumerated() {
            let bucketEnd = index + 1 < dates.count ? dates[index + 1] : period.end
            values[bucketStart] = items.filter { $0.wrappedDate >= bucketStart && $0.wrappedDate < bucketEnd }.total(using: converter).value
        }
        let buckets = period.chartBuckets(period.buckets(dates: dates, values: values))
        let average = period.chartAverage(summary.amount / Double(insightsAverageSpan(dataController, period: period, firstDay: firstDay)))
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
            emptyTitle: period.type == 1 ? "No logs this week" : (period.type == 2 ? "No logs this month" : (period.type == 3 ? "No logs this year" : "No logs yet"))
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

/// The time frame menu beside a custom range's picker, in place of the stepper: the log's date filter and Insights.
struct CustomDatePeriodBar: View {
    @Binding var selection: ChartTimeFrame
    @Binding var showMenu: Bool
    let options: [ChartTimeFrame]
    @Binding var dates: ClosedRange<Date>
    let firstLoggedDate: Date?
    var isSearching = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            DatePeriodMenu(selection: $selection, showMenu: $showMenu, options: options)
            CustomDateRangePicker(dates: $dates, firstLoggedDate: firstLoggedDate, isSearching: isSearching)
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
