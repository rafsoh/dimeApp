//
//  LogView.swift
//  xpenz
//
//  Created by Rafael Soh on 19/5/22.
//

import CoreData
import Foundation
import Popovers
import SwiftUI

struct LogView: View {
    // Only tells whether there are any transactions, so their values aren't loaded.
    @FetchRequest(fetchRequest: Transaction.identifiersOnlyRequest) private var transactions: FetchedResults<Transaction>
    @FetchRequest(fetchRequest: LogView.dateBoundaryRequest(ascending: true)) private var firstDatedTransaction: FetchedResults<Transaction>
    @FetchRequest(fetchRequest: LogView.dateBoundaryRequest(ascending: false)) private var lastLoggedTransaction: FetchedResults<Transaction>
    @FetchRequest(sortDescriptors: []) private var accounts: FetchedResults<Account>

    @ObservedObject var dataController = DataController.shared
    /// A receipt being read has a row of its own, even before anything's been logged.
    @ObservedObject private var receiptScanner = ReceiptScanner.shared
    @Environment(\.managedObjectContext) var moc

    @AppStorage("showCents", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var showCents: Bool = true

    var topEdge: CGFloat

    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var currency: String = Locale.current.currencyCode ?? "USD"

    @State var addTransaction = false

    // searching
    @State var searchMode = false
    @State var searchFieldVisible = false
    @State var searchQuery = ""
    @State private var searchResults: FilteredSearchView.Query?
    @FocusState private var searchFocused: Bool

    var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasSupplementalRow: Bool {
        filter != .all && filter != .recurring && filter != .upcoming && (filter != .tag || tagFilter != nil)
    }

    @AppStorage("incomeTracking", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var incomeTracking: Bool = true

    func resetIncomeFilterIfNeeded() {
        if !incomeTracking && entryKind == .income {
            entryKind = .expense
        }
    }

    @State private var dataVersion = 0

    // top bar
    @State var showMenu = false
    @AppStorage("logTimeFrame", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var logTimeFrame = 2
    let subtitleText = ["today", "this week", "this month", "this year"]

    // show filter menu
    @State var showFilter = false
    @State var filter = FilterType.all

    // filters
    @State var categoryFilter: CategorySlice?
    @State var accountFilter: AccountChoice = .main
    @State private var tagFilter: NoteTag?
    /// Every tag and its total, kept only while the tag filter or search shows them.
    @State private var tagSummaries: [NoteTags.Summary] = []
    @State private var showDateMenu = false
    @State private var dateFrame = ChartTimeFrame.day
    @State private var dateStart: Date?
    @State private var customDates: ClosedRange<Date>?
    @AppStorage("firstWeekday", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var firstWeekday = 0
    @AppStorage("firstDayOfMonth", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var firstDayOfMonth = 1

    private static func dateBoundaryRequest(ascending: Bool) -> NSFetchRequest<Transaction> {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = ascending
            ? NSPredicate(format: "%K != nil", #keyPath(Transaction.date))
            : NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg)
        request.sortDescriptors = [NSSortDescriptor(keyPath: \Transaction.date, ascending: ascending)]
        request.fetchLimit = 1
        return request
    }

    private var dateFrameSelection: Binding<ChartTimeFrame> {
        Binding {
            dateFrame
        } set: { frame in
            guard frame != dateFrame else { return }
            dateStart = nil
            dateFrame = frame
        }
    }

    private func datePeriodBounds(type: Int) -> ClosedRange<Date> {
        let now = Date.now
        let latestDate = dateFrame == .day ? now : lastLoggedTransaction.first?.date ?? now
        let latest = InsightsPeriod.start(containing: latestDate, type: type, firstDayOfMonth: firstDayOfMonth)
        guard let first = firstDatedTransaction.first?.date else { return latest...latest }
        let earliest = InsightsPeriod.start(containing: first, type: type, firstDayOfMonth: firstDayOfMonth)
        return min(earliest, latest)...latest
    }

    private func selectedDatePeriod(type: Int, in bounds: ClosedRange<Date>) -> InsightsPeriod {
        let start = dateStart ?? bounds.upperBound
        return InsightsPeriod(type: type, start: min(max(start, bounds.lowerBound), bounds.upperBound))
    }

    private var customDateSelection: Binding<ClosedRange<Date>> {
        Binding {
            InsightsPeriod.customSelection(customDates)
        } set: { customDates = $0 }
    }

    private var dateFilter: LogDateFilter? {
        guard filter == .date else { return nil }
        guard let type = dateFrame.periodType else { return .custom(customDateSelection.wrappedValue) }
        let period = selectedDatePeriod(type: type, in: datePeriodBounds(type: type))
        return dateFrame == .day ? .day(period.start) : .period(period)
    }

    @State private var entryKind: EntryKind = .expense
    @State private var adjustingAccount: AccountChoice?

    @Binding var launchSearch: Bool

    // Held in @State rather than @StateObject so pull updates only redraw the search button.
    @State private var pullToSearch = PullToSearchModel()

    var body: some View {
        if transactions.isEmpty && receiptScanner.jobs.isEmpty {
            EmptyStateView(systemImage: "tray", title: "No logs yet")
                .padding(.top, topEdge)
                .tabBarClearance()
                .background(Color.PrimaryBackground)

        } else {
            ZStack {
                ScrollView(showsIndicators: false) {
                    LogListContent(filter: filter, category: categoryFilter, account: accountFilter, tag: tagFilter, dateFilter: dateFilter, entryKind: entryKind, showCents: showCents, dataVersion: dataVersion)
                        .equatable()
                        .environment(\.showsAccountNames, !accounts.isEmpty)
                        .environment(\.filterLogToAccount, filterLog(to:))
                        .onChange(of: filter) { newValue in
                            // Coming back to the category filter starts from the first category again.
                            if newValue != .category { categoryFilter = nil }
                            refreshTags()
                        }
                        .pullToSearch(pullToSearch, onTrigger: startSearch)
                }
                .tabBarClearance()
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .opacity(searchMode ? 0 : 1)
                .allowsHitTesting(!searchMode)
                .accessibilityHidden(searchMode)

                if searchMode {
                    ScrollView(showsIndicators: false) {
                        if let searchResults {
                            // Results stay real text matches. A group whose name matches is offered above them,
                            // to filter the Log to everything in it.
                            ForEach(groupSuggestions(for: searchResults.text), id: \.objectID) { group in
                                GroupSearchSuggestion(group: group) { filterLog(to: group) }
                                    .padding(.horizontal, 20)
                                    .padding(.bottom, 8)
                            }
                            let tags = tagSuggestions(for: searchResults.text)
                            ForEach(tags) { summary in
                                TagSearchSuggestion(summary: summary, currency: currency, showCents: showCents) { filterLog(to: summary.tag) }
                                    .padding(.horizontal, 20)
                                    .padding(.bottom, 8)
                            }
                            // A # on its own lists the tags. Every tagged log under them would only be in the way.
                            if tags.isEmpty || searchResults.text.count > 1 {
                                FilteredSearchView(query: searchResults)
                                    .environment(\.showsAccountNames, !accounts.isEmpty)
                                    .padding(.horizontal, 20)
                            }
                        } else {
                            EmptyStateView(systemImage: "magnifyingglass", title: "Search by note, category, amount or date")
                                .fillsScrollViewport()
                        }
                    }
                    .scrollDismissesKeyboardInteractively()
                    .tabBarClearance()
                    .transition(.opacity)
                    .task(id: trimmedQuery) {
                        guard !trimmedQuery.isEmpty else {
                            searchResults = nil
                            return
                        }
                        try? await Task.sleep(nanoseconds: 150_000_000)
                        guard !Task.isCancelled else { return }
                        searchResults = FilteredSearchView.Query(trimmedQuery)
                    }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: searchMode)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .floatingAboveTabBar {
                ZStack {
                    if hasSupplementalRow {
                        supplementalFilterRow
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 16)
                .opacity(searchMode ? 0 : 1)
                .allowsHitTesting(!searchMode)
                .accessibilityHidden(searchMode)
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: hasSupplementalRow)
            }
            .tabHeader {
                headerRow
                    .padding(.horizontal, 25)
                    .frame(height: 44, alignment: .top)
                    .padding(.top, topEdge + 20)
                .padding(.bottom, 12)
            }
            .background(Color.PrimaryBackground)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                dataController.applicationWillEnterForeground()
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSManagedObjectContextObjectsDidChange, object: moc)) { _ in
                dataVersion &+= 1
                refreshTags()
            }
            .onChange(of: launchSearch) { requested in
                if requested {
                    openRequestedSearch()
                }
            }
            .onAppear {
                if launchSearch {
                    openRequestedSearch()
                }
                dataController.updateRecurringTransactionsIfReady()
                resetIncomeFilterIfNeeded()

                #if DEBUG
                // `-logAccount <name>` opens the log filtered to that account, for screenshots.
                let arguments = ProcessInfo.processInfo.arguments
                if let index = arguments.firstIndex(of: "-logAccount"), index + 1 < arguments.count,
                   let account = accounts.first(where: { $0.wrappedName == arguments[index + 1] }) {
                    accountFilter = .account(account)
                    filter = .account
                }
                // `-logTag <name>` opens the log filtered to that tag, and `-logSearch <text>` searches it.
                if let index = arguments.firstIndex(of: "-logTag"), index + 1 < arguments.count {
                    filterLog(to: NoteTag(arguments[index + 1]))
                }
                if let index = arguments.firstIndex(of: "-logSearch"), index + 1 < arguments.count {
                    startSearch()
                    searchQuery = arguments[index + 1]
                }
                // `-adjustBalance main|<name>` opens the balance adjustment sheet for Main or that account, for screenshots.
                if let index = arguments.firstIndex(of: "-adjustBalance"), index + 1 < arguments.count {
                    let name = arguments[index + 1]
                    let choice = name == "main" ? AccountChoice.main : accounts.first(where: { $0.wrappedName == name }).map(AccountChoice.account)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        adjustingAccount = choice
                    }
                }
                // `-logDateFrame <frame>` opens the log filtered to the latest day, week, month or year.
                if let index = arguments.firstIndex(of: "-logDateFrame"), index + 1 < arguments.count,
                   let frame = ChartTimeFrame(rawValue: arguments[index + 1]), ChartTimeFrame.logOptions.contains(frame) {
                    dateFrame = frame
                    filter = .date
                }
                #endif
            }
            .onChange(of: incomeTracking) { _ in
                resetIncomeFilterIfNeeded()
            }
            .diagnosedSheet("logAdjustBalance", item: $adjustingAccount) { account in
                BalanceAdjustmentView(account: account)
            }
        }
    }

    /// Groups whose names contain the search, that can be seen.
    private func groupSuggestions(for query: String) -> [CategoryGroup] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let request = NSFetchRequest<CategoryGroup>(entityName: "CategoryGroup")
        request.predicate = NSPredicate(format: "name CONTAINS[cd] %@", query)
        guard let groups = try? moc.fetch(request), !groups.isEmpty else { return [] }
        return [false, true].flatMap { income -> [CategoryGroup] in
            guard groups.contains(where: { $0.income == income }) else { return [] }
            let resolved = CategoryGroups.resolve(in: moc, income: income)
            return resolved.groups.filter { groups.contains($0) && resolved.isVisible($0) }
        }
    }

    func filterLog(to group: CategoryGroup) {
        let members = group.members(in: moc)
        endSearch()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            categoryFilter = .group(group, members: members)
            filter = .category
        }
    }

    func filterLog(to tag: NoteTag) {
        if searchMode { endSearch() }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            tagFilter = tag
            filter = .tag
        }
    }

    /// Tags starting with the search, with or without its #.
    private func tagSuggestions(for query: String) -> [NoteTags.Summary] {
        let isTag = NoteTags.startsTag(query)
        let key = NoteTag(isTag ? String(query.dropFirst()) : query).key
        guard isTag || !key.isEmpty else { return [] }
        return tagSummaries.filter { $0.tag.key.hasPrefix(key) }
    }

    /// Reads the tags again while they're showing, and moves the filter on if its tag is gone.
    private func refreshTags() {
        guard filter == .tag || searchMode else {
            tagFilter = nil
            tagSummaries = []
            return
        }
        tagSummaries = NoteTags.summaries(in: moc, converter: CurrencyConverter(mainCurrency: currency, rates: ExchangeRateStore.shared))
        guard filter == .tag else { return }
        // Spelled as it was last logged, not as it was picked.
        tagFilter = (tagSummaries.first { $0.tag == tagFilter } ?? tagSummaries.first)?.tag
    }

    /// Shows only `account`'s logs, as picking it in the account filter does.
    func filterLog(to account: AccountChoice) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            accountFilter = account
            filter = .account
        }
    }

    private func openRequestedSearch() {
        launchSearch = false
        startSearch()
    }

    var headerRow: some View {
        HStack(spacing: 10) {
            searchCapsule

            if !searchMode {
                Spacer(minLength: 0)

                Group {
                    switch filter {
                    case .all:
                        EmptyView()
                    case .category:
                        filterTagView(text: "filter-tag-category")
                    case .account:
                        filterTagView(text: "filter-tag-account")
                    case .tag:
                        filterTagView(text: "filter-tag-tag")
                    case .date:
                        filterTagView(text: "by date")
                    case .recurring:
                        filterTagView(text: "filter-tag-recurring")
                    case .type:
                        filterTagView(text: "filter-tag-type")
                    case .upcoming:
                        filterTagView(text: "filter-tag-upcoming")
                    }
                }
                .transition(.opacity)

                Spacer(minLength: 0)
            }

            GlassIconButton(
                systemName: searchMode ? "xmark" : "line.3.horizontal.decrease",
                accessibilityLabel: searchMode ? "Close search" : "Filter",
                tint: filterButtonActive ? Color.PrimaryText.opacity(0.25) : .glassTint,
                fallback: filterButtonActive ? Color.PrimaryText.opacity(0.2) : .SecondaryBackground
            ) {
                if searchMode {
                    endSearch()
                } else {
                    showFilter = true
                }
            }
            .popover(present: $showFilter, attributes: {
                $0.position = .absolute(
                    originAnchor: .bottomRight,
                    popoverAnchor: .topRight
                )
                $0.rubberBandingMode = .none
                $0.sourceFrameInset = UIEdgeInsets(top: 0, left: 0, bottom: -10, right: 0)
                $0.presentation.animation = .easeInOut(duration: 0.2)
                $0.dismissal.animation = .easeInOut(duration: 0.3)
                $0.dismissesOnTapOutside($showFilter)
            }) {
                FilterPickerView(filterType: $filter, showMenu: $showFilter)
            }
        }
        .frame(height: 44)
        .padding(.horizontal, 5)
    }

    var searchCapsule: some View {
        HStack(spacing: 0) {
            // The icon is the button itself. A clear button laid over the glass capsule went unanswered for
            // at least one person on iOS 26.3, leaving pull-down as the only way into search.
            Button(action: startSearch) {
                Image(systemName: "magnifyingglass")
                    .font(.app(.body, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search")
            .accessibilityHidden(searchMode)

            ZStack(alignment: .leading) {
                if searchQuery.isEmpty {
                    Text("Search")
                        .font(.app(.body))
                        .foregroundColor(Color.SubtitleText)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }

                TextField("", text: $searchQuery)
                    .font(.app(.body))
                    .foregroundColor(Color.PrimaryText)
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .disableAutocorrection(true)
                    .accessibilityLabel("Search")
            }
            .disabled(!searchMode)
            .allowsHitTesting(searchMode)
            .opacity(searchFieldVisible ? 1 : 0)

            if searchMode && !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.app(.body))
                        .foregroundColor(Color.SubtitleText)
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .transition(.opacity)
            }
        }
        .padding(.trailing, searchMode && searchQuery.isEmpty ? 16 : 0)
        .frame(minWidth: 44, maxWidth: searchMode ? .infinity : 44, alignment: .leading)
        .clipShape(Capsule())
        .glassCapsule(interactive: false)
        .pullToSearchScale(pullToSearch)
    }

    var filterButtonActive: Bool {
        !searchMode && filter != .all
    }

    @ViewBuilder
    var supplementalFilterRow: some View {
        switch filter {
        case .category:
            CategoryStepperView(categoryFilter: $categoryFilter)
        case .account:
            HStack(spacing: 8) {
                AccountFilterView(account: $accountFilter)

                if accountFilter.adjustsBalance {
                    GlassIconButton(systemName: BalanceAdjustmentView.symbol, accessibilityLabel: "Adjust Balance") {
                        adjustingAccount = accountFilter
                    }
                }
            }
        case .tag:
            TagFilterBar(selection: $tagFilter, summaries: tagSummaries, currency: currency, showCents: showCents)
        case .date:
            Group {
                if let type = dateFrame.periodType {
                    let bounds = datePeriodBounds(type: type)
                    DatePeriodBar(
                        selection: dateFrameSelection,
                        showMenu: $showDateMenu,
                        options: ChartTimeFrame.logOptions,
                        period: selectedDatePeriod(type: type, in: bounds),
                        earliestStart: bounds.lowerBound,
                        latestStart: bounds.upperBound,
                        onSelectStart: { dateStart = $0 }
                    )
                } else {
                    CustomDatePeriodBar(
                        selection: dateFrameSelection,
                        showMenu: $showDateMenu,
                        options: ChartTimeFrame.logOptions,
                        dates: customDateSelection,
                        firstLoggedDate: firstDatedTransaction.first?.date,
                        isSearching: searchMode
                    )
                }
            }
            .onChange(of: firstWeekday) { _ in dateStart = nil }
            .onChange(of: firstDayOfMonth) { _ in dateStart = nil }
            .onDisappear {
                showDateMenu = false
                dateStart = nil
            }
        case .type:
            LogEntryKindPicker(selection: $entryKind, showsIncome: incomeTracking)
        case .all, .recurring, .upcoming:
            EmptyView()
        }
    }

    func startSearch() {
        guard !searchMode else {
            searchFocused = true
            return
        }

        showFilter = false

        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            searchMode = true
        }
        refreshTags()
        withAnimation(.easeOut(duration: 0.2).delay(0.12)) {
            searchFieldVisible = true
        }

        // Bringing up the keyboard blocks the main thread (about 300ms on the first
        // launch), so wait for the expansion to settle rather than freeze it midway.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            focusSearchField(until: Date().addingTimeInterval(1.5))
        }
    }

    /// Gives the search field the keyboard once the log has stopped moving, trying again until `deadline` if it
    /// doesn't take. After a pull the log is still bouncing back to its top when search opens, and on a phone a
    /// focus asked for then could be dropped, leaving the field open without the keyboard.
    private func focusSearchField(until deadline: Date) {
        guard searchMode else { return }

        if pullToSearch.isScrolling, Date() < deadline {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                focusSearchField(until: deadline)
            }
            return
        }

        // Focus that still reads true from before, with no keyboard, would make setting it again do nothing.
        searchFocused = false
        DispatchQueue.main.async {
            guard searchMode else { return }
            searchFocused = true

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                guard searchMode, !searchFocused, Date() < deadline else { return }
                focusSearchField(until: deadline)
            }
        }
    }

    func endSearch() {
        searchFocused = false

        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            searchMode = false
            searchQuery = ""
            searchResults = nil
        }
        withAnimation(.easeOut(duration: 0.2)) {
            searchFieldVisible = false
        }
    }

    func filterTagView(text: LocalizedStringKey) -> some View {
        GlassCapsuleTag(text, trailingAccessibilityLabel: "remove filter") {
            withAnimation(.easeIn(duration: 0.15)) {
                filter = .all
            }
        }
    }
}

struct NumberView: AnimatableModifier {
    var number: Double
    var dynamicTypeSize: DynamicTypeSize
    let netTotal: Bool
    let positive: Bool
    let hasCents: Bool
    /// Off for a balance, which shows a minus sign when it's negative but no plus sign.
    var showsPlusSign = true

    @AppStorage("showCents", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var showCents: Bool = true

    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var currency: String = Locale.current.currencyCode ?? "USD"
    var layout: CurrencyLayout {
        CurrencyLayout.of(currency)
    }

    var sign: String {
        guard netTotal else { return "" }
        return positive ? (showsPlusSign ? "+" : "") : "-"
    }

    var fontSize: CGFloat {
        switch dynamicTypeSize {
        case .xSmall:
            return 60
        case .small:
            return 61
        case .medium:
            return 62
        case .large:
            return 65
        case .xLarge:
            return 72
        case .xxLarge:
            return 75
        case .xxxLarge:
            return 80
        default:
            return 65
        }
    }
    var animatableData: Double {
        get { number }
        set { number = newValue }
    }

    func body(content _: Content) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 2) {
            Group {
                Text(verbatim: sign + layout.prefix)
                    .foregroundColor(Color.SubtitleText) +

                Text("\(number, specifier: showCents && hasCents ? "%.2f" : "%.0f")")
                    .foregroundColor(Color.PrimaryText) +

                Text(verbatim: layout.suffix)
                    .foregroundColor(Color.SubtitleText)
            }
            .font(.app(size: fontSize, weight: .regular))
        }
        .minimumScaleFactor(0.5)
        .lineLimit(1)

    }
}

/// The log's insights and transactions. Equatable so search and header state changes
/// in `LogView` don't rebuild the list: `TransactionsList` holds a fetch request that
/// SwiftUI never sees as unchanged, so recreating it redraws every visible row.
struct LogListContent: View, Equatable {
    let filter: FilterType
    let category: CategorySlice?
    let account: AccountChoice
    let tag: NoteTag?
    let dateFilter: LogDateFilter?
    let entryKind: EntryKind
    let showCents: Bool
    /// Insights and upcoming rows fetch in their bodies, so bump this on every store
    /// change to rebuild them.
    let dataVersion: Int

    var body: some View {
        VStack {
            if filter == .all {
                LogInsightsView(showCents: showCents, dataVersion: dataVersion)
            }

            TransactionsList(filter: filter, category: category, account: account, tag: tag, dateFilter: dateFilter, entryKind: entryKind)
                .zIndex(0)
                .padding(.horizontal, 20)

            if filter == .all {
                FirstLogTipCard()
                    .padding(.horizontal, .settingsPageInset)
                    .padding(.top, 12)
            }
        }
    }
}

struct LogInsightsView: View {
    @ObservedObject var dataController = DataController.shared
    @Environment(\.dynamicTypeSize) var dynamicTypeSize

    let showCents: Bool
    /// Bumped by the log on every change to the view context.
    var dataVersion = 0

    @State var showMenu1 = false
    /// Worked out off the main thread whenever `summaryKey` changes, and only then.
    @State private var summary = LogInsightsSummary()
    @State private var loadedKey: SummaryKey?
    /// For what the key doesn't cover: new exchange rates, a new day.
    @State private var refreshCount = 0
    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var currency: String = Locale.current.currencyCode ?? "USD"
    @AppStorage("firstWeekday", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var firstWeekday: Int = 0
    @AppStorage("firstDayOfMonth", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var firstDayOfMonth: Int = 1
    let subtitleText = ["today", "this week", "this month", "this year", "all time"]

    @AppStorage("logInsightsTimeFrame", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var timeframe = 2
    @AppStorage("logInsightsType", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var insightsType = 1
    @AppStorage("incomeTracking", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var incomeTracking: Bool = true

    var displayType: Int {
        if showsBalances {
            return Self.balancesType
        }
        return incomeTracking ? insightsType : 3
    }

    @AppStorage("logViewLineGraph", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var lineGraph: Bool = false

    // Balances mode
    @FetchRequest(sortDescriptors: [SortDescriptor(\.order), SortDescriptor(\.dateCreated)]) private var accounts: FetchedResults<Account>
    @AppStorage(MainAccount.nameKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var mainAccountName = ""
    @AppStorage(MainAccount.symbolKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var mainAccountSymbol = ""
    @State private var balances = AccountBalancesSummary()
    /// `insightsType` for Balances mode, after Net Total (1), Total Income (2) and Total Spent (3).
    static let balancesType = 4

    var showsBalances: Bool {
        insightsType == Self.balancesType
    }

    var accountChoices: [AccountChoice] {
        [.main] + accounts.map(AccountChoice.account)
    }

    /// Cards for each account show only when there's more than Main.
    var showsAccountCards: Bool {
        showsBalances && !accounts.isEmpty
    }

    var shownBalance: MoneyTotal {
        balances.total
    }

    /// Under the net worth once there's a goal or a debt: what's in Main and the everyday accounts. Money put into
    /// a goal or paid towards a debt comes out of this, while the net worth, which counts them too, stays the same.
    var showsCashBalance: Bool {
        showsBalances && balances.hasGoalsOrDebts
    }

    var cashBalance: some View {
        let cash = balances.cash.value
        let isNegative = cash <= -0.005
        let amount = (isNegative ? "-" : "") + MoneyFormatter.string(abs(cash), currencyCode: dataController.currencyConverter.mainCurrency, showCents: showCents)

        return HStack(spacing: 5) {
            Text("Cash balance")
                .foregroundColor(Color.SubtitleText)

            Text(amount)
                .foregroundColor(isNegative ? Color.AlertRed : Color.PrimaryText)
        }
        .font(.app(.subheadline, weight: .medium))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }

    var netTotal: (value: Double, positive: Bool) {
        let total = summary.net.value
        return (abs(total), total >= 0)
    }

    struct SummaryKey: Equatable {
        let balances: Bool
        let timeframe: Int
        let lineGraph: Int?
        let dataVersion: Int
        let refreshCount: Int
        let currency: String
        let firstWeekday: Int
        let firstDayOfMonth: Int
    }

    var summaryKey: SummaryKey {
        SummaryKey(balances: showsBalances, timeframe: timeframe, lineGraph: lineGraph && !showsBalances ? displayType : nil, dataVersion: dataVersion, refreshCount: refreshCount, currency: currency, firstWeekday: firstWeekday, firstDayOfMonth: firstDayOfMonth)
    }

    var range: Int {
        var calendar = Calendar(identifier: .gregorian)

        calendar.firstWeekday = UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.integer(forKey: "firstWeekday") ?? 0
        calendar.minimumDaysInFirstWeek = 4

        if timeframe == 3 {
            // The user's month, as the total is, which may start on another day than the 1st.
            let thisMonth = getStartOfMonth(startDay: monthStartDaySetting())
            let numberOfDays = calendar.dateComponents([.day], from: thisMonth, to: Date.now)

            return (numberOfDays.day ?? 0) + 1
        } else if timeframe == 4 {
            // The user's months so far this year, as the Insights year chart counts them.
            let starts = yearMonthBarStarts(year: Date.now)

            return (yearMonthBarIndex(of: Date.now, in: starts) ?? 11) + 1
        } else {
            let dateComponents = calendar.dateComponents([.weekOfYear, .yearForWeekOfYear], from: Date.now)
            let thisWeek = calendar.date(from: dateComponents) ?? Date.now
            let numberOfDays = calendar.dateComponents([.day], from: thisWeek, to: Date.now)

            return (numberOfDays.day ?? 0) + 1
        }
    }

    var totalSpent: Double {
        summary.spent.value
    }

    var totalIncome: Double {
        summary.income.value
    }

    var lineGraphData: [LineGraphDataPoint] {
        summary.lineGraph
    }

    var lineGraphGreen: Bool {
        if displayType == 1 {
            return (lineGraphData.first?.amount ?? 0.0) < (lineGraphData.last?.amount ?? 0.0)
        } else if displayType == 2 {
            return true
        } else {
            return false
        }
    }

    var amount: Double {
        if showsBalances {
            return abs(shownBalance.value)
        } else if displayType == 1 {
            return netTotal.value
        } else if displayType == 2 {
            return totalIncome
        } else {
            return totalSpent
        }
    }

    var displayedReport: ConversionReport {
        if showsBalances {
            return shownBalance.report
        } else if displayType == 1 {
            return summary.net.report
        } else if displayType == 2 {
            return summary.income.report
        } else {
            return summary.spent.report
        }
    }

    var headingText: String {
        if displayType == 1 {
            return "Net total"
        } else if displayType == 2 {
            return "Earned"
        } else {
            return "Spent"
        }
    }

    var body: some View {
        VStack(spacing: -3) {
            VStack(spacing: 4) {
                if showsBalances {
                    Text("Net worth")
                        .font(.app(.title3, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .lineLimit(1)
                        .frame(minHeight: 36)
                } else {
                    HStack(spacing: 8) {
                        Text(LocalizedStringKey(headingText))
                            .font(.app(.title3, weight: .medium))
                            .foregroundColor(Color.SubtitleText)
                            .lineLimit(1)

                        GlassCapsuleButton(LocalizedStringKey(subtitleText[timeframe - 1]), trailingSystemImage: "chevron.up.chevron.down", font: .app(.title3, weight: .medium)) {
                            showMenu1 = true
                        }
                        .popover(present: $showMenu1, attributes: {
                            $0.position = .absolute(
                                originAnchor: .bottom,
                                popoverAnchor: .top
                            )
                            $0.rubberBandingMode = .none
                            $0.sourceFrameInset = UIEdgeInsets(top: 0, left: 0, bottom: -10, right: 0)
                            $0.presentation.animation = .easeInOut(duration: 0.2)
                            $0.dismissal.animation = .easeInOut(duration: 0.3)
                            $0.dismissesOnTapOutside($showMenu1)
                        }) {
                            TimePickerView(showMenu: $showMenu1, timeframe: $timeframe)
                        }
                    }
                }

                EmptyView()
                    .modifier(NumberView(number: amount, dynamicTypeSize: _dynamicTypeSize.wrappedValue, netTotal: displayType == 1 || showsBalances, positive: showsBalances ? shownBalance.value > -0.005 : netTotal.positive, hasCents: Int((abs(amount) * 100).rounded()) % 100 != 0, showsPlusSign: !showsBalances))
                    // Hidden rather than showing zero until the first totals arrive, and until a new mode's do.
                    .opacity(loadedKey?.balances == showsBalances ? 1 : 0)

                if showsCashBalance {
                    cashBalance
                        .opacity(loadedKey?.balances == true ? 1 : 0)
                }

                ConversionNote(report: displayedReport)
            }
            .padding(7)
            .contentShape(Rectangle())
            .contextMenu {
                // Every option, with a checkmark on the one showing.
                menuOption("Total Spent", systemImage: "minus", type: 3)

                if incomeTracking {
                    menuOption("Total Income", systemImage: "plus", type: 2)
                    menuOption("Net Total", systemImage: "alternatingcurrent", type: 1)
                }

                Divider()

                menuOption("Balances", systemImage: "rectangle.stack", type: Self.balancesType)
            }

            if showsAccountCards {
                AccountBalanceCards(choices: accountChoices, balances: balances, currencyCode: dataController.currencyConverter.mainCurrency, showCents: showCents)
                    .opacity(loadedKey?.balances == true ? 1 : 0)
                    .padding(.top, 14)
                    // Edge to edge, so the cards scroll from under the screen's edges.
                    .padding(.horizontal, -20)
            }

            if totalSpent != 0 && totalIncome != 0 && displayType == 1 {
                HStack {
//                    if showCents {
//                        Text("+\(totalIncome, specifier: "%.2f")")
//                            .font(.app(size: 18, weight: .medium))
//                            .foregroundColor(Color.IncomeGreen)
//                            .lineLimit(1)
//                    } else {
//                        Text("+\(Int(floor(totalIncome)))")
//                            .font(.app(size: 18, weight: .medium))
//                            .foregroundColor(Color.IncomeGreen)
//                            .lineLimit(1)
//                    }

                    Text("+\(formatNumber(showCents: showCents, number: totalIncome))")
                        .font(.app(.title2, weight: .medium))
                        .minimumScaleFactor(0.5)
//                        .font(.app(size: 18, weight: .medium))
                        .foregroundColor(Color.IncomeGreen)
                        .lineLimit(1)

                    DottedLine()
                        .stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
                        .frame(width: 1.7, height: 15)
                        .foregroundColor(Color.Outline)

                    Text("-\(formatNumber(showCents: showCents, number: totalSpent))")
                        .font(.app(.title2, weight: .medium))
                        .minimumScaleFactor(0.5)
//                        .font(.app(size: 18, weight: .medium))
                        .foregroundColor(Color.AlertRed)
                        .lineLimit(1)

//                    if showCents {
//                        Text("-\(totalSpent, specifier: "%.2f")")
//                            .font(.app(size: 18, weight: .medium))
//                            .foregroundColor(Color.AlertRed)
//                            .lineLimit(1)
//                    } else {
//                        Text("-\(Int(floor(totalSpent)))")
//                            .font(.app(size: 18, weight: .medium))
//                            .foregroundColor(Color.AlertRed)
//                            .lineLimit(1)
//                    }
                }
                .padding(.bottom, 13)
            }

            if lineGraph && !showsBalances {
                LineGraph(data: lineGraphData, green: lineGraphGreen, type: timeframe, range: range)
                    .frame(height: 25)
                    .padding(.horizontal, 60)
                    .padding(.top, 16)
            }
        }
        .padding([.bottom, .horizontal], 20)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(height: widgetHeight)
        .task(id: summaryKey) {
            await loadSummary()
        }
        // New exchange rates, among others.
        .onReceive(dataController.objectWillChange) { _ in
            refreshCount &+= 1
        }
        // "Today" and "this week" move on at midnight.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            refreshCount &+= 1
        }
    }

    private func loadSummary() async {
        let key = summaryKey

        // A CloudKit import changes the view context many times a second. Waiting a moment lets a burst of
        // changes cancel this load and be counted once. The first load, and a time frame or graph someone
        // just picked, don't wait.
        if let loadedKey, loadedKey.balances == key.balances, loadedKey.timeframe == key.timeframe, loadedKey.lineGraph == key.lineGraph {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }

        guard !Task.isCancelled else { return }

        if key.balances {
            let loaded = await dataController.loadAccountBalancesSummary(type: key.timeframe)

            guard !Task.isCancelled else { return }

            balances = loaded
        } else {
            let loaded = await dataController.loadLogInsightsSummary(type: key.timeframe, lineGraph: key.lineGraph)

            guard !Task.isCancelled else { return }

            summary = loaded
        }

        loadedKey = key
    }

    var widgetHeight: CGFloat {
        if showsBalances {
            return (showsAccountCards ? 290 : 225) + (showsCashBalance ? 22 : 0)
        }
        return lineGraph ? 295 : 225
    }

    /// A widget menu option, checked when it's the one showing.
    @ViewBuilder
    func menuOption(_ title: LocalizedStringKey, systemImage: String, type: Int) -> some View {
        Button {
            insightsType = type
        } label: {
            if displayType == type {
                Label(title, systemImage: "checkmark")
            } else {
                Label(title, systemImage: systemImage)
            }
        }
    }

    /// In the person's own number format: Spain writes 767,31, where "%.2f" always wrote 767.31 (support, Dec 3).
    func formatNumber(showCents: Bool, number: Double) -> String {
        if showCents {
            return number.formatted(.number.precision(.fractionLength(2)))
        } else {
            return floor(number).formatted(.number.precision(.fractionLength(0)))
        }
    }
}

/// The log header's account cards in Balances mode, one for each account, showing its balance.
/// The cards sit centred when they all fit, and
/// scroll when they don't.
private struct AccountBalanceCards: View {
    let choices: [AccountChoice]
    let balances: AccountBalancesSummary
    let currencyCode: String
    let showCents: Bool

    /// Keep card dimensions independent of the account icon and the fitted amount text.
    @ScaledMetric(relativeTo: .subheadline) private var cardWidth: CGFloat = 132
    @ScaledMetric(relativeTo: .title3) private var cardContentHeight: CGFloat = 44
    private let spacing: CGFloat = 8
    private let margin: CGFloat = 16

    @Environment(\.filterLogToAccount) private var filterLogToAccount
    @State private var adjusting: AccountChoice?
    @State private var editing: AccountEditorSheet.Target?

    var body: some View {
        Group {
            if #available(iOS 16.0, *) {
                // The first that fits: all the cards side by side, centred, or else a row to scroll.
                ViewThatFits(in: .horizontal) {
                    cards
                        .padding(.horizontal, margin)

                    scrollingCards
                }
            } else {
                scrollingCards
            }
        }
        .diagnosedSheet("balanceCardAdjust", item: $adjusting) { choice in
            BalanceAdjustmentView(account: choice)
        }
        .diagnosedSheet("balanceCardEditAccount", item: $editing) { target in
            AccountEditorSheet(target: target)
                .environmentObject(DataController.shared)
        }
    }

    private var cards: some View {
        HStack(spacing: spacing) {
            ForEach(choices) { choice in
                cardMenu(for: choice)
            }
        }
    }

    /// Tapping a card offers to adjust its balance first, then to show only its logs or edit it. Goals and debts
    /// keep their own starting amounts and editor, so theirs only filters.
    private func cardMenu(for choice: AccountChoice) -> some View {
        Menu {
            if choice.adjustsBalance {
                Button {
                    adjusting = choice
                } label: {
                    Label("Adjust Balance", systemImage: BalanceAdjustmentView.symbol)
                }
            }

            if let filterLogToAccount {
                Button {
                    filterLogToAccount(choice)
                } label: {
                    Label("Filter Log", systemImage: AccountSymbol.outline)
                }
            }

            if choice.adjustsBalance {
                Button {
                    editing = .edit(choice)
                } label: {
                    Label("Edit Account", systemImage: "pencil")
                }
            }
        } label: {
            card(for: choice)
        }
        .tint(Color.PrimaryText)
    }

    private var scrollingCards: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                cards
                    .padding(.horizontal, margin)
            }
            #if DEBUG
            .onAppear {
                // `-demoBalances` leaves the row scrolled part way, for screenshots.
                if ProcessInfo.processInfo.arguments.contains("-demoBalances"), choices.count > 4 {
                    DispatchQueue.main.async {
                        proxy.scrollTo(choices[4].id, anchor: .center)
                    }
                }
            }
            #endif
        }
    }

    private func card(for choice: AccountChoice) -> some View {
        let balance = balances.balance(of: choice).value
        let isNegative = balance <= -0.005
        // In the account's own currency; the net worth above is in the main currency.
        let accountCurrency = balances.currencies.foreignCurrency(of: choice.key) ?? currencyCode
        let amount = (isNegative ? "-" : "") + MoneyFormatter.string(abs(balance), currencyCode: accountCurrency, showCents: showCents)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                AccountIconView(symbol: choice.symbol)
                    .font(.app(.caption, weight: .semibold))

                Text(choice.name)
                    .font(.app(.footnote, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundColor(Color.SubtitleText)

            Text(amount)
                .font(.app(.title3, weight: .semibold))
                .foregroundColor(isNegative ? Color.AlertRed : Color.PrimaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(height: cardContentHeight)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: cardWidth, alignment: .leading)
        .background(shape.fill(Color.SecondaryBackground))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(choice.name), \(amount)"))
    }
}

struct FilteredSearchView: View {
    struct Query {
        let text: String
        let predicate: NSPredicate

        init(_ text: String) {
            self.text = text
            self.predicate = FilteredSearchView.predicate(for: text)
        }
    }

    @FetchRequest<Transaction> private var transactions: FetchedResults<Transaction>

    var searchQuery: String

    var body: some View {
        if transactions.isEmpty {
            EmptyStateView(systemImage: "magnifyingglass", title: "No results for “\(searchQuery)”")
                .fillsScrollViewport()
        } else {
            ListView(transactions: _transactions)
        }
    }

    init(query: Query) {
        _transactions = FetchRequest<Transaction>(sortDescriptors: [
            SortDescriptor(\.day, order: .reverse),
            SortDescriptor(\.date, order: .reverse)
        ], predicate: query.predicate)

        self.searchQuery = query.text
    }

    /// A date narrows the list. Words beside it have to match too, and the
    /// original wording still matches a note or category on its own.
    private static func predicate(for query: String) -> NSPredicate {
        let text = textPredicate(query)
        let parsed = TransactionSearchQuery.parse(query)
        guard let range = parsed.range else { return text }

        let dated = NSPredicate(
            format: "%K >= %@ AND %K < %@",
            #keyPath(Transaction.date), range.start as CVarArg,
            #keyPath(Transaction.date), range.end as CVarArg
        )
        if parsed.remainder.isEmpty {
            return NSCompoundPredicate(orPredicateWithSubpredicates: [dated, text])
        }
        let narrowed = NSCompoundPredicate(andPredicateWithSubpredicates: [dated, textPredicate(parsed.remainder)])
        return NSCompoundPredicate(orPredicateWithSubpredicates: [narrowed, text])
    }

    private static func textPredicate(_ query: String) -> NSPredicate {
        let begins = NSPredicate(format: "%K BEGINSWITH[cd] %@", #keyPath(Transaction.note), query)
        let contains = NSPredicate(format: "%K CONTAINS[cd] %@", #keyPath(Transaction.note), query)
        let category = NSPredicate(format: "%K CONTAINS[cd] %@", #keyPath(Transaction.category.name), query)
        let account = NSPredicate(format: "%K CONTAINS[cd] %@", "account.name", query)
        var parts = [begins, contains, category, account]
        // Main has no account object, so its name matches transactions without one.
        if MainAccount.name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
            parts.append(NSPredicate(format: "%K == nil", #keyPath(Transaction.account)))
        }
        // Balance adjustments are titled "Balance adjustment", which isn't stored.
        if String(localized: "Balance adjustment").range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
            parts.append(BalanceAdjustmentPredicate.only)
        }
        if let amount = TransactionAmountSearch.value(in: query) {
            // Stored amounts are binary doubles, so match to the cent rather than exactly.
            parts.append(NSPredicate(format: "amount >= %@ AND amount < %@", NSNumber(value: amount - 0.005), NSNumber(value: amount + 0.005)))
        }
        if query.count == 3, query.allSatisfy(\.isLetter) {
            parts.append(NSPredicate(format: "%K ==[c] %@", #keyPath(Transaction.currencyCode), query))
        }
        return NSCompoundPredicate(orPredicateWithSubpredicates: parts)
    }
}

struct TimePickerView: View {
    let timeframes = ["today", "this week", "this month", "this year", "all time"]

    @Binding var showMenu: Bool
    @Binding var timeframe: Int
    @State var holdingTimeframe = 0

    var body: some View {
        GlassPopoverMenu {
            ForEach(timeframes.indices, id: \.self) { index in
                GlassPopoverRow(LocalizedStringKey(timeframes[index]), isSelected: holdingTimeframe == index + 1) {
                    if holdingTimeframe == index + 1 {
                        showMenu = false
                    } else {
                        withAnimation(.easeIn(duration: 0.15)) {
                            holdingTimeframe = index + 1
                        }

                        timeframe = index + 1

                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            showMenu = false
                        }
                    }
                }
            }
        }
        .onAppear {
            holdingTimeframe = timeframe
        }
    }
}

struct FilterPickerView: View {
    @Binding var filterType: FilterType
    @Binding var showMenu: Bool

    var body: some View {
        GlassPopoverMenu {
            ForEach(FilterType.allCases, id: \.self) { filter in
                GlassPopoverRow(LocalizedStringKey(filter.rawValue), systemImage: FilterType.imageDictionary[filter], isSelected: filterType == filter) {
                    if filterType == filter {
                        showMenu = false
                    } else {
                        withAnimation(.easeIn(duration: 0.15)) {
                            filterType = filter
                        }

                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            showMenu = false
                        }
                    }
                }
            }
        }
    }
}

private struct LogEntryKindPicker: View {
    @Binding var selection: EntryKind
    let showsIncome: Bool

    @Environment(\.floatingBarWidth) private var floatingBarWidth
    @State private var segmentedWidth: CGFloat?

    private var options: [(value: EntryKind, title: LocalizedStringKey)] {
        showsIncome
            ? [(.expense, "Expense"), (.income, "filter-picker-income"), (.transfer, "Transfer")]
            : [(.expense, "Expense"), (.transfer, "Transfer")]
    }

    private var segmentedPicker: some View {
        GlassSegmentedPicker(selection: $selection, options: options, segmentPadding: 12)
            .fixedSize(horizontal: true, vertical: false)
    }

    var body: some View {
        if #available(iOS 16.0, *) {
            ViewThatFits(in: .horizontal) {
                segmentedPicker
                menuButton
            }
        } else {
            let availableWidth = (floatingBarWidth ?? UIScreen.main.bounds.width) - 32
            Group {
                if let segmentedWidth, segmentedWidth <= availableWidth {
                    segmentedPicker
                } else {
                    menuButton
                }
            }
            .background {
                segmentedPicker
                    .background {
                        GeometryReader { proxy in
                            Color.clear
                                .onAppear { segmentedWidth = proxy.size.width }
                                .onChange(of: proxy.size.width) { segmentedWidth = $0 }
                        }
                    }
                    .hidden()
                    .accessibilityHidden(true)
            }
        }
    }

    private var menuButton: some View {
        EntryKindMenu(selection: $selection, options: options, opensUp: true)
    }
}

enum LogDateFilter: Equatable {
    case day(Date)
    case period(InsightsPeriod)
    case custom(ClosedRange<Date>)
}

/// A custom range's dates, which open a calendar above them to pick its first and last days.
struct CustomDateRangePicker: View {
    @Binding var dates: ClosedRange<Date>
    let firstLoggedDate: Date?
    let isSearching: Bool

    @State private var expanded = false
    @State private var firstPick: Date?
    @Environment(\.floatingBarWidth) private var floatingBarWidth
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var visibleWeeks: Int { verticalSizeClass == .compact ? 2 : 4 }
    private var calendarPadding: CGFloat { 12 }

    private var width: CGFloat {
        let available = (floatingBarWidth ?? UIScreen.main.bounds.width) - 32
        // Leave room for the calendar menu and the gap beside it.
        return max(0, min(expanded ? 326 : 288, available - 44 - 8))
    }

    private var selectableDates: ClosedRange<Date> {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let fiveYearsAgo = calendar.date(byAdding: .year, value: -5, to: today) ?? today
        let earliest = calendar.startOfDay(for: firstLoggedDate ?? today)
        return min(earliest, fiveYearsAgo, dates.lowerBound)...today
    }

    private var calendarSelection: Binding<Date> {
        Binding {
            firstPick ?? dates.upperBound
        } set: { date in
            let day = Calendar.current.startOfDay(for: date)
            if let firstPick {
                dates = min(firstPick, day)...max(firstPick, day)
                setExpanded(false)
            } else {
                firstPick = day
            }
        }
    }

    private func setExpanded(_ value: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
            expanded = value
        }
        if !value { firstPick = nil }
    }

    private var title: String {
        let calendar = Calendar.current
        let end = CachedFormatter.date(template: "dMMMyyyy").string(from: dates.upperBound)
        guard dates.lowerBound != dates.upperBound else { return end }
        let template = calendar.isDate(dates.lowerBound, equalTo: dates.upperBound, toGranularity: .year) ? "dMMM" : "dMMMyyyy"
        let start = CachedFormatter.date(template: template).string(from: dates.lowerBound)
        return String(localized: "\(start) – \(end)")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: expanded ? 28 : 22)
        VStack(spacing: 0) {
            // The disappearing calendar fades inside a viewport that shrinks with the glass.
            ZStack(alignment: .bottom) {
                if expanded {
                    GlassDatePicker(
                        selection: calendarSelection,
                        in: selectableDates,
                        highlightedRange: firstPick.map { $0...$0 } ?? dates,
                        visibleWeeks: visibleWeeks
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, calendarPadding)
                    .transition(reduceMotion ? .identity : .opacity.animation(.easeOut(duration: 0.1)))
                }
            }
            .frame(height: expanded ? GlassDatePicker.calendarHeight(visibleWeeks: visibleWeeks) + 2 * calendarPadding : 0, alignment: .bottom)
            .clipped()
            .allowsHitTesting(expanded)
            .accessibilityHidden(!expanded)

            Button {
                setExpanded(!expanded)
            } label: {
                // The chevron points where the calendar opens, and turns over to close it.
                HStack(spacing: 6) {
                    Text(title)
                        .font(.app(.body, weight: .semibold))
                        .foregroundStyle(Color.PrimaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    // As the stepper's chevrons are drawn, for the other time frames.
                    Image(systemName: "chevron.up")
                        .font(.app(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.PrimaryText)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(width: width)
        .clipShape(shape)
        .glassBackground(in: shape, tint: .glassTint, interactive: !expanded)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .onChange(of: isSearching) { searching in
            if searching { setExpanded(false) }
        }
    }
}

struct TransactionsList: View {
    var filter: FilterType
    var category: CategorySlice?
    var account: AccountChoice
    var tag: NoteTag?
    var dateFilter: LogDateFilter?
    var entryKind: EntryKind

    @AppStorage("showUpcomingTransactions", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var showUpcoming: Bool = true
    @AppStorage("showUpcomingTransactionsWhenUpcoming", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var showSoon: Bool = false

    @ObservedObject var dataController = DataController.shared

    @FetchRequest<Transaction>(sortDescriptors: [
        SortDescriptor(\.day, order: .reverse),
        SortDescriptor(\.date, order: .reverse),
        SortDescriptor(\.note)
    ], predicate: NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg)) private var transactions: FetchedResults<Transaction>

    var body: some View {
        VStack {
            if (filter == .all && showUpcoming) || filter == .upcoming {
                FutureListView(dataController: dataController, filterMode: filter == .upcoming, limitedMode: filter == .all && showSoon)
                    .padding(.top, 10)
            }

            switch filter {
            case .all:
                ListView(transactions: _transactions, showsReceiptScans: true)
            case .category:
                FilteredCategoryView(category: category)
            case .account:
                FilteredAccountView(account: account)
            case .tag:
                if let tag {
                    FilteredTagView(tag: tag)
                } else {
                    EmptyStateView(systemImage: "number", title: "No tags yet. Type # in a note to add one.")
                        .fillsScrollViewport()
                }
            case .date:
                switch dateFilter {
                case let .day(date):
                    FilteredDateView(date: date)
                case let .period(period):
                    FilteredPeriodView(period: period)
                case let .custom(dates):
                    let end = Calendar.current.date(byAdding: .day, value: 1, to: dates.upperBound) ?? .now
                    FilteredPeriodView(start: dates.lowerBound, end: min(end, .now), emptyTitle: "No logs yet")
                case nil:
                    EmptyView()
                }
            case .recurring:
                FilteredRecurringView()
            case .type:
                FilteredTypeView(entryKind: entryKind)
            case .upcoming:
                EmptyView()
            }
        }
    }
}

struct ListView: View {
    @FetchRequest<Transaction> var transactions: FetchedResults<Transaction>
    /// An account's own list counts its transfers in each day's total: money did leave or reach it.
    /// Everywhere else a transfer is neither spending nor income.
    var countsTransfers = false
    /// Feature Lab: the main log shows receipts being read at the top of today.
    var showsReceiptScans = false

    @ObservedObject private var receiptScanner = ReceiptScanner.shared

    @AppStorage("showCents", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var showCents: Bool = true

    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var currency: String = Locale.current.currencyCode ?? "USD"
    
    @AppStorage("showExpenseOrIncomeSign", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
    var showExpenseOrIncomeSign: Bool = true

    @AppStorage("swapTimeLabel", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var swapTimeLabel: Bool = false

    /// How many days the list has built so far. It grows a page at a time as the end scrolls into view.
    @State private var dayLimit = ListView.daysPerPage

    /// Days built before the list asks for more. Enough to fill several screens on an iPad.
    static let daysPerPage = 60

    /// One day of the list as a plain value. SwiftUI's display-link thread lays out lazy stacks, and reading
    /// fetch results there trips their main-actor check (DIME-IOS-7/8/D), so the ForEach is given an
    /// array built here on the main thread instead.
    private struct DaySection: Identifiable {
        let id: Date?
        let transactions: [Transaction]
    }

    /// The transactions split into days. Every list sorts by `day` first, so a day's transactions are next to
    /// each other.
    ///
    /// This used to be a SectionedFetchRequest. Its sections could fall out of step with its objects while
    /// CloudKit merged changes, and reading them then threw an NSRangeException from
    /// `-[NSArray subarrayWithRange:]` (DIME-IOS-2B). Grouping here can't run past the end of the array.
    ///
    /// It stops after `limit` days. Body runs on the main thread every time the list redraws, and walking a
    /// whole history of several thousand transactions there, faulting in each one's day, hung the log for
    /// seconds (DIME-IOS-8T). `hasMore` says transactions were left over.
    private static func days(of transactions: FetchedResults<Transaction>, limit: Int) -> (days: [DaySection], hasMore: Bool) {
        var days: [DaySection] = []
        var current: [Transaction] = []
        var currentDay: Date?

        for transaction in transactions {
            let day = transaction.day

            if !current.isEmpty, day != currentDay {
                days.append(DaySection(id: currentDay, transactions: current))
                current = []

                if days.count >= limit {
                    return (days, true)
                }
            }

            currentDay = day
            current.append(transaction)
        }

        if !current.isEmpty {
            days.append(DaySection(id: currentDay, transactions: current))
        }

        return (days, false)
    }

    var body: some View {
        // Collects object references only, and only for the days built so far; the dedupe and totals stay per
        // visible day.
        let (days, hasMore) = Self.days(of: transactions, limit: dayLimit)
        let scans = showsReceiptScans ? receiptScanner.jobs : []
        let todayID = days.first.flatMap { day in day.id.flatMap { Calendar.current.isDateInToday($0) ? day.id : nil } }

        LazyVStack(spacing: 0) {
            // Nothing logged today yet: the receipts being read get today's heading to themselves.
            if !scans.isEmpty, todayID == nil {
                VStack(spacing: 0) {
                    dayHeading(dateConverter(date: Date.now).uppercased(), total: "", accessibilityLabel: Text(verbatim: dateConverter(date: Date.now)))

                    receiptScanRows(scans)
                }
                .padding(.bottom, 18)
                .transition(.opacity)
            }

            ForEach(days) { day in
                let filtered = filterOutDupes(day.transactions)
                let dateText = dateConverter(date: day.id ?? Date.now).uppercased()

                VStack(spacing: 0) {
                    dayHeading(dateText, total: filtered.string, accessibilityLabel: Text(String(localized: "\(filtered.string) was spent \(dateConverterAccessibilityLabel(date: day.id ?? Date.now))")))

                    if !scans.isEmpty, todayID != nil, day.id == todayID {
                        receiptScanRows(scans)
                    }

                    ForEach(filtered.transactions, id: \.id) { transaction in
                        SingleTransactionView(transaction: transaction, showCents: showCents, currency: currency, swapTimeLabel: swapTimeLabel, future: false, showExpenseOrIncomeSign: showExpenseOrIncomeSign)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 10))
                .contextMenu {
                    if #available(iOS 16.0, *) {
                        Button {
                            guard let image = ImageRenderer(content: SingleDayPhotoView(amountText: filtered.string, dateText: dateText, transactions: filtered.transactions, showCents: showCents, currency: currency, swapTimeLabel: swapTimeLabel, future: false)).uiImage else {
                                return
                            }

                            UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)

                            Toasts.shared.show(.done("Image Saved"), for: 3)
                        } label: {
                            Label("Save as Photo", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                .padding(.bottom, 18)
            }

            // The lazy stack lays this out only once the user scrolls near the end of the built days.
            if hasMore {
                Color.clear
                    .frame(height: 1)
                    .onAppear {
                        dayLimit += Self.daysPerPage
                    }
                    .accessibilityHidden(true)
            }
        }
    }

    private func dayHeading(_ dateText: String, total: String, accessibilityLabel: Text) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(dateText)
                Spacer()

                Text(total)
                    .layoutPriority(1)
            }
            .font(.app(.callout, weight: .semibold))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundColor(Color.SubtitleText)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)

            Line()
                .stroke(Color.Outline, style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
    }

    private func receiptScanRows(_ scans: [ReceiptScanner.Job]) -> some View {
        ForEach(scans) { job in
            ReceiptScanRow(job: job)
        }
    }

    func filterOutDupes(_ day: [Transaction]) -> (transactions: [Transaction], string: String) {
        var seen = Set<UUID?>()
        let unique = day.filter { entity -> Bool in
            seen.insert(entity.id).inserted
        }

        // An account's own list shows its own side of each transfer; every other list shows each transfer once.
        let filtered = countsTransfers ? unique : unique.oneLegPerTransfer()

        let numberFormatter = CachedFormatter.currency(currency, maximumFractionDigits: showCents ? 2 : 0)

        let counted = filtered.filter { countsTransfers || !$0.isTransfer }

        // A day with only transfers has no spending or income to total.
        if counted.isEmpty && !filtered.isEmpty {
            return (filtered, "")
        }

        let dayMoney = counted.total(using: .current(), signed: true)
        let total = dayMoney.value

        let text: String

        if total >= 0 {
            text = "+" + (numberFormatter.string(from: NSNumber(value: total)) ?? "$0")
        } else {
            text = (numberFormatter.string(from: NSNumber(value: total)) ?? "$0")
        }

        return (filtered, dayMoney.report.marking(text))
    }
}

/// The order of the upcoming list, kept apart from the view so it can be tested.
enum UpcomingOrder {
    /// Latest first by `date`, keeping only those before `cutoff` when there is one. `date` is asked once
    /// for each item rather than on each comparison of the sort.
    static func ordered<Item>(_ items: [Item], before cutoff: Date?, date: (Item) -> Date) -> [Item] {
        var dated = items.map { (item: $0, date: date($0)) }

        if let cutoff {
            dated.removeAll { $0.date >= cutoff }
        }

        return dated.sorted { $0.date > $1.date }.map(\.item)
    }
}

struct FutureListView: View {
    @ObservedObject var dataController = DataController.shared

    @FetchRequest private var fetchedResults: FetchedResults<Transaction>
    var filterMode: Bool
    var limitedMode: Bool

    /// Each upcoming transfer once, latest first; only the next two weeks' in limited mode.
    var transactions: [Transaction] {
        let now = Date.now
        let calendar = Calendar.current
        let cutoff: Date? = limitedMode
            ? calendar.date(byAdding: .weekOfYear, value: 2, to: calendar.startOfDay(for: now))
            : nil

        return UpcomingOrder.ordered(fetchedResults.oneLegPerTransfer(), before: cutoff) {
            $0.wrappedDate > now ? $0.wrappedDate : $0.nextTransactionDate
        }
    }

    @AppStorage("showCents", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var showCents: Bool = true

    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var currency: String = Locale.current.currencyCode ?? "USD"
    
    @AppStorage("showExpenseOrIncomeSign", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
    var showExpenseOrIncomeSign: Bool = true

    @AppStorage("swapTimeLabel", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var swapTimeLabel: Bool = false

    func totalString(for transactions: [Transaction]) -> String {
        // Transfers are neither spending nor income, so upcoming ones show without counting.
        let counted = transactions.filter { !$0.isTransfer }

        if counted.isEmpty {
            return ""
        }

        let numberFormatter = CachedFormatter.currency(currency, maximumFractionDigits: showCents ? 2 : 0)

        let money = counted.total(using: .current(), signed: true)
        let total = money.value

        if total >= 0 {
            return money.report.marking("+" + (numberFormatter.string(from: NSNumber(value: total)) ?? "$0"))
        } else {
            return money.report.marking(numberFormatter.string(from: NSNumber(value: total)) ?? "$0")
        }
    }

    var body: some View {
        // Worked out once a pass: sorting needs each one's next date, which is calendar math (DIME-IOS-98).
        content(transactions)
    }

    @ViewBuilder
    private func content(_ transactions: [Transaction]) -> some View {
        if !transactions.isEmpty {
            VStack(spacing: 0) {
                VStack(spacing: 4) {
                    HStack {
                        Text("UPCOMING")
                        Spacer()

                        Text(totalString(for: transactions))
                    }
                    .font(.app(.callout, weight: .semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
//                    .font(.app(size: 14, weight: .semibold))
                    .foregroundColor(Color.SubtitleText)
                    .accessibilityElement(children: .ignore)

                    Line()
                        .stroke(Color.Outline, style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                }
                .padding(.horizontal, 10)

                ForEach(transactions) { transaction in
                    SingleTransactionView(transaction: transaction, showCents: showCents, currency: currency, swapTimeLabel: swapTimeLabel, future: true, showExpenseOrIncomeSign: showExpenseOrIncomeSign)
                }
            }
            .padding(.bottom, 18)
        } else if filterMode {
            EmptyStateView(systemImage: "calendar.badge.clock", title: "No upcoming logs")
                .fillsScrollViewport()
        } else {
            EmptyView()
        }
    }

    init(dataController _: DataController, filterMode: Bool, limitedMode: Bool) {
        let recurringPredicate = NSPredicate(format: "%K > %i", #keyPath(Transaction.recurringType), 0)
        let futurePredicate = NSPredicate(format: "%K > %@", #keyPath(Transaction.date), Date.now as CVarArg)

        let upcomingPredicate = NSCompoundPredicate(type: .or, subpredicates: [recurringPredicate, futurePredicate])

        _fetchedResults = FetchRequest<Transaction>(sortDescriptors: [], predicate: upcomingPredicate)

        self.filterMode = filterMode
        self.limitedMode = limitedMode
    }
}

struct SingleTransactionView: View {
    let transaction: Transaction
    let showCents: Bool
    let currency: String
    let swapTimeLabel: Bool
    let future: Bool
    let showExpenseOrIncomeSign: Bool
    var subtitle: String? = nil

    @State var refreshID = UUID()

    @ObservedObject var dataController = DataController.shared
    @ObservedObject var autoCategorizer = AutoCategorizer.shared
    @ObservedObject var receiptScanner = ReceiptScanner.shared
    @EnvironmentObject var transactionManager: OverallTransactionManager

    @Environment(\.logAccount) private var logAccount
    @Environment(\.logTag) private var logTag
    @Environment(\.showsAccountNames) private var showsAccountNames
    @Environment(\.selectsLogRows) private var selectsLogRows

    /// The note's tags, which the title leaves out. In a tag's own list, only its others.
    private var shownTags: [NoteTag] {
        transaction.tags.filter { $0 != logTag }
    }

    private func tagText(_ tags: [NoteTag]) -> Text {
        guard !tags.isEmpty else { return Text(verbatim: "") }
        return Text(verbatim: " · ")
            + Text(verbatim: tags.map(\.label).joined(separator: " ")).foregroundColor(Color.NoteTag.opacity(future ? 0.6 : 1))
    }

    /// Shown on the side page beside the log, on a wide screen.
    var isSelected: Bool {
        selectsLogRows && transactionManager.selected == transaction
    }

    /// Apple Intelligence is picking a category for it.
    var isCategorising: Bool {
        autoCategorizer.pending.contains(transaction.objectID)
    }

    /// Just logged from a receipt, and still glimmering from the receipt's row (Feature Lab).
    var isArrivingFromReceipt: Bool {
        receiptScanner.revealing.contains(transaction.objectID)
    }

    /// The category tile, with sparkles and a turning ring while Apple Intelligence picks the category.
    var categoryTile: some View {
        var tile = EmojiLogView(transaction: transaction, future: future)

        if isCategorising {
            tile.symbol = "sparkles"
        }

        return tile
            .overlay {
                if isCategorising || isArrivingFromReceipt {
                    AutoCategoryTileRing()
                        .transition(.opacity)
                }
            }
    }

    /// A transfer in a list of every account is neither spending nor income, so it has no sign or colour.
    /// In an account's own list it's money leaving or arriving, like any other.
    var isNeutralTransfer: Bool {
        transaction.isTransfer && logAccount == nil
    }

    // delete mode
//    @State private var toDelete: Transaction?
//    @State var deleteMode = false
//
//    // edit mode
//    @State private var toEdit: Transaction?

    @State private var offset: CGFloat = 0
    @State private var deleted: Bool = false
    var deletePopup: Bool {
        return abs(offset) > UIScreen.main.bounds.width * 0.2
    }

    var deleteConfirm: Bool {
        return abs(offset) > UIScreen.main.bounds.width * 0.42
    }

    @GestureState var isDragging = false
    @State private var swipeAxis: Axis?
    @State private var isPressed = false
    @State private var rowHeight: CGFloat = 0
    @State private var collapsedHeight: CGFloat?

    private let deleteButtonReveal: CGFloat = 66

    var revealProgress: CGFloat {
        min(1, abs(offset) / (UIScreen.main.bounds.width * 0.2))
    }

    var deleteButtonScale: CGFloat {
        deleteConfirm ? 1.08 : 0.6 + 0.4 * revealProgress
    }

    var transactionAmountString: String {
        if let code = transaction.currencyCode, code.uppercased() != currency.uppercased() {
            return MoneyFormatter.string(transaction.amount, currencyCode: code, showCents: showCents)
        }

        let numberFormatter = CachedFormatter.currency(currency, maximumFractionDigits: showCents ? 2 : 0)

        return numberFormatter.string(from: NSNumber(value: transaction.amount)) ?? "$0"
    }

    var accessibilityAmount: String {
        guard let converted = transaction.convertedAmountText(showCents: showCents) else {
            return MoneyFormatter.string(transaction.wrappedAmount, currencyCode: transaction.currencyCode ?? currency)
        }

        return "\(transactionAmountString), \(converted)"
    }

    @ViewBuilder
    func amountWithConversion(_ amount: Text) -> some View {
        if let converted = transaction.convertedAmountText(showCents: showCents) {
            VStack(alignment: .trailing, spacing: 0) {
                amount

                Text(converted)
                    .font(.app(.caption, weight: .medium))
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
            }
            .layoutPriority(1)
        } else {
            amount
        }
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            Image(systemName: deleteConfirm ? "trash.fill" : "trash")
                .font(.app(.body, weight: .semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .foregroundColor(deleteConfirm ? Color.AlertRed : Color.PrimaryText)
                .frame(width: 44, height: 44)
                .glassBackground(in: Circle(), tint: deleteConfirm ? Color.AlertRed.opacity(0.35) : .glassTint, interactive: false, fallback: deleteConfirm ? Color.AlertRed.opacity(0.23) : Color.SecondaryBackground)
                .scaleEffect(deleteButtonScale)
                .opacity(deleted ? 0 : revealProgress)
                .animation(.spring(response: 0.3, dampingFraction: 0.55), value: deleteConfirm)
                .padding(.trailing, 10)
                .offset(x: max(0, deleteButtonReveal + offset))
                .accessibilityHidden(true)

            HStack(spacing: 12) {
                categoryTile
                    .fixedSize(horizontal: true, vertical: true)
                    .overlay(alignment: .bottomTrailing) {
                        if transaction.recurringType > 0 {
                            Image(systemName: "repeat")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(Color.IncomeGreen)
                                .frame(width: 20, height: 20)
                                .glassBackground(in: Circle(), tint: Color.IncomeGreen.opacity(0.25), interactive: false, fallback: Color.IncomeGreen.opacity(0.2))
                                .offset(x: 5, y: 5)
                        }
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text(transaction.displayTitle)
                        .font(.app(.body, weight: .medium))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundColor(future ? Color.SubtitleText : Color.PrimaryText)
                        .lineLimit(1)

                    (Text(getSubtitle()) + tagText(shownTags))
                        .font(.app(.subheadline, weight: .medium))
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .foregroundColor(future ? Color.EvenLighterText : Color.SubtitleText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if transaction.isBalanceAdjustment {
                    // Always signed, never green: it corrects the balance and is neither spending nor income.
                    amountWithConversion(Text((transaction.income ? "+" : "-") + transactionAmountString)
                        .font(.app(.title3, weight: .medium))
                        .foregroundColor(Color.SubtitleText))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .layoutPriority(1)
                } else if isNeutralTransfer {
                    amountWithConversion(Text(transactionAmountString)
                        .font(.app(.title3, weight: .medium))
                        .foregroundColor(future ? Color.SubtitleText : Color.PrimaryText))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .layoutPriority(1)
                } else if transaction.income {
                    amountWithConversion(Text(showExpenseOrIncomeSign ? "+\(transactionAmountString)" : transactionAmountString)
                        .font(.app(.title3, weight: .medium))
                        .foregroundColor(future ? Color.SubtitleText : Color.IncomeGreen))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .layoutPriority(1)

                } else {
                    amountWithConversion(Text(showExpenseOrIncomeSign ? "-\(transactionAmountString)" : transactionAmountString)
                        .font(.app(.title3, weight: .medium))
                        .foregroundColor(future ? Color.SubtitleText : Color.PrimaryText))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
            }
            .id(refreshID)
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.SettingsBackground)
                    .opacity(isPressed || isSelected ? 1 : 0)
            }
            .autoCategoryGlimmer(isCategorising || isArrivingFromReceipt)
            .scaleEffect(isPressed ? 0.98 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .onTapGesture {
                #if DEBUG
                UITestProbe.rowTapped()
                #endif
                // On the next main-queue turn, once the tap has been handled: set while it still was, the sheet
                // now and then never showed and the item was cleared, so a tap opened nothing.
                DispatchQueue.main.async {
                    // Beside the side page, a tap shows the transaction there; Edit on it opens the sheet.
                    if selectsLogRows {
                        transactionManager.selectedIsUpcoming = isNextPayment
                        transactionManager.selected = transaction
                    } else {
                        transactionManager.editsUpcoming = isNextPayment
                        transactionManager.toEdit = transaction
                    }
                }
            }
            .onLongPressGesture(minimumDuration: 60, maximumDistance: 8, pressing: { pressing in
                withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                    isPressed = pressing && offset == 0 && !isDragging
                }
            }, perform: {})
            .contextMenu {
                // One that's still to come is deleted instead, which asks whether to stop: stopping alone would leave it.
                // Either way it says what stays.
                if transaction.recurringType > 0, transaction.wrappedDate <= Date.now {
                    Button {
                        transactionManager.toDelete = transaction
                        transactionManager.future = future
                        transactionManager.stopsOnly = true
                        transactionManager.showPopup = true
                    } label: {
                        Label("Stop Recurring", systemImage: "xmark")
                    }
                }

                Button {
                    transactionManager.editsUpcoming = isNextPayment
                    transactionManager.toEdit = transaction
                } label: {
                    Label("Edit", systemImage: "pencil")
                }

                Button {
                    transactionManager.toDelete = transaction
                    transactionManager.future = future
                    transactionManager.stopsOnly = false
                    transactionManager.showPopup = true
                } label: {
                    Label("Delete", systemImage: "xmark.bin")
                }
            }
            .offset(x: offset)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(transaction.displayTitle), \(accessibilityAmount), Transaction Category: \(transaction.wrappedCategoryName), Transaction made at \(timeConverterAccessibilityLabel(date: transaction.wrappedDate))") + Text(verbatim: shownTags.map { ", " + $0.label }.joined()))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityValue(isCategorising ? Text("Choosing a category") : Text(verbatim: ""))
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { rowHeight = proxy.size.height }
                    .onChange(of: proxy.size.height) { rowHeight = $0 }
            }
        }
        .frame(height: collapsedHeight, alignment: .top)
        .clipShape(Rectangle().inset(by: collapsedHeight == nil ? -UIScreen.main.bounds.width : 0))
        .onChange(of: deletePopup) { _ in
            if deletePopup {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
        .onChange(of: deleteConfirm) { _ in
            if deleteConfirm {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            }
        }
        .animation(.easeInOut, value: deletePopup)
        .modifier(RowSwipeModifier(legacy: legacySwipe, onChanged: { width in
            withAnimation {
                offset = min(0, width)
            }
        }, onEnded: finishSwipe))
        .onChange(of: isDragging) { _ in
            if !isDragging && !deleted {
                swipeAxis = nil
                withAnimation(.easeInOut(duration: 0.3)) {
                    offset = 0
                }
            }
        }
        .onChange(of: transactionManager.toDelete) { newValue in
            if newValue == nil {
                deleted = false
                offset = 0
                collapsedHeight = nil
//                withAnimation(.easeInOut(duration: 0.3)){
//                   offset = 0
//                }
            }
        }
    }

    var legacySwipe: some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($isDragging, body: { _, state, _ in
                state = true
            })
            .onChanged { value in
                let width = value.translation.width
                let height = value.translation.height

                if swipeAxis == nil {
                    swipeAxis = width < 0 && abs(width) > abs(height) * 1.6 ? .horizontal : .vertical
                }

                if swipeAxis == .horizontal {
                    withAnimation {
                        offset = min(0, width)
                    }
                }
            }
            .onEnded { _ in
                let wasHorizontal = swipeAxis == .horizontal
                swipeAxis = nil
                if wasHorizontal {
                    finishSwipe()
                }
            }
    }

    /// In Upcoming, the next payment of one that's logged already. The transaction behind the row is the logged one.
    var isNextPayment: Bool {
        future && transaction.wrappedDate < Date.now && transaction.recurringType > 0
    }

    func finishSwipe() {
        // Deleting any payment of a repeat asks first, or says what happens to the others.
        if deleteConfirm, transaction.recurringType == 0, !transaction.onceRecurring {
            deleted = true
            withAnimation(.easeInOut(duration: 0.3)) {
                offset -= UIScreen.main.bounds.width
            }

            collapsedHeight = rowHeight

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                withAnimation(.easeInOut(duration: 0.25)) {
                    collapsedHeight = 0
                }
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                withAnimation {
                    dataController.deleteTransaction(transaction)
                }
            }
        } else if deletePopup || deleteConfirm {
            withAnimation(.easeInOut(duration: 0.3)) {
                offset = 0
            }

            transactionManager.future = future
            transactionManager.stopsOnly = false
            transactionManager.toDelete = transaction
            transactionManager.showPopup = true
        } else {
            withAnimation(.easeInOut(duration: 0.3)) {
                offset = 0
            }
        }
    }

    func getSubtitle() -> String {
        if let subtitle {
            return subtitle
        }

        let base: String

        if future {
            if transaction.wrappedDate > Date.now {
                base = dateFormatter(date: transaction.wrappedDate)
            } else {
                base = dateFormatter(date: transaction.nextTransactionDate)
            }
        } else if swapTimeLabel {
            if transaction.isBalanceAdjustment {
                base = String(localized: "Balance adjustment")
            } else {
                base = transaction.isTransfer ? String(localized: "Transfer") : transaction.wrappedCategoryName
            }
        } else {
            base = CachedFormatter.date(template: "jmm").string(from: transaction.wrappedDate)
        }

        return base + leftSuffix + accountSuffix
    }

    /// How many payments are left, for an upcoming one that ends.
    var leftSuffix: String {
        guard future, let left = transaction.paymentsLeft else { return "" }
        return " · " + (left <= 1 ? String(localized: "Last payment") : String(localized: "\(left) left"))
    }

    /// Where the transaction is, when that isn't already clear from the list or the title.
    var accountSuffix: String {
        if transaction.isBalanceAdjustment {
            // Titled "Balance adjustment" unless it has a note, which then comes first.
            let hasNote = !transaction.noteWithoutTags.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            var suffix = hasNote && !swapTimeLabel ? " · " + String(localized: "Balance adjustment") : ""
            if showsAccountNames, logAccount == nil {
                suffix += " · " + transaction.accountName
            }
            return suffix
        }

        if transaction.isTransfer {
            // A transfer without a note is already titled with its accounts.
            let hasNote = !transaction.noteWithoutTags.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard hasNote, let title = transaction.transferTitle else { return "" }
            return " · " + title
        }

        guard showsAccountNames, logAccount == nil else { return "" }
        return " · " + transaction.accountName
    }
}

func dateFormatter(date: Date) -> String {
    CachedFormatter.date(template: "dMMM").string(from: date).uppercased()
}

struct EmojiLogView: View {
    let emoji: String
    let colour: String
    let future: Bool
    let huge: Bool
    /// An SF Symbol shown in place of the emoji, for transactions without a category.
    var symbol: String?

    var body: some View {
        ZStack {
            if future {
                RoundedRectangle(cornerRadius: huge ? 18 : 12, style: .continuous)
                    .strokeBorder(Color(hex: colour).opacity(0.73), lineWidth: 2)
            } else {
                RoundedRectangle(cornerRadius: huge ? 18 : 12, style: .continuous)
                    .fill(Color(hex: colour).opacity(0.25))
            }

            if let symbol {
                // A hidden emoji keeps the tile the same size as a categorised one.
                Text("😄")
                    .font(.system(huge ? .title : .title3))
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .padding(8)
                    .hidden()
                    .overlay {
                        Image(systemName: symbol)
                            .font(.app(huge ? .title2 : .body, weight: .bold))
                            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                            .foregroundColor(Color(hex: colour))
                    }
            } else {
                Text(emoji)
                    .font(.system(huge ? .title : .title3))
                    // future ? .caption :
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .padding(8)
            }
//                .font(.system(size: huge ? 45 : future ? 16: 20))
        }
        .opacity(future ? 0.6 : 1)
    }

    init(emoji: String, colour: String, future: Bool, huge: Bool = false) {
        self.emoji = emoji
        self.colour = colour
        self.future = future
        self.huge = huge
    }

    /// The transaction's category, or a grey arrow when it has none. Transfers have two arrows, and balance
    /// adjustments plus and minus.
    init(transaction: Transaction, future: Bool, huge: Bool = false) {
        if transaction.isBalanceAdjustment {
            self.init(emoji: "", colour: Uncategorised.colour, future: future, huge: huge)
            symbol = BalanceAdjustmentView.symbol
        } else if transaction.isTransfer {
            self.init(emoji: "", colour: Uncategorised.colour, future: future, huge: huge)
            symbol = "arrow.left.arrow.right"
        } else {
            self.init(category: transaction.category, income: transaction.income, future: future, huge: huge)
        }
    }

    init(category: Category?, income: Bool, future: Bool, huge: Bool = false) {
        if let category {
            self.init(emoji: category.wrappedEmoji, colour: category.wrappedColour, future: future, huge: huge)
        } else {
            self.init(emoji: "", colour: Uncategorised.colour, future: future, huge: huge)
            symbol = Uncategorised.symbol(income: income)
        }
    }
}

struct DeleteTransactionAlert: View {
    @ObservedObject var dataController = DataController.shared
    @EnvironmentObject var transactionManager: OverallTransactionManager

    /// A row of Upcoming: the next payment of one that's logged already, which is what `toDelete` is.
    private func isNextPayment(_ transaction: Transaction) -> Bool {
        transactionManager.future && transaction.wrappedDate < Date.now && transaction.recurringType > 0
    }

    private enum Action {
        case delete, deleteKeepingRepeat, stop
    }

    private func perform(_ action: Action, on transaction: Transaction) {
        let isNext = isNextPayment(transaction)
        transactionManager.showPopup = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            withAnimation(.easeInOut(duration: 0.5)) {
                switch action {
                case .delete:
                    dataController.deleteTransaction(transaction)
                case .stop:
                    dataController.stopRecurring(transaction)
                case .deleteKeepingRepeat where isNext:
                    dataController.skipNextPayment(of: transaction)
                case .deleteKeepingRepeat:
                    dataController.deleteKeepingRecurrence(transaction)
                }
            }
            transactionManager.toDelete = nil
        }
    }

    @ViewBuilder
    private func sheet(for transaction: Transaction) -> some View {
        let isNext = isNextPayment(transaction)
        let role = transaction.repeatRole(upcoming: isNext)

        if transactionManager.stopsOnly {
            ConfirmationSheet(title: "Stop Recurring?", message: LocalizedStringKey(RepeatNote.laterPaymentsStop)) {
                ConfirmationDestructiveButton("Stop Recurring") { perform(.stop, on: transaction) }
                ConfirmationCancelButton { transactionManager.showPopup = false }
            }
        } else {
            ConfirmationSheet(
                title: "Delete '\(transaction.displayTitle)'?",
                // The logged payment of a transfer stays, so nothing leaves its accounts.
                message: LocalizedStringKey(isNext && transaction.isTransfer ? RepeatNote.laterPaymentsStop : RepeatNote.deleting(role, isTransfer: transaction.isTransfer))
            ) {
                if role.hasLaterPayments, dataController.canSplitRecurrence(of: transaction) {
                    ConfirmationDestructiveButton("Delete and Keep Recurring") { perform(.deleteKeepingRepeat, on: transaction) }
                }

                if isNext {
                    ConfirmationDestructiveButton("Stop Recurring") { perform(.stop, on: transaction) }
                } else {
                    ConfirmationDestructiveButton(role.hasLaterPayments ? "Delete and Stop Recurring" : "Delete") { perform(.delete, on: transaction) }
                }

                ConfirmationCancelButton { transactionManager.showPopup = false }
            }
        }
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .diagnosedSheet("logTransactionActions", isPresented: $transactionManager.showPopup) {
                if let transaction = transactionManager.toDelete, !transaction.isGone {
                    sheet(for: transaction)
                }
            }
    }
}

struct BackgroundBlurView: UIViewRepresentable {
    func makeUIView(context _: Context) -> UIView {
        let view = UIView()
        DispatchQueue.main.async {
            view.superview?.superview?.backgroundColor = .clear
        }
        return view
    }

    func updateUIView(_: UIView, context _: Context) {}
}

struct FilteredRecurringView: View {
    @FetchRequest<Transaction> private var transactions: FetchedResults<Transaction>

    var body: some View {
        if transactions.isEmpty {
            EmptyStateView(systemImage: "arrow.triangle.2.circlepath", title: "No recurring logs")
                .fillsScrollViewport()
        } else {
            ListView(transactions: _transactions)
        }
    }

    init() {
        let recurringPredicate = NSPredicate(format: "%K = %d", #keyPath(Transaction.onceRecurring), true)
        let datePredicate = NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg)

        // Recurring transfers too; the list shows each once.
        let andPredicate = NSCompoundPredicate(type: .and, subpredicates: [recurringPredicate, datePredicate])

        _transactions = FetchRequest<Transaction>(sortDescriptors: [
            SortDescriptor(\.day, order: .reverse),
            SortDescriptor(\.date, order: .reverse),
            SortDescriptor(\.note, order: .reverse)
        ], predicate: andPredicate)
    }
}

struct FilteredTypeView: View {
    @FetchRequest<Transaction> private var transactions: FetchedResults<Transaction>

    let entryKind: EntryKind

    private var emptyTitle: LocalizedStringKey {
        switch entryKind {
        case .expense: return "No expense logs"
        case .income: return "No income logs"
        case .transfer: return "No transfer logs"
        }
    }

    var body: some View {
        if transactions.isEmpty {
            EmptyStateView(systemImage: "tray", title: emptyTitle)
                .fillsScrollViewport()
        } else {
            ListView(transactions: _transactions)
        }
    }

    init(entryKind: EntryKind) {
        _transactions = FetchRequest<Transaction>(sortDescriptors: [
            SortDescriptor(\.day, order: .reverse),
            SortDescriptor(\.date, order: .reverse)
        ], predicate: Self.predicate(for: entryKind, through: .now))

        self.entryKind = entryKind
    }

    static func predicate(for entryKind: EntryKind, through now: Date) -> NSPredicate {
        let datePredicate = NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), now as NSDate)
        if entryKind == .transfer {
            let transferPredicate = NSPredicate(format: "%K != nil", #keyPath(Transaction.transferID))
            // A balance adjustment moves no money between accounts.
            return NSCompoundPredicate(andPredicateWithSubpredicates: [datePredicate, transferPredicate, BalanceAdjustmentPredicate.excluded])
        }

        let incomePredicate = NSPredicate(format: "%K == %@", #keyPath(Transaction.income), NSNumber(value: entryKind == .income))
        return NSCompoundPredicate(andPredicateWithSubpredicates: [datePredicate, incomePredicate, TransferPredicate.excluded])
    }
}

struct FilteredCategoryView: View {
    @FetchRequest<Transaction> private var transactions: FetchedResults<Transaction>

    var category: CategorySlice?

    var body: some View {
        if transactions.isEmpty || category == nil {
            EmptyStateView(systemImage: category?.group == nil ? "square.grid.2x2" : "folder", title: category?.group == nil ? "No logs in this category" : "No logs in this group")
                .fillsScrollViewport()
        } else {
            ListView(transactions: _transactions)
        }
    }

    init(category: CategorySlice?) {
        if let category {
            let categoryPredicate = category.predicate
            let datePredicate = NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg)

            let andPredicate = NSCompoundPredicate(type: .and, subpredicates: [categoryPredicate, datePredicate])

            _transactions = FetchRequest<Transaction>(sortDescriptors: [
                SortDescriptor(\.day, order: .reverse),
                SortDescriptor(\.date, order: .reverse)
            ], predicate: andPredicate)
        } else {
            _transactions = FetchRequest<Transaction>(sortDescriptors: [
                SortDescriptor(\.day, order: .reverse),
                SortDescriptor(\.date, order: .reverse)
            ])
        }

        self.category = category
    }
}

struct FilteredAccountView: View {
    @FetchRequest<Transaction> private var transactions: FetchedResults<Transaction>

    let account: AccountChoice

    var body: some View {
        if transactions.isEmpty {
            EmptyStateView(systemImage: "tray", title: "No logs in this account")
                .fillsScrollViewport()
        } else {
            ListView(transactions: _transactions, countsTransfers: true)
                .environment(\.logAccount, account)
        }
    }

    /// Both legs of a transfer belong to their own accounts, so each account's list shows its own side.
    init(account: AccountChoice) {
        let datePredicate = NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg)

        _transactions = FetchRequest<Transaction>(sortDescriptors: [
            SortDescriptor(\.day, order: .reverse),
            SortDescriptor(\.date, order: .reverse)
        ], predicate: NSCompoundPredicate(andPredicateWithSubpredicates: [account.predicate, datePredicate]))

        self.account = account
    }
}

/// The account the log is filtered to.
struct AccountFilterView: View {
    @Binding var account: AccountChoice
    @ObservedObject var dataController = DataController.shared
    @FetchRequest(sortDescriptors: []) private var accounts: FetchedResults<Account>
    @AppStorage(MainAccount.nameKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var mainAccountName = ""
    @AppStorage(MainAccount.symbolKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var mainAccountSymbol = ""
    @State private var showPicker = false

    var body: some View {
        Button {
            showPicker = true
        } label: {
            HStack(spacing: 6) {
                // Like the category filter's emoji.
                AccountIconView(symbol: account.symbol)
                    .foregroundColor(Color.SubtitleText)

                Text(account.name)
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)

                Image(systemName: "chevron.down")
                    .font(.app(.caption, weight: .bold))
                    .foregroundColor(Color.SubtitleText)
            }
            .font(.app(.body, weight: .semibold))
            .padding(.horizontal, 16)
            .frame(height: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassBackground(in: Capsule(), tint: .glassTint)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Account filter") + Text(", ") + Text(account.name))
        .accessibilityAddTraits(.isButton)
        .diagnosedSheet("logDayPicker", isPresented: $showPicker) {
            AccountPickerSheet(title: "Account", selection: Binding(get: { account }, set: { account = $0 ?? .main }))
                .environmentObject(dataController)
        }
        .onChange(of: accounts.count) { _ in
            // The filtered account was deleted.
            if let filtered = account.account, filtered.isGone {
                account = .main
            }
        }
    }
}

private struct LogAccountKey: EnvironmentKey {
    static let defaultValue: AccountChoice? = nil
}

private struct ShowsAccountNamesKey: EnvironmentKey {
    static let defaultValue = false
}

private struct FilterLogToAccountKey: EnvironmentKey {
    static let defaultValue: ((AccountChoice) -> Void)? = nil
}

extension EnvironmentValues {
    /// The account a list is showing, or nil for a list that spans every account.
    var logAccount: AccountChoice? {
        get { self[LogAccountKey.self] }
        set { self[LogAccountKey.self] = newValue }
    }

    /// Whether rows name their account: only once there's an account besides Main.
    var showsAccountNames: Bool {
        get { self[ShowsAccountNamesKey.self] }
        set { self[ShowsAccountNamesKey.self] = newValue }
    }

    /// Filters the log to one account, from its balance card. Nil outside the log.
    var filterLogToAccount: ((AccountChoice) -> Void)? {
        get { self[FilterLogToAccountKey.self] }
        set { self[FilterLogToAccountKey.self] = newValue }
    }
}

struct FilteredDateView: View {
    @FetchRequest private var transactions: FetchedResults<Transaction>

    var date: Date

    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var currency: String = Locale.current.currencyCode ?? "USD"

    @AppStorage("swapTimeLabel", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var swapTimeLabel: Bool = false

    @AppStorage("showCents", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var showCents: Bool = true
    
    @AppStorage("showExpenseOrIncomeSign", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
    var showExpenseOrIncomeSign: Bool = true

    /// Each transfer once.
    var shown: [Transaction] {
        transactions.oneLegPerTransfer()
    }

    var body: some View {
        if shown.isEmpty {
            EmptyStateView(systemImage: "calendar", title: "No logs on this day")
                .fillsScrollViewport()
        } else {
            VStack(spacing: 0) {
                ForEach(shown) { transaction in
                    SingleTransactionView(transaction: transaction, showCents: showCents, currency: currency, swapTimeLabel: swapTimeLabel, future: false, showExpenseOrIncomeSign: showExpenseOrIncomeSign)
                }
            }
        }
    }

    init(date: Date) {
        let datePredicate = NSPredicate(format: "%K == %@", #keyPath(Transaction.day), date as CVarArg)
        let futurePredicate = NSPredicate(format: "%K <= %@", #keyPath(Transaction.date), Date.now as CVarArg)

        let andPredicate = NSCompoundPredicate(type: .and, subpredicates: [futurePredicate, datePredicate])

        _transactions = FetchRequest<Transaction>(sortDescriptors: [
            SortDescriptor(\.date, order: .reverse)
        ], predicate: andPredicate)

        self.date = date
    }
}

/// Above search results: a group whose name matches, to filter the Log to everything in it.
struct GroupSearchSuggestion: View {
    @ObservedObject var group: CategoryGroup
    let action: () -> Void

    var body: some View {
        let members = group.members(in: group.managedObjectContext ?? DataController.shared.container.viewContext)
        Button(action: action) {
            HStack(spacing: 12) {
                GroupFolderIcon(tint: group.tint(members: members))
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(group.tint(members: members).opacity(0.18)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(group.wrappedName)
                        .font(.app(.body, weight: .semibold))
                        .foregroundColor(Color.PrimaryText)
                        .lineLimit(1)
                    Text("Show everything in this group")
                        .font(.app(.subheadline, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.forward")
                    .font(.app(.footnote, weight: .bold))
                    .foregroundColor(Color.SubtitleText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassBackground(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tint: .glassTint)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(group.wrappedName), group"))
        .accessibilityHint(Text("Shows everything in this group"))
        .accessibilityAddTraits(.isButton)
    }
}

struct CategoryStepperView: View {
    @Binding var categoryFilter: CategorySlice?
    @ObservedObject var dataController = DataController.shared
    @AppStorage("incomeTracking", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var incomeTracking: Bool = true
    @State var income = false
    @State var showPicker = false

    var incomeSelection: Binding<Bool> {
        Binding {
            income
        } set: { newValue in
            guard newValue != income else { return }

            income = newValue
            categoryFilter = firstSlice(income: newValue)
        }
    }

    /// The first category of a type, or No Category when there are none.
    func firstSlice(income: Bool) -> CategorySlice {
        let holding = dataController.results(for: dataController.fetchRequestForCategories(income: income))
        return holding.first.map { .categorised($0) } ?? .uncategorised(income: income)
    }

    /// The picker works in categories; picking No Category there filters to transactions without one.
    var pickerSelection: Binding<Category?> {
        Binding {
            categoryFilter?.category
        } set: { newValue in
            categoryFilter = newValue.map { .categorised($0) } ?? .uncategorised(income: income)
        }
    }

    /// Whole Group in the picker filters to every category in the group.
    var groupSelection: Binding<CategoryGroup?> {
        Binding {
            categoryFilter?.group
        } set: { newValue in
            guard let group = newValue else {
                // Picking a category or None clears the group first; the category's own binding follows.
                if categoryFilter?.group != nil { categoryFilter = .uncategorised(income: income) }
                return
            }
            let members = group.members(in: dataController.container.viewContext)
            categoryFilter = .group(group, members: members)
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            if incomeTracking {
                GlassSegmentedPicker(selection: incomeSelection, options: [(false, "Expense"), (true, "filter-picker-income")])
            }

            Button {
                showPicker = true
            } label: {
                HStack(spacing: 6) {
                    if let categoryFilter {
                        if let category = categoryFilter.category {
                            Text(category.wrappedEmoji)
                        } else if categoryFilter.group != nil {
                            GroupFolderIcon(tint: categoryFilter.tokenColour)
                        } else {
                            Image(systemName: Uncategorised.symbol(income: income))
                                .foregroundColor(Color(hex: Uncategorised.colour))
                        }
                        Text(categoryFilter.name)
                            .foregroundColor(Color.PrimaryText)
                            .lineLimit(1)
                    } else {
                        Text("Category")
                            .foregroundColor(Color.SubtitleText)
                            .lineLimit(1)
                    }

                    Image(systemName: "chevron.down")
                        .font(.app(.caption, weight: .bold))
                        .foregroundColor(Color.SubtitleText)
                }
                .font(.app(.body, weight: .semibold))
                .padding(.horizontal, 16)
                .frame(height: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassBackground(in: Capsule(), tint: capsuleColour.opacity(0.25), fallback: capsuleColour.opacity(0.23))
            .disabled(categoryFilter == nil)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Category filter") + Text(", ") + Text(categoryFilter?.name ?? ""))
            .accessibilityAddTraits(.isButton)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .diagnosedSheet("logMonthPicker", isPresented: $showPicker) {
            CategoryPickerSheet(category: pickerSelection, income: income, allowsEditing: false, allowsNone: true, pickedGroup: groupSelection)
        }
        .onAppear {
            if let categoryFilter {
                income = categoryFilter.income
            } else {
                categoryFilter = firstSlice(income: income)
            }
        }
        .onReceive(NSManagedObjectContext.recordsDidSave) { _ in
            refreshGroupFilter()
        }
    }

    /// A group filter follows the group's categories as they change, and gives way once the group is gone.
    private func refreshGroupFilter() {
        guard let group = categoryFilter?.group else { return }
        let resolved = CategoryGroups.resolve(in: dataController.container.viewContext, income: group.income)
        guard !group.isGone, resolved.isVisible(group) else {
            categoryFilter = firstSlice(income: income)
            return
        }
        let members = resolved.members(of: group)
        if members != categoryFilter?.members {
            categoryFilter = .group(group, members: members)
        }
    }

    var capsuleColour: Color {
        categoryFilter?.tokenColour ?? Color.SubtitleText
    }

    init(categoryFilter: Binding<CategorySlice?>?) {
        _categoryFilter = categoryFilter ?? Binding.constant(nil)
    }
}

func dateConverter(date: Date) -> String {
    let calendar = Calendar.current

    let dateComponents = calendar.dateComponents([.year], from: Date.now)

    let startOfCurrentYear = calendar.date(from: dateComponents) ?? Date.now

    if calendar.isDateInToday(date) {
        return String(localized: "today")
    } else if calendar.isDateInYesterday(date) {
        return String(localized: "yesterday")
    } else if startOfCurrentYear > date {
        var string = CachedFormatter.date(template: "EEEdMMMyy").string(from: date)
        string.insert("'", at: string.index(string.endIndex, offsetBy: -2))

        return string
    } else {
        return CachedFormatter.date(template: "EEEdMMM").string(from: date)
    }
}

func dateConverterAccessibilityLabel(date: Date) -> String {
    let calendar = Calendar.current

    if calendar.isDateInToday(date) {
        return String(localized: "today")
    } else if calendar.isDateInYesterday(date) {
        return String(localized: "yesterday")
    } else {
        return String(localized: "on \(CachedFormatter.date(template: "EEEdMMMyyyy").string(from: date))")
    }
}

func timeConverterAccessibilityLabel(date: Date) -> String {
    CachedFormatter.date(template: "jmm").string(from: date)
}

func dayTotal(dayTransaction: [Transaction]) -> Double {
    dayTransaction.total(using: .current(), signed: true).value
}

/// Swipe-to-delete on a row. On iOS 18+ a UIKit pan that only begins on a clear leftward swipe,
/// so vertical drags go untouched to the scroll view and the sheet.
private struct RowSwipeModifier<Legacy: Gesture>: ViewModifier {
    let legacy: Legacy
    let onChanged: (CGFloat) -> Void
    let onEnded: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(LeftSwipeGesture(onChanged: onChanged, onEnded: onEnded))
        } else {
            content.simultaneousGesture(legacy)
        }
    }
}

@available(iOS 18.0, *)
private struct LeftSwipeGesture: UIGestureRecognizerRepresentable {
    let onChanged: (CGFloat) -> Void
    let onEnded: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            onChanged(recognizer.translation(in: recognizer.view).x)
        case .ended, .cancelled, .failed:
            onEnded()
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return velocity.x < 0 && abs(velocity.x) > abs(velocity.y) * 1.6
        }
    }
}
