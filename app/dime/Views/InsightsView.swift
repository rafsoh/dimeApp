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
    @EnvironmentObject private var filterModel: LogFilterModel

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
        let narrowing: LogFilters
        let refreshID: UUID

        /// Whether only the data moved on, not what's being looked at.
        func isSameView(as other: DashboardKey) -> Bool {
            period == other.period && incomeTracking == other.incomeTracking && breaksDownByAccount == other.breaksDownByAccount
                && account == other.account && currency == other.currency && firstWeekday == other.firstWeekday && narrowing == other.narrowing
        }
    }

    struct LoadedDashboard {
        /// A new one each time it's worked out.
        let id = UUID()
        let key: DashboardKey
        let data: InsightsDashboardData
    }

    var dashboardKey: DashboardKey {
        DashboardKey(period: period, incomeTracking: incomeTracking, firstDay: firstDay, breaksDownByAccount: !accounts.isEmpty && selectedAccount == nil, account: insightsAccount, currency: currency, firstWeekday: firstWeekday, narrowing: filterModel.filters.insightsNarrowing, refreshID: refreshID)
    }

    // Saves arrive in bursts while CloudKit imports, each one changing the key. Waiting a moment lets the
    // burst cancel this and be counted once. Stepping to another period or account doesn't wait.
    private func loadDashboard() async {
        let key = dashboardKey

        if let dashboard, dashboard.key.isSameView(as: key) {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }

        guard !Task.isCancelled else { return }

        let account = selectedAccount
        let looks = await InsightsLooks.load(period: key.period, narrowing: key.narrowing, account: account, firstDay: key.firstDay)
        guard !Task.isCancelled else { return }

        InsightsFilter.current = key.narrowing
        let data = InsightsDashboardData(period: key.period, dataController: dataController, incomeTracking: key.incomeTracking, firstDay: key.firstDay, breaksDownByAccount: key.breaksDownByAccount, selection: account, looks: looks, caption: filterCaption)
        // The bars move to what a filter leaves of them. A new period or account starts its own.
        let isNarrowed = dashboard.map { $0.key.narrowing != key.narrowing && $0.key.period == key.period && $0.key.account == key.account } ?? false
        withAnimation(isNarrowed ? LogFilterMotion.spring : nil) {
            dashboard = LoadedDashboard(key: key, data: data)
        }
        await countTransactions(key)
    }

    // MARK: Filters

    private var filterCaption: String {
        filterModel.filters.caption(in: dataController.container.viewContext, accounts: accountChoices, currency: currency, calendar: TransactionSearchQuery.appCalendar())
    }

    /// For the filters' heading: what's on the side that's picked, in this period.
    private func countTransactions(_ key: DashboardKey) async {
        guard filterModel.isFiltering else { return }
        var counted = filterModel.filters
        counted.show(.period(key.period))
        var side = InsightsSide.resolved(sideKey, incomeTracking: key.incomeTracking, account: selectedAccount != nil)
        if let data = dashboard?.data, data.isNarrowed {
            let sides = InsightsDashboard.narrowedSides(spent: data.spent, income: data.income)
            if !sides.contains(side) { side = sides[0] }
        }
        switch side {
        case .spent: counted.kinds = [.expense]
        case .income: counted.kinds = [.income]
        case .transfers: counted.kinds = [.transfer]
        }
        await filterModel.reader.load(counted, search: nil)
    }

    /// One account is kept between launches, as it was when it had a menu of its own.
    private func restoreAccount() {
        if !filterModel.hasAccount {
            filterModel.hasAccount = true
            if let selectedAccount { filterModel.filters.base.accounts = [selectedAccount.key] }
        }
        insightsAccount = filterModel.filters.onlyAccount ?? ""
    }

    /// Goes to the dates the Log had, when it opened Insights.
    private func openFromLog() {
        guard let log = filterModel.opening else { return }
        filterModel.opening = nil
        let period = log.insightsPeriod(firstDay: firstDay, firstDayOfMonth: firstDayOfMonth)
        if period.isCustom {
            let last = Calendar.current.date(byAdding: .day, value: -1, to: period.end) ?? period.start
            customDates = period.start...max(period.start, last)
            showsCustom = true
        } else {
            showsCustom = false
            chartType = period.type
            // After onChange(of: chartType) has gone back to the current one.
            DispatchQueue.main.async {
                periodStart = period.start == currentStart ? nil : period.start
            }
        }
    }

    /// Lets go of categories and accounts that were deleted.
    private func refreshFilters() {
        let filters = filterModel.filters
        guard !filters.isEmpty else { return }
        let kept = filters.withoutMissing(in: dataController.container.viewContext, accounts: Array(accounts))
        if kept != filters { filterModel.filters = kept }
    }

    private var filterButton: some View {
        let isOn = filterModel.isFiltering

        return GlassIconButton(
            systemName: "line.3.horizontal.decrease",
            accessibilityLabel: "Filter",
            foreground: isOn ? .LightIcon : .PrimaryText,
            tint: isOn ? .DarkBackground : .glassTint,
            fallback: isOn ? .DarkBackground : .SecondaryBackground
        ) {
            if filterModel.isOpen {
                filterModel.close()
            } else {
                filterModel.open()
            }
        }
        .accessibilityValue(Text(verbatim: isOn ? filterCaption : ""))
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
                                UnchangedInsights(
                                    id: dashboard.id,
                                    side: InsightsSide.resolved(sideKey, incomeTracking: dashboard.key.incomeTracking, account: dashboard.data.selection != nil),
                                    currency: selectedAccount?.currency(mainCurrency: currency) ?? currency,
                                    showCents: showCents
                                ) { side in
                                    InsightsDashboard(data: dashboard.data, side: side, incomeTracking: dashboard.key.incomeTracking, formatter: formatter, onSide: { side in
                                        sideKey = side.rawValue
                                    }) { selection in
                                        route = selection
                                    }
                                }
                                .equatable()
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
                            let targets = ["setAside": InsightsDashboard.setAsideCardID, "largest": InsightsDashboard.largestCardID, "recurring": InsightsDashboard.recurringCardID]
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
                if !transactions.isEmpty {
                    HStack(spacing: 8) {
                        GlassIconButton(systemName: "calendar.day.timeline.left", accessibilityLabel: "Activity") {
                            InsightsFilter.current = filterModel.filters.insightsNarrowing
                            route = .activityCalendar
                        }
                        .accessibilityHint(Text("View Transactions"))
                        filterButton
                    }
                }
            }
        }
        .background(Color.PrimaryBackground)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .onReceive(didSave) { _ in
            refreshFilters()
            refreshID = UUID()
        }
        .onAppear {
            restoreAccount()
            openFromLog()
        }
        .onChange(of: filterModel.opening) { _ in openFromLog() }
        .onChange(of: filterModel.filters.base.accounts) { _ in
            let key = filterModel.filters.onlyAccount ?? ""
            if insightsAccount != key { insightsAccount = key }
        }
        .onChange(of: sideKey) { _ in
            Task { await countTransactions(dashboardKey) }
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
        .onChange(of: insightsAccount) { key in
            if key != filterModel.filters.onlyAccount ?? "" { filterModel.filters.base.accounts = key.isEmpty ? [] : [key] }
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
            // `-insightsMenu period` opens that menu and `-insightsFilters` the filters, for screenshots.
            // `-insightsCategories food,coffee` narrows to those.
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-insightsMenu") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { showTimeMenu = true }
            }
            if let index = arguments.firstIndex(of: "-insightsCategories"), index + 1 < arguments.count {
                let names = arguments[index + 1].lowercased().split(separator: ",").map(String.init)
                let request: NSFetchRequest<Category> = Category.fetchRequest()
                let categories = dataController.results(for: request).filter { names.contains($0.wrappedName.lowercased()) }
                filterModel.filters.base.categories = Set(categories.map { .category($0.objectID) })
            }
            if arguments.contains("-insightsFilters") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { filterModel.open() }
            }
        }
        .onAppear {
            // `-insightsSheet category|categories|accounts|account|cashFlow|calendar|recurring|largest` opens that sheet, for screenshots and UI tests.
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
            } else if value == "calendar" {
                InsightsFilter.current = filterModel.filters.insightsNarrowing
                route = .activityCalendar
            } else if value == "recurring" {
                route = .recurring
            } else if value == "largest" {
                route = .largest(income: income)
            } else if value == "accounts" {
                route = .allAccounts
            } else if value == "account" {
                let expenses = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: false)
                if let top = InsightsAccountTotal.make(from: expenses, using: InsightsAccountFilter.converter()).first {
                    route = .account(top.account)
                }
            } else {
                let items = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: income)
                if let top = InsightsCategoryTotal.make(from: items, using: InsightsAccountFilter.converter()).first {
                    route = .category(top.slice)
                }
            }
        }
        #endif
        .diagnosedSheet("insightsDetail", item: $route) { selection in
            InsightsDetailSheet(route: selection, period: period, firstDay: firstDay, formatter: formatter, calendarScope: filterCaption)
                .environmentObject(dataController)
        }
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

    var recurringKind: RecurringCalendar.Kind {
        if isCustom { return .custom }
        if isQuarter { return .quarter }
        return type == 0 ? .day : (type == 1 ? .week : (type == 2 ? .month : .year))
    }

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

    /// Shares are of `denominator`, or of these transactions' own total without one. In the main currency, as budgets
    /// are, unless given another converter: Insights passes `InsightsAccountFilter.converter()`.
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
    let base = insightsTransactions(dataController, from: previous.start, to: cutoff, income: slice.income, slice: slice).total(using: InsightsAccountFilter.converter()).value

    guard base > 0, amount > 0 else { return nil }

    let percent = Int(((amount - base) / base * 100).rounded())
    return percent == 0 ? nil : percent
}

func insightsAccountChange(_ dataController: DataController, period: InsightsPeriod, account: AccountChoice, amount: Double) -> Int? {
    guard period.comparesWithPrevious else { return nil }
    let previous = period.shifted(by: -1)
    let cutoff = period.previousComparisonEnd()
    let base = insightsTransactions(dataController, from: previous.start, to: cutoff, income: false, account: account).total(using: InsightsAccountFilter.converter()).value

    guard base > 0, amount > 0 else { return nil }

    let percent = Int(((amount - base) / base * 100).rounded())
    return percent == 0 ? nil : percent
}

struct InsightsProjection {
    let amount: Double
    let change: Double?

    static func make(_ dataController: DataController, period: InsightsPeriod, expenses: [Transaction], previous: Double, firstDay: Date?, recurring: [InsightsRecurringCharge]) -> InsightsProjection? {
        // A custom range ends today at the latest, so there's nothing left of it to forecast.
        guard period.isCurrent, !period.isCustom, !expenses.isEmpty else { return nil }

        let converter = InsightsAccountFilter.converter()
        func everyday(_ transactions: [Transaction]) -> [SpendingForecast.Expense] {
            transactions.filter { !$0.onceRecurring && !$0.isBalanceAdjustment }.map { transaction in
                SpendingForecast.Expense(date: transaction.wrappedDate, amount: [transaction].total(using: converter).value, name: transaction.displayTitle)
            }
        }
        guard let amount = SpendingForecast.amount(
            spent: expenses.total(using: converter).value,
            expenses: everyday(expenses),
            history: everyday(insightsTransactions(dataController, from: SpendingForecast.historyStart(before: period.start), to: period.start, income: false)),
            scheduled: recurring.reduce(0) { $0 + $1.total(from: period.start, to: period.end) },
            from: period.start, to: period.end, firstDay: firstDay
        ) else { return nil }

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
        let converter = InsightsAccountFilter.converter()
        guard period.hasFlexibleBars || !InsightsFilter.current.isEmpty else {
            let insights = dataController.getInsights(type: period.type, date: period.start, income: income, accounts: accounts, using: converter)
            return InsightsSeries(amount: insights.amount, dates: insights.dates, values: insights.dateDictionary, report: insights.report)
        }

        // A year's bars are the user's months, which can start on any day.
        let dates = period.type == 3 ? yearMonthBarStarts(year: period.start) : period.dataDates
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

/// Spending or income in a period, in the account Insights shows and past its filters. Transfers are neither.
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

    let narrowing = InsightsFilter.current
    if !narrowing.isEmpty {
        predicates.append(narrowing.predicate(in: dataController.container.viewContext))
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

    let transactions = dataController.results(for: request)
    guard narrowing.needsReading else { return transactions }
    // Filter amounts are in the main currency, whatever the account shown keeps its own in.
    let converter = CurrencyConverter.current()
    return transactions.filter { narrowing.passes($0, on: $0.wrappedDate, converter: converter) }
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

/// Leaves the dashboard alone until something it shows changes. Insights is redrawn as its filters open, which would
/// otherwise go through every chart and card right as they start to move.
private struct UnchangedInsights<Content: View>: View, Equatable {
    let id: UUID
    let side: InsightsSide
    let currency: String
    let showCents: Bool
    @ViewBuilder let content: (InsightsSide) -> Content

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.side == rhs.side && lhs.currency == rhs.currency && lhs.showCents == rhs.showCents
    }

    var body: some View { content(side) }
}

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
    let recurring: RecurringCalendar
    let accountTotals: [InsightsAccountTotal]
    let setAside: InsightsSetAside?
    let overview: InsightsOverview
    let pace: InsightsPace?
    let isNarrowed: Bool
    let caption: String
    let looks: InsightsLooks?

    static let accountsCardID = "accountsCard"
    static let setAsideCardID = "setAsideCard"
    static let largestCardID = "largestCard"
    static let recurringCardID = "recurringCard"

    @AppStorage(RecurringEmptyCard.hiddenKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var hidesRecurring = false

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
        incomeTracking || selection != nil || isNarrowed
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
            if isNarrowed {
                // Filtered, it's only about what's left: whole accounts' balances aren't.
                tileRow
            } else if selection != nil {
                balanceRow

                if let pace {
                    InsightsPaceCard(pace: pace, formatter: formatter)
                }
            } else {
                netWorthRow
            }

            // A lone Spent card picks nothing: an account without income tracking or transfers skips the row.
            if tiles.count > 1, !isNarrowed {
                tileRow
            }

            chartCard
        } else {
            topCard
        }
    }

    /// With a calendar on the left of a wide screen, goals and debts go on the right to even the columns out.
    var hasRecurringCalendar: Bool {
        !isNarrowed && !recurring.isEmpty && (period.isCurrent || !recurring.payments.isEmpty)
    }

    /// On a wide screen, the cards under the totals and chart: recurring charges, and goals and debts without any.
    @ViewBuilder
    var wideLeadingCards: some View {
        switch side {
        case .transfers:
            EmptyView()
        case .spent, .income:
            if showsIncome || !hasRecurringCalendar {
                wideSetAsideCard
            }

            if !showsIncome {
                recurringCard
            }
        }
    }

    @ViewBuilder
    var wideSetAsideCard: some View {
        if !showsIncome || !hasTiles, let setAside {
            setAsideCard(setAside)
                .id(Self.setAsideCardID)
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
            if showsCategories {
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

            if !showsIncome, hasRecurringCalendar {
                wideSetAsideCard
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

            if showsCategories {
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

            // What moved into goals and debts is spending's neighbour: money that left everyday accounts.
            if hasTiles, !showsIncome, let setAside {
                setAsideCard(setAside)
                    .id(Self.setAsideCardID)
            }

            // Last, since a year of it is taller than a screen.
            if !showsIncome {
                recurringCard
            }
        }
    }

    /// One category that was filtered to has nothing to break down.
    var showsCategories: Bool {
        isNarrowed ? categories.count > 1 : !categories.isEmpty
    }

    // MARK: Net and balance

    /// Every account's balance together, how it moved through the period, and the period's net beside it.
    var netWorthRow: some View {
        summaryRow(title: Text("Net worth"), amount: overview.endBalance, sign: signOf(overview.endBalance, plus: false), pill: netPill, note: carriedOverNote) {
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
        summaryRow(title: Text("Balance") + Text(verbatim: selection.map { " · \($0.name)" } ?? ""), amount: overview.endBalance, sign: signOf(overview.endBalance, plus: false), pill: balancePill, note: carriedOverNote) {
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

    func summaryRow<Chart: View>(title: Text, amount: Double, sign: String, pill: InsightsPill?, note: Text? = nil, @ViewBuilder chart: () -> Chart) -> some View {
        InsightsCard {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    InsightsCardTitle(text: title)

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
        // Filtered, a side with nothing on it is only in the way: food is never income.
        if isNarrowed {
            let sides = Self.narrowedSides(spent: spent, income: incomeTracking ? income : 0)
            return sides.map { $0 == .income ? Tile(side: .income, title: "Income", amount: income) : Tile(side: .spent, title: "Spent", amount: spent) }
        }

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

    static func narrowedSides(spent: Double, income: Double) -> [InsightsSide] {
        guard income > 0 else { return [.spent] }
        return spent > 0 ? [.spent, .income] : [.income]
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
            (Text(tile.title) + Text(verbatim: isNarrowed && tile.side == side ? " · \(caption)" : ""))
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
                InsightsChartPager(looks: side == .spent ? looks : nil, period: period, formatter: formatter) {
                    VStack(alignment: .leading, spacing: 0) {
                        chart
                    }
                }

                if side != .transfers {
                    ConversionNote(report: shown.amountReport)
                        .padding(.top, 4)
                        .padding(.horizontal, 16)
                }
            }
            .padding(.vertical, 16)
        }
    }

    @ViewBuilder
    var chart: some View {
        switch side {
        case .spent, .income:
            InsightsBarChart(buckets: chartBuckets, average: chartAverage, formatter: formatter, emptyText: emptyChartText, title: chartTitle, note: forecast, showsValues: period.showsBarValues, stack: chartStack) { bucket in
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

    /// Each bar's categories from the bottom up, in their colours.
    var chartStack: [InsightsBarChart.Layer] {
        shown.stack.map { InsightsBarChart.Layer(colour: $0.slice.tokenColour, values: period.chartValues($0.values)) }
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
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 0) {
                    InsightsCardTitle("Spent")

                    InsightsAmountText(amount: amount, formatter: formatter, font: .app(.largeTitle, weight: .semibold))
                        .padding(.top, 4)

                    ConversionNote(report: shown.amountReport)

                    if let spentPill = pill(for: .spent, compact: false) {
                        spentPill
                            .padding(.top, 8)
                    }
                }
                .padding(.horizontal, 16)

                InsightsChartPager(looks: looks, period: period, formatter: formatter) {
                    InsightsBarChart(buckets: chartBuckets, average: chartAverage, formatter: formatter, emptyText: emptyChartText, title: chartTitle, note: forecast, showsValues: period.showsBarValues) { bucket in
                        onSelect(.bucket(bucket.date, income: false))
                    }
                    .id("\(period.start.timeIntervalSince1970)-\(period.end.timeIntervalSince1970)-spent")
                }
            }
            .padding(.vertical, 16)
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

                // Filtered, the rows say which colour in the bars is which.
                ForEach(categories.prefix(isNarrowed ? 8 : 3)) { total in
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

    /// What repeats, by day. Nothing in a period gone by that had none, and a single row to start with that can be
    /// put away for good.
    @ViewBuilder
    var recurringCard: some View {
        if recurring.isEmpty {
            if period.isCurrent, !hidesRecurring, !isNarrowed {
                RecurringEmptyCard {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        hidesRecurring = true
                    }
                }
                .id(Self.recurringCardID)
            }
        } else if hasRecurringCalendar {
            RecurringCalendarCard(calendar: recurring, formatter: formatter, onSelect: onSelect)
                .id(Self.recurringCardID)
        }
    }

    init(data: InsightsDashboardData, side: InsightsSide, incomeTracking: Bool, formatter: InsightsFormatter, onSide: @escaping (InsightsSide) -> Void, onSelect: @escaping (InsightsRoute) -> Void) {
        let sides = Self.narrowedSides(spent: data.spent, income: data.income)
        let side = data.isNarrowed && !sides.contains(side) ? sides[0] : side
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
        isNarrowed = data.isNarrowed
        caption = data.caption
        looks = data.looks
        // The data can trail a save by a moment, so a record deleted in it, or synced away, is left out until
        // the totals catch up rather than drawn from a deleted object.
        categories = shown.categories.filter { $0.slice.category?.isGone != true && $0.slice.group?.isGone != true }
        largest = shown.largest.filter { !$0.isGone }
        recurring = data.recurring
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
        let accountTotals: [InsightsAccountTotal]
        /// The categories in each bar, when Insights is filtered to more than one.
        let stack: [InsightsStackPart]
    }

    let period: InsightsPeriod
    /// Filtered by more than a single account. What's about whole accounts, such as net worth and goals, is left out.
    let isNarrowed: Bool
    /// What it's filtered to, in a few words.
    let caption: String
    /// More to see in spending than its bars.
    let looks: InsightsLooks?
    /// Both sides are worked out up front, so switching between them redraws without fetching.
    let spentSide: Side
    /// Nil without income tracking.
    let incomeSide: Side?
    let spent: Double
    let income: Double
    let net: Double
    /// What repeats, by day: what was logged, and what's still to come.
    let recurring: RecurringCalendar
    let setAside: InsightsSetAside?
    /// The account Insights shows, or nil for every account.
    let selection: AccountChoice?
    /// One account's balance and transfers, or net worth across every account.
    let overview: InsightsOverview
    /// Where the goal or debt shown is heading, in the period in progress.
    let pace: InsightsPace?

    init(period: InsightsPeriod, dataController: DataController, incomeTracking: Bool, firstDay: Date?, breaksDownByAccount: Bool = false, selection: AccountChoice? = nil, looks: InsightsLooks? = nil, caption: String = "") {
        let isNarrowed = !InsightsFilter.current.isEmpty
        let stacks = !InsightsFilter.current.base.categories.isEmpty
        let converter = InsightsAccountFilter.converter()
        // Picked categories are shown each on its own, a picked group's too.
        func categoryTotals(_ items: [Transaction], income: Bool) -> [InsightsCategoryTotal] {
            stacks ? InsightsCategoryTotal.make(from: items, using: converter) : InsightsCategoryTotal.make(from: items, groupedIn: dataController.container.viewContext, income: income, using: converter)
        }
        self.isNarrowed = isNarrowed
        self.looks = looks
        self.caption = caption
        self.period = period
        self.selection = selection
        let accounts = InsightsAccountFilter.predicate(in: dataController)
        let span = Double(insightsAverageSpan(dataController, period: period, firstDay: firstDay))

        // A period in progress compares with the last one up to the same point: a salary not paid yet isn't a
        // drop, and the first days of a month aren't a fall in spending. A custom range compares with nothing.
        let compares = period.comparesWithPrevious
        let last = period.shifted(by: -1)
        let cutoff = period.previousComparisonEnd()
        let baseSpent = compares ? insightsTransactions(dataController, from: last.start, to: cutoff, income: false).total(using: converter).value : 0

        let spentInsights = InsightsSeries.make(dataController, period: period, income: false, accounts: accounts)
        let lastSpent = compares ? InsightsSeries.make(dataController, period: last, income: false, accounts: accounts) : nil
        let expenses = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: false)
        let charges = InsightsRecurringCharge.make(dataController)
        let recurring = period.isCurrent ? charges : []
        self.recurring = RecurringCalendar.make(dataController, kind: period.recurringKind, interval: DateInterval(start: period.start, end: max(period.start, period.end)), charges: charges)
        // Some categories, days or amounts alone say little about how the rest of the period will go.
        let projection = isNarrowed ? nil : InsightsProjection.make(dataController, period: period, expenses: expenses, previous: lastSpent?.amount ?? 0, firstDay: firstDay, recurring: recurring)
        // A forecast is of the whole period, so it compares with the whole of the last one.
        let spentBase = projection != nil ? lastSpent?.amount ?? 0 : baseSpent
        let spentCompared = projection?.amount ?? spentInsights.amount
        let spentTotals = categoryTotals(expenses, income: false)
        spentSide = Side(
            buckets: period.buckets(dates: spentInsights.dates, values: spentInsights.values),
            amount: spentInsights.amount,
            amountReport: spentInsights.report,
            average: spentInsights.amount / span,
            change: spentBase > 0 && spentInsights.amount > 0 ? (spentCompared - spentBase) / spentBase : nil,
            previous: spentBase,
            projection: projection,
            categories: spentTotals,
            largest: insightsLargestFirst(expenses, limit: 3),
            accountTotals: breaksDownByAccount ? InsightsAccountTotal.make(from: expenses, using: converter) : [],
            stack: stacks ? InsightsStackPart.make(from: expenses, totals: spentTotals, dates: spentInsights.dates, converter: converter) : []
        )

        if incomeTracking {
            let incomeInsights = InsightsSeries.make(dataController, period: period, income: true, accounts: accounts)
            let base = compares ? insightsTransactions(dataController, from: last.start, to: cutoff, income: true).total(using: converter).value : 0
            let items = insightsTransactions(dataController, from: period.start, to: period.queryEnd, income: true)
            let totals = categoryTotals(items, income: true)
            incomeSide = Side(
                buckets: period.buckets(dates: incomeInsights.dates, values: incomeInsights.values),
                amount: incomeInsights.amount,
                amountReport: incomeInsights.report,
                average: incomeInsights.amount / span,
                change: base > 0 && incomeInsights.amount > 0 ? (incomeInsights.amount - base) / base : nil,
                previous: base,
                projection: nil,
                categories: totals,
                largest: insightsLargestFirst(items, limit: 3),
                accountTotals: breaksDownByAccount ? InsightsAccountTotal.make(from: items, using: converter) : [],
                stack: stacks ? InsightsStackPart.make(from: items, totals: totals, dates: incomeInsights.dates, converter: converter) : []
            )
        } else {
            incomeSide = nil
        }

        spent = spentInsights.amount
        income = incomeSide?.amount ?? 0
        net = income - spentInsights.amount

        // Without a last period there's no faded lead into the balance line, and no transfers to compare with.
        overview = isNarrowed ? InsightsOverview() : InsightsOverview.make(dataController, period: period, dates: spentSide.buckets.map(\.date), previousDates: lastSpent?.dates ?? [], previousCutoff: cutoff, selection: selection)
        // Across every account only: what moved into goals and debts isn't one account's.
        setAside = selection == nil && !isNarrowed ? InsightsSetAside.make(dataController, from: period.start, to: period.queryEnd) : nil
        pace = period.isCurrent && !isNarrowed ? selection?.account.flatMap { InsightsPace.make(account: $0, converter: converter) } : nil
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

    // MARK: Words

    private var words: InsightsPaceWords { InsightsPaceWords(pace: pace, money: formatter.rounded) }

    var headline: Text { Text(verbatim: words.headline) }

    var detail: String? { words.detail }

    var progressText: String { words.progressText }

    var targetText: String { words.targetText }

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
        InsightsPaceWords.percent(share)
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
        let money = items.total(using: InsightsAccountFilter.converter())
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
    /// What each bar is made of, from the bottom up. Empty for plain bars.
    var stack: [Layer] = []
    var onSelect: ((InsightsBucket) -> Void)?

    struct Layer {
        let colour: Color
        /// One for each bar.
        let values: [Double]
    }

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
        // Amounts always go above a stacked bar, the tallest too.
        return maximum > 0 ? maximum * (stack.isEmpty ? 1.12 : 1.18) : 1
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
        stack.isEmpty && barHeight >= valueHeight + 12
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

    @ViewBuilder
    func barFill(_ bucket: InsightsBucket, index: Int, height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(radius, height / 2), style: .continuous)
        let layers = stack.filter { $0.values.indices.contains(index) && $0.values[index] > 0 }

        if layers.isEmpty || bucket.value <= 0 {
            shape.fill(colour)
        } else {
            GeometryReader { proxy in
                VStack(spacing: 0) {
                    ForEach(Array(layers.enumerated().reversed()), id: \.offset) { _, layer in
                        Rectangle()
                            .fill(layer.colour)
                            .frame(height: proxy.size.height * CGFloat(layer.values[index] / bucket.value))
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .clipShape(shape)
        }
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
                    barFill(bucket, index: index, height: filled)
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
    case activityCalendar
    case recurring
    case recurringMonth(Date)
    case recurringDay(Date)
    case recurringYear(Date)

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
        case .activityCalendar:
            return "activityCalendar"
        case .recurring:
            return "recurring"
        case let .recurringMonth(date):
            return "recurringMonth-\(date.timeIntervalSince1970)"
        case let .recurringDay(date):
            return "recurringDay-\(date.timeIntervalSince1970)"
        case let .recurringYear(date):
            return "recurringYear-\(date.timeIntervalSince1970)"
        }
    }
}

struct InsightsDetailSheet: View {
    let period: InsightsPeriod
    let firstDay: Date?
    let formatter: InsightsFormatter

    let calendarScope: String

    @State private var path: [InsightsRoute]
    @State private var activityMonth: Date?
    @State private var activityDay: Date?
    /// The month the recurring calendar was stepped to. Kept here, since a save draws the content again.
    @State private var recurringMonth: Date?
    /// The day selected in it, the one tapped on the card to begin with.
    @State private var recurringDay: Date?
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
                // Half a screen cuts a month's calendar off from its list.
                .halfThenFullSheet(opensFull: opensFull)
                .presentationDragIndicator(.hidden)
        } else {
            content
        }
    }

    private var opensFull: Bool {
        switch path.first {
        case .activityCalendar, .recurring, .recurringMonth, .recurringDay, .recurringYear: return true
        default: return false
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
        .onReceive(NotificationCenter.default.publisher(for: ExchangeRateStore.didChangeNotification)) { _ in
            if case .activityCalendar = route { refreshID = UUID() }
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
        case .activityCalendar:
            return Text("Activity")
        case .recurring, .recurringMonth, .recurringDay:
            return Text("Recurring")
        case let .recurringYear(date):
            return Text(verbatim: CachedFormatter.date(template: "yyyy").string(from: date))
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
        case .activityCalendar:
            ActivityCalendarDetail(month: Binding {
                activityMonth ?? (period.isCurrent ? getStartOfMonth(startDay: monthStartDaySetting()) : RecurringCalendar.monthStart(holding: min(period.start, .now)))
            } set: { activityMonth = $0 }, selected: $activityDay, firstDay: firstDay, formatter: formatter, scope: calendarScope)
        case .recurring:
            recurringContent(getStartOfMonth())
        case let .recurringMonth(date):
            recurringContent(date)
        case let .recurringDay(date):
            recurringContent(RecurringCalendar.monthStart(holding: date))
        case let .recurringYear(date):
            RecurringYearDetail(year: date, formatter: formatter) { openRecurring($0) }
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
        let converter = InsightsAccountFilter.converter()
        let categories = InsightsCategoryTotal.make(from: items, groupedIn: dataController.container.viewContext, income: income, using: converter)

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

                ConversionNote(report: items.total(using: converter).report)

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
        let totals = InsightsAccountTotal.make(from: expenses, using: converter)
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
        let converter = InsightsAccountFilter.converter()
        let accounts = InsightsAccountTotal.make(from: expenses, using: converter)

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

                ConversionNote(report: expenses.total(using: converter).report)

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

    func recurringContent(_ start: Date) -> some View {
        RecurringMonthDetail(month: Binding {
            recurringMonth ?? start
        } set: { recurringMonth = $0 }, selected: $recurringDay, firstDay: firstDay, formatter: formatter) { openRecurring($0) }
    }

    private func openRecurring(_ route: InsightsRoute) {
        recurringMonth = nil
        recurringDay = nil
        withAnimation(.easeInOut(duration: 0.2)) {
            path.append(route)
        }
    }

    init(route: InsightsRoute, period: InsightsPeriod, firstDay: Date?, formatter: InsightsFormatter, calendarScope: String = "") {
        _path = State(initialValue: [route])
        if case let .recurringDay(date) = route { _recurringDay = State(initialValue: date) }
        self.period = period
        self.firstDay = firstDay
        self.formatter = formatter
        self.calendarScope = calendarScope
    }
}

// MARK: - Activity calendar

/// The log's actual expenses and income, grouped by local day in a half-open month.
struct ActivityCalendarEntries<Entry> {
    struct Day {
        var expenses: [Entry] = []
        var income: [Entry] = []

        var isEmpty: Bool { expenses.isEmpty && income.isEmpty }
    }

    let month: Day
    private let days: [Date: Day]
    private let calendar: Calendar

    init(expenses: [Entry], income: [Entry], interval: DateInterval, calendar: Calendar, date: (Entry) -> Date) {
        self.calendar = calendar
        var grouped: [Date: Day] = [:]
        var month = Day()
        for entry in expenses where interval.start <= date(entry) && date(entry) < interval.end {
            month.expenses.append(entry)
            grouped[calendar.startOfDay(for: date(entry)), default: Day()].expenses.append(entry)
        }
        for entry in income where interval.start <= date(entry) && date(entry) < interval.end {
            month.income.append(entry)
            grouped[calendar.startOfDay(for: date(entry)), default: Day()].income.append(entry)
        }
        self.month = month
        self.days = grouped
    }

    func day(_ date: Date) -> Day {
        days[calendar.startOfDay(for: date)] ?? Day()
    }
}

/// Actual payments, not the separate recurring schedule. Reuses its month layout and the Insights fetch.
private struct ActivityCalendarDetail: View {
    @Binding var month: Date
    @Binding var selected: Date?
    let firstDay: Date?
    let formatter: InsightsFormatter
    let scope: String

    @AppStorage("incomeTracking", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var incomeTracking = true

    private typealias Entries = ActivityCalendarEntries<Transaction>

    private var current: Date { getStartOfMonth(startDay: monthStartDaySetting()) }

    var body: some View {
        let calendar = RecurringCalendar.displayCalendar
        let now = Date.now
        let end = monthPeriodStart(after: month, months: 1)
        let interval = DateInterval(start: month, end: end)
        let layout = RecurringCalendar(kind: .month, interval: interval, payments: [], monthStartDay: monthStartDaySetting(),
                                       now: now, calendar: calendar)
        let queryEnd = min(end, now)
        let expenses = insightsTransactions(.shared, from: month, to: queryEnd, income: false)
        let income = incomeTracking ? insightsTransactions(.shared, from: month, to: queryEnd, income: true) : []
        let entries = Entries(expenses: expenses, income: income, interval: interval, calendar: calendar, date: \.wrappedDate)
        let converter = InsightsAccountFilter.converter()

        VStack(spacing: 20) {
            VStack(spacing: 16) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        InsightsCardTitle(verbatim: InsightsPeriod(type: 2, start: month).title)
                        Group {
                            if scope.isEmpty {
                                Text("All Accounts")
                            } else {
                                Text(verbatim: scope)
                            }
                        }
                        .font(.app(.footnote, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                    }
                    Spacer(minLength: 0)
                    step("chevron.left", "Previous Month", by: -1, enabled: firstDay.map { $0 < month } ?? false)
                    step("chevron.right", "Next Month", by: 1, enabled: month < current)
                }

                totals(entries.month, converter: converter)
                RecurringWeekdays()
                if let section = layout.sections.first {
                    RecurringGrid(section: section) { day in
                        tile(day, entries: entries.day(day.date), converter: converter, today: calendar.startOfDay(for: now))
                    }
                }
            }
            .frame(maxWidth: 460)
            .padding(.horizontal, 20)

            let shown = selected.map { entries.day($0) } ?? entries.month
            VStack(alignment: .leading, spacing: 12) {
                if let selected {
                    HStack {
                        InsightsCardTitle(verbatim: CachedFormatter.date(template: "EEEEdMMM").string(from: selected))
                        Spacer()
                        Button {
                            self.selected = nil
                        } label: {
                            HStack(spacing: 4) {
                                Text("Month")
                                    .font(.app(.footnote, weight: .medium))
                                Image(systemName: "xmark.circle.fill")
                                    .font(.app(.body, weight: .semibold))
                            }
                            .foregroundColor(Color.SubtitleText)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Month"))
                        .accessibilityHint(Text("View Transactions"))
                    }
                    .padding(.horizontal, 20)

                    totals(shown, converter: converter)
                        .padding(.horizontal, 20)
                }

                if shown.isEmpty {
                    EmptyStateView(systemImage: "tray", title: "No transactions")
                } else {
                    VStack(spacing: 0) {
                        ForEach((shown.expenses + shown.income).sorted { $0.wrappedDate > $1.wrappedDate }, id: \.objectID) { transaction in
                            InsightsLogRow(transaction: transaction, dateFormat: selected == nil ? "dMMM" : "jm")
                        }
                    }
                    .padding(.horizontal, 10)
                }
            }
        }
    }

    private func totals(_ entries: Entries.Day, converter: CurrencyConverter) -> some View {
        let spent = entries.expenses.total(using: converter)
        let income = entries.income.total(using: converter)
        var report = spent.report
        report.merge(income.report)

        return VStack(spacing: 8) {
            HStack(spacing: 12) {
                total("Spent", amount: spent.report.marking(formatter.string(spent.value)), colour: .PrimaryText)
                if incomeTracking {
                    total("Income", amount: income.report.marking(formatter.string(income.value)), colour: .IncomeGreen)
                }
            }
            ConversionNote(report: report)
        }
    }

    private func total(_ label: LocalizedStringKey, amount: String, colour: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.app(.footnote, weight: .medium))
                .foregroundColor(Color.SubtitleText)
            Text(verbatim: amount)
                .font(.app(.title3, weight: .semibold))
                .foregroundColor(colour)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.PrimaryText.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private func tile(_ day: RecurringCalendar.Day, entries: Entries.Day, converter: CurrencyConverter, today: Date) -> some View {
        let spent = entries.expenses.total(using: converter)
        let income = entries.income.total(using: converter)
        let isSelected = selected == day.date

        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            selected = isSelected ? nil : day.date
        } label: {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.PrimaryText.opacity(isSelected ? 0.13 : 0.045))
                        .overlay {
                            VStack(spacing: 2) {
                                Text(verbatim: day.number)
                                    .font(.app(size: 12, weight: .semibold))
                                    .foregroundColor(Color.PrimaryText)
                                if !entries.expenses.isEmpty {
                                    Text(verbatim: spent.report.marking(dayAmount(-spent.value)))
                                        .foregroundColor(Color.PrimaryText)
                                }
                                if !entries.income.isEmpty {
                                    Text(verbatim: income.report.marking(dayAmount(income.value)))
                                        .foregroundColor(Color.IncomeGreen)
                                }
                            }
                            .font(.app(size: 10, weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .padding(2)
                        }
                        .overlay {
                            if isSelected || day.isToday {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.PrimaryText, lineWidth: isSelected ? 2 : 1)
                            }
                        }
                }
                .opacity(day.date > today ? 0.35 : 1)
        }
        .buttonStyle(.plain)
        .disabled(day.date > today)
        .accessibilityLabel(Text(verbatim: CachedFormatter.date(template: "EEEEdMMMy").string(from: day.date)))
        .accessibilityValue(Text("Spent") + Text(verbatim: ": \(spent.report.marking(formatter.string(spent.value)))")
            + (incomeTracking ? Text(", ") + Text("Income") + Text(verbatim: ": \(income.report.marking(formatter.string(income.value)))") : Text("")))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func dayAmount(_ amount: Double) -> String {
        if abs(amount) >= 1000 {
            return (amount > 0 ? "+" : "") + formatter.compact(amount)
        }
        let sign = amount < 0 ? "-" : (amount > 0 ? "+" : "")
        return formatter.layout.string(formatter.number(abs(amount)), sign: sign)
    }

    private func step(_ symbol: String, _ label: LocalizedStringKey, by months: Int, enabled: Bool) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            selected = nil
            month = monthPeriodStart(after: month, months: months)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(Color.PrimaryText.opacity(enabled ? 1 : 0.25))
                .frame(width: 36, height: 36)
                .background(Color.PrimaryText.opacity(0.06), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(Text(label))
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

struct DatePeriodBar: View {
    @Binding var selection: ChartTimeFrame
    @Binding var showMenu: Bool
    let options: [ChartTimeFrame]
    /// Adds All time to the menu, for where dates can be left out.
    var onAllTime: (() -> Void)?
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
            DatePeriodMenu(selection: $selection, showMenu: $showMenu, options: options, onAllTime: onAllTime)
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
    var onAllTime: (() -> Void)?
    /// Says so on the button, which then stands alone.
    var isAllTime = false

    @ViewBuilder private var button: some View {
        if isAllTime {
            Button {
                showMenu = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "calendar")
                    Text("All time")
                }
                .font(.app(.body, weight: .semibold))
                .foregroundColor(Color.PrimaryText)
                .padding(.horizontal, 16)
                .frame(height: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassBackground(in: Capsule(), tint: .glassTint)
            .accessibilityLabel("Time frame")
        } else {
            GlassIconButton(systemName: "calendar", accessibilityLabel: "Time frame") {
                showMenu = true
            }
        }
    }

    var body: some View {
        button
        .accessibilityValue(isAllTime ? Text("All time") : Text(selection.title))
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
                if let onAllTime {
                    GlassPopoverRow("All time", isSelected: isAllTime) {
                        onAllTime()
                        showMenu = false
                    }
                }
                ForEach(options, id: \.self) { frame in
                    GlassPopoverRow(frame.title, isSelected: !isAllTime && frame == selection) {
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
    var onAllTime: (() -> Void)?
    @Binding var dates: ClosedRange<Date>
    let firstLoggedDate: Date?
    var isSearching = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            DatePeriodMenu(selection: $selection, showMenu: $showMenu, options: options, onAllTime: onAllTime)
            CustomDateRangePicker(dates: $dates, firstLoggedDate: firstLoggedDate, isSearching: isSearching)
        }
    }
}
