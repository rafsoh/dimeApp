//
//  MacModel.swift
//  DimeMac
//
//  What the Mac window shows: the page, the period, the selection, and the numbers each page reads from the
//  shared store. It reads through DataController, so the Mac counts money exactly as the iPhone does.
//

import Combine
import CoreData
import SwiftUI

enum MacPage: String, CaseIterable, Identifiable {
    case log, insights, plan, accounts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .log: return String(localized: "Log")
        case .insights: return String(localized: "Insights")
        case .plan: return String(localized: "Plan")
        case .accounts: return String(localized: "Accounts")
        }
    }

    var symbol: String {
        switch self {
        case .log: return "list.bullet.rectangle.portrait"
        case .insights: return "chart.bar.xaxis"
        case .plan: return "clock"
        case .accounts: return "creditcard"
        }
    }

    var selectedSymbol: String {
        switch self {
        case .log: return "list.bullet.rectangle.portrait.fill"
        case .insights: return "chart.bar.xaxis"
        case .plan: return "clock.fill"
        case .accounts: return "creditcard.fill"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .log: return "1"
        case .insights: return "2"
        case .plan: return "3"
        case .accounts: return "4"
        }
    }
}

/// One bar of a chart.
struct Bucket: Identifiable {
    let id: Int
    let label: String
    let value: Double
    var second: Double = 0
}

@MainActor
final class MacModel: ObservableObject {
    @Published var page: MacPage = .log {
        // Going anywhere but between a view's own list and charts leaves the view.
        didSet { if page != oldValue, openViewID != nil, !keepsView { putBackDesk() } }
    }
    /// Goes up when something new is logged by hand, for Celebrate Expenses.
    @Published private(set) var celebrations = 0
    /// Each page keeps its own, so looking at one category in the Log doesn't leave Insights showing only that.
    @Published var logFilters = Filters()
    @Published var insightsFilters = Filters()
    @Published var span: Span = .month {
        // Closed in the same step, so Insights draws the new kind of period once, with nothing left to fold away.
        didSet { if span != oldValue, insights.opened != nil { insights.opened = nil } }
    }
    @Published var offset = 0
    /// The dates picked for `Span.custom`. Not kept between launches, as on the iPhone.
    @Published var pickedDays: DayRange?
    @Published var search = "" {
        didSet { if search.isEmpty, searchesPeriod { searchesPeriod = false } }
    }
    /// A search looks through everything, as on the iPhone, until it's narrowed to the period on screen.
    @Published var searchesPeriod = false
    /// The Log's selected transactions. One shows its details; several show a summary with bulk actions.
    @Published var logSelection = ListSelection<NSManagedObjectID>()
    var selection: Set<NSManagedObjectID> { logSelection.selected }
    /// Key presses that came in faster than the run loop could publish them: each one builds on the last, so
    /// a quick Down, Down, Shift-Down isn't read from a selection that's a press behind.
    private var pendingLogSelection: ListSelection<NSManagedObjectID>?

    /// Changes the selection from a key handler. SwiftUI runs those during a view update, where publishing is a
    /// runtime warning, so the change is published on the next turn of the run loop.
    func changeSelectionFromKey(_ change: (inout ListSelection<NSManagedObjectID>) -> Void) {
        var selection = pendingLogSelection ?? logSelection
        change(&selection)
        let first = pendingLogSelection == nil
        pendingLogSelection = selection
        guard first else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let pending = pendingLogSelection else { return }
            pendingLogSelection = nil
            logSelection = pending
        }
    }
    /// What Insights shows. Kept here, so coming back to it finds it as it was.
    struct InsightsView: Equatable {
        var side = InsightsSide.spent
        var goesByAccount = false
        /// The calendar of what repeats, in place of the table. Spending only.
        var showsRecurring = false
        /// The open category or account.
        var opened: String?
        /// The categories picked to look at together.
        var ticked: Set<String> = []
    }
    @Published var insights = InsightsView()

    // MARK: Saved views

    let savedViews: SavedViewStore
    /// The saved view on screen, in the Log or Insights. Its filters are the page's own while it's open.
    @Published var openViewID: UUID?
    /// How the Log and Insights were before a view was opened, to put back when it's left.
    struct Desk: Equatable {
        var logFilters = Filters()
        var insightsFilters = Filters()
        var span = Span.month
        var offset = 0
        var pickedDays: DayRange?
        var search = ""
        var searchesPeriod = false
        var insights = InsightsView()
    }
    @Published var desk: Desk?
    /// Set while the page changes and the view stays: between its list and its charts, and in going back or forward.
    var keepsView = false
    /// The open view, while everything it was narrowed to is missing.
    var brokenViewID: UUID?
    /// Asks the page on screen to open its filter panel. The page clears it.
    @Published var asksForFilters = false
    /// What each view adds up to, until something changes.
    var viewAmounts: (revision: Int, views: [SavedView], amounts: [UUID: ViewAmount])?

    /// Every tag in use, until something changes.
    private var knownTags: (revision: Int, tags: [NoteTag])?

    /// Every tag in use, the one logged last first.
    var tags: [NoteTag] {
        if let knownTags, knownTags.revision == revision { return knownTags.tags }
        let tags = NoteTags.all(in: context)
        knownTags = (revision, tags)
        return tags
    }

    // MARK: Back and forward

    /// A page and everything that decides what it shows.
    private struct Place: Equatable {
        var page = MacPage.log
        var logFilters = Filters()
        var insightsFilters = Filters()
        var span = Span.month
        var offset = 0
        var pickedDays: DayRange?
        var search = ""
        var searchesPeriod = false
        var insights = InsightsView()
        var accountKey = ""
        var openViewID: UUID?
        var desk: Desk?
    }

    @Published private var past: [Place] = []
    @Published private var future: [Place] = []
    /// Where the window was after the last change, so a page is remembered with the filters and period it had before
    /// something like "Show in Log" changed them.
    private var here = Place()

    var canGoBack: Bool { !past.isEmpty }
    var canGoForward: Bool { !future.isEmpty }

    private var place: Place {
        Place(page: page, logFilters: logFilters, insightsFilters: insightsFilters, span: span, offset: offset, pickedDays: pickedDays, search: search,
              searchesPeriod: searchesPeriod, insights: insights, accountKey: selectedAccountKey, openViewID: openViewID, desk: desk)
    }

    func goBack() {
        remember()
        guard let place = past.popLast() else { return }
        future.append(here)
        go(to: place)
    }

    func goForward() {
        remember()
        guard let place = future.popLast() else { return }
        past.append(here)
        go(to: place)
    }

    private func go(to place: Place) {
        here = place
        if logFilters != place.logFilters { logFilters = place.logFilters }
        if insightsFilters != place.insightsFilters { insightsFilters = place.insightsFilters }
        if span != place.span { span = place.span }
        if offset != place.offset { offset = place.offset }
        if pickedDays != place.pickedDays { pickedDays = place.pickedDays }
        if search != place.search { search = place.search }
        if searchesPeriod != place.searchesPeriod { searchesPeriod = place.searchesPeriod }
        if insights != place.insights { insights = place.insights }
        if selectedAccountKey != place.accountKey { selectedAccountKey = place.accountKey }
        keepsView = true
        page = place.page
        keepsView = false
        if openViewID != place.openViewID { openViewID = place.openViewID }
        if desk != place.desk { desk = place.desk }
        dropMissing()
        here = self.place
    }

    /// Lets go of an account or category that was deleted, here or on another device: a filter on it would hide
    /// everything, with nothing on screen to say why.
    private func dropMissing() {
        guard data.isStoreLoaded else { return }
        let (log, insights) = (withoutMissing(logFilters), withoutMissing(insightsFilters))
        if log != logFilters { logFilters = log }
        if insights != insightsFilters { insightsFilters = insights }
        if !selectedAccountKey.isEmpty, choice(forKey: selectedAccountKey).key != selectedAccountKey { selectedAccountKey = "" }
        checkOpenView()
    }

    /// Called after every change, on the next turn of the run loop. A change of page or view is a step to go back from.
    private func remember() {
        let now = place
        guard now != here else { return }
        if now.page != here.page || now.openViewID != here.openViewID {
            past.append(here)
            if past.count > 50 { past.removeFirst() }
            if !future.isEmpty { future = [] }
        }
        here = now
    }

    /// The account open on Accounts; empty for none.
    @Published var selectedAccountKey = ""
    /// What the person chose for the details panel and the sidebar. A narrow window hides them without changing
    /// these, so they come back when there's room again.
    @Published var showsSidebar = true
    /// In full screen the traffic lights go to the menu bar, so page headers don't leave room for them.
    @Published var isFullScreen = false
    /// The main window's width, which decides whether the sidebar and details fit.
    @Published var windowWidth: CGFloat = 1280
    /// Shown by hand while the window was too narrow for them, until it's wide again.
    @Published private var sidebarPinned = false

    /// Below these widths the details panel, then the sidebar, step aside, so the Log keeps room to read.
    static let sidebarFits: CGFloat = 800

    var sidebarVisible: Bool { showsSidebar && (windowWidth >= Self.sidebarFits || sidebarPinned) }

    /// How much of the window the page has, beside the sidebar.
    var pageWidth: CGFloat { windowWidth - (sidebarVisible ? DM.sidebarWidth + 1 : 0) }
    /// Whether the page is too narrow for every control and full-width columns.
    var isPageNarrow: Bool { pageWidth < 820 }
    /// Narrower still, as when the sidebar is opened by hand in the smallest window.
    var isPageTiny: Bool { pageWidth < 600 }

    /// At once on Insights, where it changes whether the panels fit beside the chart.
    var sidebarMotion: Animation? { page == .insights ? nil : DMMotion.open }

    func toggleSidebar() {
        if sidebarVisible {
            if windowWidth < Self.sidebarFits { sidebarPinned = false } else { showsSidebar = false }
        } else {
            showsSidebar = true
            sidebarPinned = windowWidth < Self.sidebarFits
        }
    }

    func windowResized(to width: CGFloat) {
        guard abs(width - windowWidth) >= 1 else { return }
        windowWidth = width
        if width >= Self.sidebarFits { sidebarPinned = false }
    }
    @Published var editor: EditorRequest?
    /// A transaction for the Log to open in place, from the menu bar or a right-click; the Log clears it.
    @Published var openRequest: NSManagedObjectID?
    /// A row for the Log to scroll to, such as one just added; the Log clears it.
    @Published var scrollRequest: NSManagedObjectID?
    /// Whether the Log's Upcoming is open.
    @Published var showsUpcoming = false
    /// The Log's rows, top to bottom, as last shown.
    var logOrder: [NSManagedObjectID] = []
    /// The transaction open on Insights, for the Transaction menu.
    @Published var insightsOpenID: NSManagedObjectID?
    /// Saves and closes the transaction that's open in place, on the Log or Insights. Nil when none is.
    var closeOpenRow: (() -> Void)?
    /// How many main windows are open, so File > New can open one first when there's none.
    var openMainWindows = 0
    /// Bumped whenever the store changes, so pages read fresh numbers.
    @Published private(set) var revision = 0

    let data: DataController
    private var cancellables: Set<AnyCancellable> = []

    init(data: DataController) {
        self.data = data
        savedViews = SavedViewStore(defaults: MacDemo.isRequested ? nil : dimeDefaults)
        // `-macPage insights` (or log, plan, accounts, editor) opens on that page, for screenshots.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-macPage"), index + 1 < arguments.count {
            let name = arguments[index + 1]
            if let page = MacPage(rawValue: name) {
                self.page = page
            } else if name == "goals" {
                self.page = .plan
            } else if name == "editor" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.editor = EditorRequest() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self else { return }
                // `-macSelect 3` selects the newest three instead, to show the multi-select panel, and `-macSelect 0,1,3,4`
                // selects those rows, counted from the top, to show separate runs.
                if let index = arguments.firstIndex(of: "-macSelect"), index + 1 < arguments.count {
                    let rows = transactions(in: interval()).oneLegPerTransfer()
                    let value = arguments[index + 1]
                    let picked = value.contains(",")
                        ? value.split(separator: ",").compactMap { Int($0) }.filter(rows.indices.contains)
                        : Array(0 ..< min(Int(value) ?? 1, rows.count))
                    let ids = picked.map { rows[$0].objectID }
                    select(ids.first)
                    logSelection.selected = Set(ids)
                } else if let index = arguments.firstIndex(of: "-macOpen"), index + 1 < arguments.count, let row = Int(arguments[index + 1]) {
                    // `-macOpen 1` opens the second row in place.
                    let rows = transactions(in: interval()).oneLegPerTransfer()
                    if rows.indices.contains(row) { openRequest = rows[row].objectID }
                }
            }
        }
        here = place
        savedViews.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        // A view deleted on another Mac can be the one on screen.
        savedViews.$all
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.checkOpenView() }
            .store(in: &cancellables)
        objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.remember() }
            .store(in: &cancellables)
        data.whenStoreOpened { [weak data] in
            DispatchQueue.main.async { data?.refreshExchangeRates() }
        }
        NotificationCenter.default.publisher(for: ExchangeRateStore.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.revision += 1 }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak data] _ in data?.refreshExchangeRates() }
            .store(in: &cancellables)
        // The iPhone's return-to-foreground work: retry a failed save, merge widget writes, add recurring
        // transactions that came due and roll budgets into the new period. A Mac app is rarely relaunched, so
        // this runs when Dime comes back to the front after a while, and when the Mac wakes from sleep.
        let activations = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .dropFirst()
            .throttle(for: .seconds(60), scheduler: DispatchQueue.main, latest: false)
            .map { _ in () }
        let wakes = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .map { _ in () }
        activations.merge(with: wakes)
            .sink { [weak data] in
                data?.applicationWillEnterForeground()
                if data?.isStoreLoaded == true { data?.updateBudgetDates() }
            }
            .store(in: &cancellables)
        if !MacDemo.isRequested {
            MacCurrency.follow(data: data, cancellables: &cancellables)
            PeriodStarts.start()
            savedViews.start()
        }
        if MacDemo.isRequested {
            data.whenStoreOpened {
                Task { @MainActor in MacDemo.seed(data) }
            }
        }
        NotificationCenter.default.publisher(for: .NSManagedObjectContextObjectsDidChange, object: data.container.viewContext)
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.revision += 1
                self?.dropMissing()
            }
            .store(in: &cancellables)
        // Quitting keeps what was typed in an open row, as clicking away from it does.
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in self?.closeOpenRow?() }
            .store(in: &cancellables)
        // At midnight "Today" becomes "Yesterday", and the menu bar's total for today starts again from zero.
        NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.revision += 1 }
            .store(in: &cancellables)
        if let defaults = dimeDefaults {
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
                .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
                .sink { [weak self] _ in self?.revision += 1 }
                .store(in: &cancellables)
        }
    }

    var context: NSManagedObjectContext { data.container.viewContext }
    var converter: CurrencyConverter { data.currencyConverter }
    var mainCurrency: String { converter.mainCurrency }

    var calendar: Calendar {
        var calendar = Calendar.current
        let firstWeekday = dimeDefaults?.integer(forKey: "firstWeekday") ?? 0
        if (1...7).contains(firstWeekday) {
            calendar.firstWeekday = firstWeekday
        }
        return calendar
    }

    // MARK: Periods

    func interval(_ span: Span? = nil, offset: Int? = nil, now: Date = .now) -> DateInterval {
        let span = span ?? self.span
        let offset = offset ?? self.offset
        let calendar = calendar
        switch span {
        case .custom: return (pickedDays ?? .initial(now: now, calendar: calendar)).interval(offset: offset, calendar: calendar)
        case .quarter: return Quarter.interval(containing: now, offset: offset, calendar: calendar)
        case .month:
            // Months start on the day chosen in Settings, by the iPhone's own rules.
            let day = monthStartDaySetting()
            let current = calculateStartOfMonthPeriod(earliestDate: now, startOfMonthDay: day, calendar: calendar)
            let start = monthPeriodStart(after: current, months: offset, startDay: day, calendar: calendar)
            return DateInterval(start: start, end: monthPeriodStart(after: start, startDay: day, calendar: calendar))
        case .day, .week, .year: break
        }
        let current = calendar.dateInterval(of: span.component, for: now) ?? DateInterval(start: now, duration: 1)
        let start = calendar.date(byAdding: span.component, value: offset, to: current.start) ?? current.start
        return calendar.dateInterval(of: span.component, for: start) ?? current
    }

    /// The calendar month a month period goes by: the one most of it falls in, as on the iPhone.
    func namedMonth(startingAt start: Date) -> Date {
        monthPeriodNamedMonth(start: start, calendar: calendar)
    }

    /// The first day of each of a year's twelve columns: the month periods named after its months, kept inside it.
    func yearColumnStarts(_ year: Date) -> [Date] {
        yearMonthBarStarts(year: year, calendar: calendar)
    }

    /// When a new transaction starts: now, or on the nearest day of the period being looked at when that isn't the
    /// current one, so it shows up there once it's saved.
    func dateForNew(now: Date = .now) -> Date {
        guard page == .log || page == .insights else { return now }
        let interval = self.interval()
        guard now < interval.start || now >= interval.end else { return now }
        let day = now < interval.start ? interval.start : interval.end.addingTimeInterval(-1)
        let time = calendar.dateComponents([.hour, .minute], from: now)
        return calendar.date(bySettingHour: time.hour ?? 12, minute: time.minute ?? 0, second: 0, of: day) ?? day
    }

    /// The kind of period and which one, to tell when what's shown has to be worked out again.
    struct Period: Hashable {
        let span: Span
        let offset: Int
        let pickedDays: DayRange?
    }

    var period: Period { Period(span: span, offset: offset, pickedDays: span == .custom ? pickedDays : nil) }
    /// The same for every period the arrows step through, and another once a different length or other dates are picked.
    var periodLength: Period { Period(span: span, offset: 0, pickedDays: period.pickedDays) }

    /// Whether today is in the period on screen.
    var isCurrentPeriod: Bool {
        guard span == .custom else { return offset == 0 }
        let interval = interval()
        return interval.start <= .now && .now < interval.end
    }

    /// Nothing has been logged in a period that hasn't begun.
    var canStepForward: Bool { span == .custom ? interval(offset: offset + 1).start <= .now : offset < 0 }

    /// Shows the days from one to the other.
    func show(_ days: DayRange) {
        pickedDays = days
        offset = 0
        span = .custom
    }

    /// Shows another kind of period around the same days: the current one when today is among them, and otherwise the one
    /// the last of them is in.
    func show(_ kind: Span) {
        guard kind != span else { return }
        let shown = interval()
        let day = isCurrentPeriod ? Date.now : shown.end.addingTimeInterval(-1)
        span = kind
        offset = min(offset(containing: day), 0)
    }

    /// How many periods from the current one, or from the dates picked, `date` is in.
    func offset(containing date: Date, span: Span? = nil, now: Date = .now) -> Int {
        let span = span ?? self.span
        let current = interval(span, offset: 0, now: now).start
        var offset = calendar.dateComponents([span.component], from: current, to: date).value(for: span.component) ?? 0
        if span == .quarter { offset /= 3 }
        if span == .custom { offset /= (pickedDays ?? .initial(now: now, calendar: calendar)).length(calendar) }
        // Months that start late, and part of a period, can put it one or two out.
        for _ in 0 ..< 3 where interval(span, offset: offset, now: now).start > date { offset -= 1 }
        for _ in 0 ..< 3 where interval(span, offset: offset, now: now).end <= date { offset += 1 }
        return offset
    }

    func periodLabel(_ interval: DateInterval, span: Span? = nil) -> String {
        let span = span ?? self.span
        let end = interval.end.addingTimeInterval(-1)
        switch span {
        case .week:
            let sameMonth = calendar.isDate(interval.start, equalTo: end, toGranularity: .month)
            let start = interval.start.formatted(.dateTime.month(.abbreviated).day())
            let finish = sameMonth ? end.formatted(.dateTime.day()) : end.formatted(.dateTime.month(.abbreviated).day())
            return "\(start) – \(finish)"
        case .month:
            return monthLabel(interval)
        case .year:
            return interval.start.formatted(.dateTime.year())
        case .quarter:
            return (interval.start ..< end).formatted(Date.IntervalFormatStyle().month(.abbreviated).year())
        case .day:
            return dayLabel(interval.start)
        case .custom:
            if calendar.isDate(interval.start, inSameDayAs: end) { return dayLabel(interval.start) }
            let style = Date.IntervalFormatStyle().month(.abbreviated).day()
            let isThisYear = [interval.start, end].allSatisfy { calendar.isDate($0, equalTo: .now, toGranularity: .year) }
            // The bar has no room for the years beside everything else.
            return (interval.start ..< end).formatted(isThisYear || isPageNarrow ? style : style.year())
        }
    }

    /// "Wed, Dec 30", or "Dec 30, 2025" in another year.
    private func dayLabel(_ day: Date) -> String {
        day.formatted(calendar.isDate(day, equalTo: .now, toGranularity: .year)
            ? .dateTime.weekday(.abbreviated).month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }

    /// The period in the bar, where a narrow page has room for "Dec 2026" only.
    func stepperLabel(_ interval: DateInterval) -> String {
        guard isPageNarrow, span == .month, calendar.component(.day, from: interval.start) == 1 else { return periodLabel(interval).sentenceCased }
        return interval.start.formatted(.dateTime.month(.abbreviated).year()).sentenceCased
    }

    /// Labels as wide as this kind of period gets, so the arrows stay under the pointer while stepping.
    var stepperSamples: [String] {
        switch span {
        case .day, .week, .month: return (0 ..< 12).map { stepperLabel(interval(offset: -$0)) }
        case .quarter: return (0 ..< 4).map { stepperLabel(interval(offset: -$0)) }
        case .year, .custom: return []
        }
    }

    /// "December 2026", or its days when months don't start on the 1st: "Nov 25 – Dec 24".
    private func monthLabel(_ interval: DateInterval) -> String {
        let end = interval.end.addingTimeInterval(-1)
        guard calendar.component(.day, from: interval.start) != 1 else { return interval.start.formatted(.dateTime.month(.wide).year()) }
        return "\(interval.start.formatted(.dateTime.month(.abbreviated).day())) – \(end.formatted(.dateTime.month(.abbreviated).day()))"
    }

    /// "This week", "Last month", or the period itself.
    var periodName: String {
        switch (span, offset) {
        case (.day, 0): return String(localized: "Today")
        case (.day, -1): return String(localized: "Yesterday")
        case (.week, 0): return String(localized: "This week")
        case (.week, -1): return String(localized: "Last week")
        case (.month, 0): return String(localized: "This month")
        case (.month, -1): return String(localized: "Last month")
        case (.year, 0): return String(localized: "This year")
        case (.year, -1): return String(localized: "Last year")
        default: return periodLabel(interval())
        }
    }

    // MARK: Transactions

    /// Logged transactions in `interval`, newest first. Upcoming recurring ones aren't counted until their day.
    /// `transactions(in:)` narrowed to these filters, for the Log and Insights.
    func celebrate() {
        if Celebration.isOn { celebrations += 1 }
    }

    func transactions(in interval: DateInterval, matching filters: Filters) -> [Transaction] {
        let matches = matcher(filters)
        return transactions(in: interval).filter { matches($0, $0.wrappedDate) }
    }

    func transactions(in interval: DateInterval, now: Date = .now) -> [Transaction] {
        let end = min(interval.end, now)
        guard end > interval.start else { return [] }
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "%K >= %@ AND %K < %@", #keyPath(Transaction.date), interval.start as NSDate,
                                        #keyPath(Transaction.date), end as NSDate)
        request.sortDescriptors = [NSSortDescriptor(key: #keyPath(Transaction.date), ascending: false)]
        return ((try? context.fetch(request)) ?? []).filter { !$0.isDeleted }
    }

    func transaction(with id: NSManagedObjectID?) -> Transaction? {
        guard let id, let object = try? context.existingObject(with: id) as? Transaction, !object.isDeleted else { return nil }
        return object
    }

    /// Spending and income count; transfers and balance corrections only move money between accounts.
    func counts(_ transaction: Transaction) -> Bool {
        !transaction.isTransfer && !transaction.isBalanceAdjustment
    }

    /// In the main currency, always positive.
    func value(_ transaction: Transaction) -> Double {
        abs(converter.amountInBreakdown(of: transaction.money))
    }

    func spent(_ transactions: [Transaction]) -> Double {
        transactions.filter { counts($0) && !$0.income }.reduce(0) { $0 + value($1) }
    }

    func earned(_ transactions: [Transaction]) -> Double {
        transactions.filter { counts($0) && $0.income }.reduce(0) { $0 + value($1) }
    }

    // MARK: Categories and groups

    /// One kind's categories as the iPhone's picker lists them: those in no group first, then each group's.
    func categorySections(income: Bool) -> [(group: CategoryGroup?, categories: [Category])] {
        var ungrouped: [Category] = []
        var groups: [(group: CategoryGroup?, categories: [Category])] = []
        for row in CategoryGroups.resolve(in: context, income: income).rows {
            switch row {
            case let .category(category): ungrouped.append(category)
            case let .group(group, members): groups.append((group, members))
            }
        }
        return (ungrouped.isEmpty ? [] : [(nil, ungrouped)]) + groups
    }

    /// Menu items for one kind's categories: those in no group, then each group's under its name.
    func categoryMenuEntries(income: Bool, isOn: (Category) -> Bool, pick: @escaping (Category) -> Void) -> [MenuEntry] {
        categorySections(income: income).flatMap { section -> [MenuEntry] in
            let items = section.categories.map { category in
                MenuEntry(title: category.wrappedName, emoji: category.wrappedEmoji, isOn: isOn(category)) { pick(category) }
            }
            return section.group.map { [.header($0.wrappedName)] + items } ?? items
        }
    }

    // MARK: Budgets

    /// A budget this period: what can be spent (its amount plus anything rolled over), what was spent, and what's left.
    struct BudgetFigures {
        let total: Double
        let spent: Double
        /// What rolled over, in `total` already. Nil when it doesn't roll over.
        var carry: Double?
        var left: Double { total - spent }
        var isOver: Bool { spent > total }
    }

    func figures(for budget: Budget) -> BudgetFigures {
        let carry = data.rolloverCarryIn(for: budget, category: budget.category, at: budget.startDate ?? .now)
        let total = budget.amount + (carry ?? 0)
        // The leftover already counts the carry.
        return BudgetFigures(total: total, spent: total - data.budgetLeftover(budget: budget).value, carry: carry)
    }

    /// A group's budget this period, and what each of its categories spent, largest first.
    func figures(for budget: GroupBudget, members: [Category]) -> (figures: BudgetFigures, split: [(category: Category, spent: Double)]) {
        let carry = data.rolloverCarryIn(for: budget, scope: .members(members), at: budget.startDate ?? .now)
        let total = budget.amount + (carry ?? 0)
        var spent: [NSManagedObjectID: Double] = [:]
        let transactions = data.results(for: data.fetchRequestForGroupBudgetTransactions(budget: budget, members: members))
        for transaction in transactions {
            if let category = transaction.category { spent[category.objectID, default: 0] += value(transaction) }
        }
        let split = members.map { (category: $0, spent: spent[$0.objectID] ?? 0) }.sorted { $0.spent > $1.spent }
        return (BudgetFigures(total: total, spent: transactions.total(using: data.currencyConverter).value, carry: carry), split)
    }

    func figures(for budget: MainBudget) -> BudgetFigures {
        let carry = data.rolloverCarryIn(for: budget, category: nil, at: budget.startDate ?? .now)
        let total = budget.amount + (carry ?? 0)
        return BudgetFigures(total: total, spent: total - data.budgetLeftover(overallBudget: budget).value, carry: carry)
    }

    // MARK: Accounts

    var balances: AccountBalancesSummary {
        data.accountBalancesSummary(type: 1, in: context)
    }

    var everydayChoices: [AccountChoice] {
        [.main] + data.accounts(of: .everyday).map(AccountChoice.account)
    }

    func currency(of choice: AccountChoice) -> String {
        choice.currency(mainCurrency: mainCurrency)
    }

    /// What an amount being entered is worth, as on the iPhone: "≈ $21.60" in the currency of the account it lands in
    /// when that has its own, otherwise in the main currency. Nil when it's already in that currency.
    func conversionPreview(_ amount: Double?, currencyCode: String, landingIn account: AccountChoice, on date: Date) -> String? {
        let code = currencyCode.uppercased()
        let landing = currency(of: account).uppercased()
        let target = landing == code ? mainCurrency.uppercased() : landing
        guard target != code else { return nil }
        guard let converted = converter.converting(into: target).convert(amount ?? 0, from: code, on: date) else {
            return String(localized: "No exchange rate yet")
        }
        return amount == nil ? nil : "≈ " + MoneyText.string(converted, currencyCode: target)
    }

    /// After saving something new: remembers its currency for next time, and gets its exchange rate.
    func didUseCurrency(_ code: String, wasChosen: Bool, account: AccountChoice) {
        if TransactionEditRules.recordsAsLastUsed(code, wasChosen: wasChosen, accountCurrency: currency(of: account), mainCurrency: mainCurrency) {
            CurrencyPreferences.record(code, in: dimeDefaults)
        }
        refreshRatesIfForeign(code)
    }

    func refreshRatesIfForeign(_ code: String?) {
        if !CurrencyPreferences.isSameCurrency(code, as: nil, mainCurrency: mainCurrency) { data.refreshExchangeRates() }
    }

    /// Every account, goals and debts included, so a key from a goal or debt payment never falls back to Main.
    func choice(forKey key: String) -> AccountChoice {
        if let found = everydayChoices.first(where: { $0.key == key }) { return found }
        let others = (data.accounts(of: .goal) + data.accounts(of: .debt)).map(AccountChoice.account)
        return others.first { $0.key == key } ?? .main
    }

    func accountLabel(_ transaction: Transaction) -> String {
        if transaction.isTransfer, let legs = transaction.shownTransferAccounts {
            return "\(legs.from?.name ?? "?") → \(legs.to?.name ?? "?")"
        }
        return transaction.accountName
    }

    func title(_ transaction: Transaction) -> String {
        if transaction.isTransfer, let title = transaction.transferTitle, transaction.noteWithoutTags.isEmpty {
            return title
        }
        return transaction.displayTitle
    }

    /// Selects just this one (or nothing), and moves the keyboard cursor and the Shift anchor to it.
    func select(_ id: NSManagedObjectID?) {
        logSelection.select(id)
    }

    /// The one selected transaction's id, when exactly one is selected.
    var selectedID: NSManagedObjectID? {
        selection.count == 1 ? selection.first : nil
    }

    /// The selected transactions that still exist, newest first.
    var selectedTransactions: [Transaction] {
        selection.compactMap { transaction(with: $0) }.filter { !$0.isGone }.sorted { $0.wrappedDate > $1.wrappedDate }
    }

    /// Categories every selected transaction can take: none when a transfer is selected or expenses and income
    /// are mixed, since the two have separate categories.
    func sharedCategories(for transactions: [Transaction]) -> [Category] {
        guard let first = transactions.first, !transactions.contains(where: \.isTransfer),
              transactions.allSatisfy({ $0.income == first.income }) else { return [] }
        return data.getAllCategories(income: first.income)
    }

    /// What the menu bar's Transaction menu acts on: only ever something that's selected or open on screen.
    var menuTransactions: [Transaction] {
        switch page {
        case .log: return selectedTransactions
        case .insights: return transaction(with: insightsOpenID).map { [$0] } ?? []
        case .plan, .accounts: return []
        }
    }

    /// The transactions the Log's search finds, or nil when nothing is searched for. Read once for a whole list.
    var activeSearch: ((Transaction) -> Bool)? {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return nil }
        // A group's name finds everything in its categories.
        let resolved = CategoryGroups.resolve(in: context)
        let grouped = Set(resolved.groups.filter { $0.wrappedName.localizedCaseInsensitiveContains(query) }
            .flatMap { resolved.members(of: $0) }.map(\.objectID))
        let findsTransfers = TransactionTransferSearch.matches(query)
        return { [self] in
            if findsTransfers, $0.isTransferBetweenAccounts { return true }
            return ($0.category.map { grouped.contains($0.objectID) } ?? false)
                || title($0).localizedCaseInsensitiveContains(query)
                // Its tags too, which the title leaves out.
                || $0.wrappedNote.localizedCaseInsensitiveContains(query)
                || $0.wrappedCategoryName.localizedCaseInsensitiveContains(query)
                || accountLabel($0).localizedCaseInsensitiveContains(query)
        }
    }

    /// Whether the Log lists what a search finds in every period.
    var searchesEverything: Bool { !searchesPeriod && !search.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Everything the search finds, newest first, whenever it is, narrowed to these filters. Each transfer once.
    func found(matching filters: Filters) -> [Transaction] {
        guard let search = activeSearch else { return [] }
        let matches = matcher(filters)
        return transactions(in: DateInterval(start: .distantPast, end: .distantFuture), now: .distantFuture)
            .filter { matches($0, $0.wrappedDate) }
            .oneLegPerTransfer()
            .filter(search)
    }

    /// Makes sure the Log shows this transaction, and selects it: goes to its period, and clears only the filters and
    /// search that would hide it.
    func reveal(_ transaction: Transaction, now: Date = .now) {
        guard !transaction.isGone else { return }
        // A transfer is listed by whichever leg the account filter leaves.
        let legs = [transaction, transaction.transferCounterpart].compactMap { $0 }.filter { !$0.isGone }
        let leg = legs.first { logFilters.accounts.contains($0.accountChoice.key) }
        let shown = leg ?? transaction
        for kind in Filters.Kind.allCases where logFilters.isSet(kind) {
            var alone = logFilters
            for other in Filters.Kind.allCases where other != kind { alone.clear(other) }
            if !matcher(alone)(shown, shown.wrappedDate) { logFilters.clear(kind) }
        }
        if let search = activeSearch, !search(shown) { self.search = "" }
        if searchesEverything {
            // Found whatever period it's in.
        } else if shown.wrappedDate > now {
            // Listed under Upcoming until its day, which picked dates don't have.
            search = ""
            if span == .custom { span = .month }
            offset = 0
            showsUpcoming = true
        } else {
            let interval = interval(now: now)
            if shown.wrappedDate < interval.start || shown.wrappedDate >= interval.end { offset = offset(containing: shown.wrappedDate, now: now) }
        }
        select(shown.objectID)
        scrollRequest = shown.objectID
    }

    /// After something is added or brought back by Undo: selected, and in sight if the Log is what's on screen.
    func show(_ transaction: Transaction) {
        if page == .log { reveal(transaction) } else { select(transaction.objectID) }
    }

    /// After Undo puts several back as they were: shows the first, with all of them selected.
    func show(_ transactions: [Transaction]) {
        let transactions = transactions.filter { !$0.isGone }
        guard let first = transactions.first else { return }
        show(first)
        if transactions.count > 1 { logSelection.selected = Set(transactions.map(\.objectID)) }
    }

    // MARK: Changes

    /// The main window, whichever window is in front.
    var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") ?? false }
    }

    /// Something is being filled in or confirmed over the main window. Menu commands that would replace it, or change
    /// the page under it, wait until it's done.
    var isShowingSheet: Bool { editor != nil || mainWindow?.attachedSheet != nil }

    /// Opens New Transaction, saving a row that's open first.
    func startNew(_ request: EditorRequest = EditorRequest()) {
        guard !isShowingSheet else { return NSSound.beep() }
        closeOpenRow?()
        editor = request
    }

    /// A copy logged now, or beside the original while looking at an earlier period, so it's there to see.
    func duplicate(_ transaction: Transaction, undoManager: UndoManager? = nil) {
        closeOpenRow?()
        let hasPeriod = page == .log || page == .insights
        let interval = interval()
        let isEarlier = hasPeriod && Date.now >= interval.end
        let copy = data.newTransaction(note: transaction.wrappedNote, category: transaction.category, income: transaction.income,
                                       amount: transaction.wrappedAmount, currencyCode: transaction.currencyCode, account: transaction.account,
                                       date: isEarlier ? transaction.wrappedDate : .now, repeatType: 0, repeatCoefficient: 1, delay: false)
        show(copy)
        added([copy], undoManager: undoManager, actionName: String(localized: "Duplicate"))
    }

    /// Undo for something just added (a new transaction, a transfer's legs, a duplicate) deletes it, and Redo
    /// brings it back, both under the same name in the Edit menu.
    func added(_ transactions: [Transaction], undoManager: UndoManager?, actionName: String) {
        undoManager?.registerUndo(withTarget: self) { model in
            // Deleting registers its own undo, which is Redo here.
            model.delete(transactions, undoManager: undoManager, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
    }

    /// Undo for an edit puts the transaction's values from `before` back and removes repeats the edit logged
    /// (`inserted`); Redo applies the edit again.
    /// `actionName` names the step when it isn't an edit.
    func edited(_ transaction: Transaction, before: ObjectSnapshot, inserted: [Transaction], undoManager: UndoManager?, actionName: String? = nil) {
        guard let undoManager else { return }
        let name = actionName ?? String(localized: "Edit “\(title(transaction))”")
        let after = ObjectSnapshot(transaction)
        let added = inserted.map(ObjectSnapshot.init)
        let carrier = ([transaction] + inserted).first { $0.recurringType > 0 }.map(RepeatCarrier.init)
        undoManager.registerUndo(withTarget: self) { model in
            guard !transaction.isGone else { return }
            // A later payment repeats by now: what the edit logged stays, and only the other values go back.
            if before.isRepeating, carrier?.hasMovedOn(in: model.context) == true {
                let before = before.withoutRepeat()
                before.apply(to: transaction, in: model.context)
                model.data.save()
                model.show(transaction)
                undoManager.registerUndo(withTarget: model) { model in
                    guard !transaction.isGone else { return }
                    after.withoutRepeat().apply(to: transaction, in: model.context)
                    model.data.save()
                    model.show(transaction)
                    model.edited(transaction, before: before, inserted: [], undoManager: undoManager, actionName: name)
                }
                undoManager.setActionName(name)
                return
            }
            for occurrence in inserted where !occurrence.isGone { model.data.deleteTransaction(occurrence) }
            before.apply(to: transaction, in: model.context)
            model.data.save()
            model.show(transaction)
            undoManager.registerUndo(withTarget: model) { model in
                guard !transaction.isGone else { return }
                after.apply(to: transaction, in: model.context)
                let again = added.compactMap { $0.restore(in: model.context) as? Transaction }
                model.data.save()
                model.show(transaction)
                model.edited(transaction, before: before, inserted: again, undoManager: undoManager, actionName: name)
            }
            undoManager.setActionName(name)
        }
        undoManager.setActionName(name)
    }

    /// The menu bar's Duplicate, for the one selected transaction.
    var selectedTransaction: Transaction? {
        selectedID.flatMap { transaction(with: $0) }.flatMap { $0.isGone ? nil : $0 }
    }

    func delete(_ transaction: Transaction, undoManager: UndoManager?) {
        delete([transaction], undoManager: undoManager)
    }

    /// Deletes them (and each transfer's other leg and interest) as one step, with Undo in the Edit menu to bring
    /// them all back, then the row below the deleted ones selected, so pressing Delete again carries on down the list.
    /// `actionName` names the step in the Edit menu when it isn't a delete the person asked for, such as undoing a
    /// new transaction. Those of a repeat ask first; `keepsRepeats` is the answer, for Redo.
    func delete(_ transactions: [Transaction], undoManager: UndoManager?, selectingAfter next: NSManagedObjectID? = nil,
                actionName: String? = nil, keepsRepeats: Bool? = nil) {
        closeOpenRow?()
        let transactions = transactions.filter { !$0.isGone }
        guard !transactions.isEmpty else { return }
        var keeps = keepsRepeats ?? false
        if actionName == nil, keepsRepeats == nil {
            guard let answer = asksToDelete(transactions) else { return }
            keeps = answer
        }
        var objects: [NSManagedObject] = []
        var seen = Set<NSManagedObjectID>()
        func add(_ object: NSManagedObject) {
            if seen.insert(object.objectID).inserted { objects.append(object) }
        }
        for transaction in transactions {
            add(transaction)
            if let counterpart = transaction.transferCounterpart, !counterpart.isGone { add(counterpart) }
            if transaction.isTransfer, let transferID = transaction.transferID {
                data.interestCharges(forTransfer: transferID).filter { !$0.isGone }.forEach(add)
            }
        }
        // The rows the person picked, so Undo selects them again (not the transfers' hidden other legs).
        let picked = Set(transactions.map(\.objectID))
        let snapshots = objects.map { ($0.objectID, ObjectSnapshot($0)) }
        let name = actionName ?? (transactions.count == 1 ? String(localized: "Delete “\(title(transactions[0]))”") : String(localized: "Delete \(transactions.count) Transactions"))

        if let next, !picked.contains(next) {
            select(next)
        } else if actionName == nil, !selection.isEmpty, selection.isSubset(of: picked) {
            select(page == .log ? logSelection.survivor(in: logOrder) : nil)
        } else {
            // One that wasn't selected, from its own menu: the selection stays.
            var selection = logSelection
            if selection.keep(only: Array(self.selection.subtracting(picked))) { logSelection = selection }
        }
        // The payments added to carry on the repeats of the deleted ones, which Undo takes away.
        var added: [NSManagedObjectID: RepeatCarrier] = [:]
        for transaction in transactions where !transaction.isGone {
            if keeps, data.canSplitRecurrence(of: transaction) {
                let deleted = transaction.objectID
                if let next = data.deleteKeepingRecurrence(transaction) { added[deleted] = RepeatCarrier(next) }
            } else {
                data.deleteTransaction(transaction)
            }
        }
        data.save()

        undoManager?.registerUndo(withTarget: self) { model in
            var shown: [Transaction] = []
            // One whose repeat has gone on to later payments stays, and the deleted one comes back without the repeat.
            let movedOn = Set(added.filter { $0.value.hasMovedOn(in: model.context) }.keys)
            for (deleted, carrier) in added where !movedOn.contains(deleted) {
                if let payment = carrier.current(in: model.context) { model.data.deleteTransaction(payment) }
            }
            for (deleted, snapshot) in snapshots {
                let object = (movedOn.contains(deleted) ? snapshot.withoutRepeat() : snapshot).restore(in: model.context)
                if picked.contains(deleted), let transaction = object as? Transaction { shown.append(transaction) }
            }
            model.data.save()
            if let first = shown.first { model.show(first) }
            if shown.count > 1 { model.logSelection.selected = Set(shown.map(\.objectID)) }
            // Redo deletes them again.
            undoManager?.registerUndo(withTarget: model) { $0.delete(shown, undoManager: undoManager, actionName: actionName, keepsRepeats: keeps) }
            undoManager?.setActionName(name)
        }
        undoManager?.setActionName(name)
    }

    /// Stops a transaction logging itself again, with both sides of a transfer. What's logged already stays, and Undo
    /// starts it again.
    func stopRecurring(_ transaction: Transaction, undoManager: UndoManager?, isAsked: Bool = true) {
        closeOpenRow?()
        guard !transaction.isGone, transaction.recurringType > 0 else { return }
        if isAsked {
            guard ask(String(localized: "Stop Recurring?"), RepeatNote.laterPaymentsStop,
                      [String(localized: "Stop Recurring")], isDestructive: true) == 0 else { return }
        }
        let previous = [transaction, transaction.transferCounterpart].compactMap { $0 }.filter { !$0.isGone }.map { ($0, ObjectSnapshot($0)) }
        data.stopRecurring(transaction)
        undoManager?.registerUndo(withTarget: self) { model in
            for (transaction, snapshot) in previous where !transaction.isGone { snapshot.apply(to: transaction, in: model.context) }
            model.data.save()
            model.show(transaction)
            undoManager?.registerUndo(withTarget: model) { model in
                model.stopRecurring(transaction, undoManager: undoManager, isAsked: false)
            }
            undoManager?.setActionName(String(localized: "Stop Recurring"))
        }
        undoManager?.setActionName(String(localized: "Stop Recurring"))
    }

    /// Deletes the payment after this one, from Upcoming, or stops the repeat. This one is logged already and stays.
    func deleteNextPayment(of transaction: Transaction, undoManager: UndoManager?) {
        closeOpenRow?()
        guard !transaction.isGone, transaction.recurringType > 0 else { return }
        let canKeep = data.canSplitRecurrence(of: transaction) && transaction.repeatRole(upcoming: true).hasLaterPayments
        let name = String(localized: "Delete “\(title(transaction))”")
        let buttons = (canKeep ? [String(localized: "Delete and Keep Recurring")] : []) + [String(localized: "Stop Recurring")]
        guard let answer = ask(name, canKeep ? RepeatNote.asks : RepeatNote.laterPaymentsStop, buttons, isDestructive: true) else { return }
        guard canKeep, answer == 0 else {
            stopRecurring(transaction, undoManager: undoManager, isAsked: false)
            return
        }
        let before = ObjectSnapshot(transaction)
        let added = data.skipNextPayment(of: transaction)
        data.save()
        edited(transaction, before: before, inserted: [added].compactMap { $0 }, undoManager: undoManager, actionName: name)
    }

    func setCategory(_ category: Category, of transaction: Transaction, undoManager: UndoManager? = nil) {
        setCategory(category, of: [transaction], undoManager: undoManager)
    }

    /// Gives them all this category as one step. Undo puts each one's own category back, and Redo applies it again.
    func setCategory(_ category: Category, of transactions: [Transaction], upcoming: Bool = false, undoManager: UndoManager? = nil) {
        changeAsking(transactions.filter { !$0.isTransfer && $0.category != category }, upcoming: upcoming,
                     actionName: String(localized: "Change Category"), undoManager: undoManager) { transaction, _ in
            guard !category.isGone else { return }
            transaction.category = category
        }
    }
}

// MARK: - Payments of a repeat

extension MacModel {
    /// A question with these answers and Cancel. Returns which was picked, or nil for Cancel.
    fileprivate func ask(_ title: String, _ message: String, _ answers: [String], isDestructive: Bool = false, canCancel: Bool = true) -> Int? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        for answer in answers {
            let button = alert.addButton(withTitle: answer)
            button.hasDestructiveAction = isDestructive
        }
        if canCancel {
            // Named here, so Esc works in every language.
            alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\u{1b}"
        }
        let picked = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return answers.indices.contains(picked) ? picked : nil
    }

    /// Whether a change is for the payments after these too. There's no Cancel: the change has been made already, and
    /// Undo takes it back.
    func asksToChangeLater(_ transactions: [Transaction]) -> Bool {
        askToChangeLater(transactions, canCancel: false) ?? true
    }

    private func askToChangeLater(_ transactions: [Transaction], canCancel: Bool) -> Bool? {
        ask(String(localized: "Change Later Payments Too?"), transactions.count == 1 ? RepeatNote.asks : RepeatNote.someRepeat,
            [String(localized: "Change Later Payments"), String(localized: "Keep Later Payments")], canCancel: canCancel).map { $0 == 0 }
    }

    /// Before deleting payments of a repeat: whether the repeats go on. Nil to delete nothing.
    fileprivate func asksToDelete(_ transactions: [Transaction]) -> Bool? {
        let repeating = transactions.filter { $0.recurringType > 0 }
        let stop = String(localized: "Delete and Stop Recurring")
        let keep = String(localized: "Delete and Keep Recurring")

        guard transactions.count == 1, let transaction = transactions.first else {
            guard !repeating.isEmpty else { return false }
            // A transfer can't be deleted on its own, so with one among them they all stop.
            let canKeep = repeating.allSatisfy { data.canSplitRecurrence(of: $0) }
            let title = String(localized: "Delete \(transactions.count) Transactions")
            guard let answer = ask(title, RepeatNote.someRepeat, canKeep ? [keep, stop] : [stop], isDestructive: true) else { return nil }
            return canKeep && answer == 0
        }

        let role = transaction.repeatRole()
        guard role.isPartOfRepeat else { return false }
        let canKeep = role.hasLaterPayments && data.canSplitRecurrence(of: transaction)
        let answers = canKeep ? [keep, stop] : [role.hasLaterPayments ? stop : String(localized: "Delete")]
        guard let answer = ask(String(localized: "Delete “\(title(transaction))”"), RepeatNote.deleting(role, isTransfer: transaction.isTransfer),
                               answers, isDestructive: true) else { return nil }
        return canKeep && answer == 0
    }

    /// `change`, first asking whether the later payments of those that repeat change too. In Upcoming it's the payment
    /// after each that changes, and the logged one stays.
    fileprivate func changeAsking(_ transactions: [Transaction], upcoming: Bool = false, actionName: String, undoManager: UndoManager?,
                                  _ apply: @escaping (Transaction, inout [Transaction]) -> Void) {
        closeOpenRow?()
        let repeating = transactions.filter { data.canSplitRecurrence(of: $0) && $0.repeatRole(upcoming: upcoming).hasLaterPayments }
        var changesLater = true
        if !repeating.isEmpty {
            guard let answer = askToChangeLater(transactions, canCancel: true) else { return }
            changesLater = answer
        }
        change(transactions, actionName: actionName, undoManager: undoManager) { [data] transaction, inserted in
            var target = transaction
            if upcoming {
                guard let next = data.splitRecurrence(of: transaction) else { return }
                inserted.append(next)
                target = next
            }
            if !changesLater, let next = data.splitRecurrence(of: target) { inserted.append(next) }
            apply(target, &inserted)
        }
    }
}

extension MacModel {
    /// Whether these can all move to another account. A transfer has two.
    func canMove(_ transactions: [Transaction]) -> Bool {
        !transactions.isEmpty && !transactions.contains(where: \.isTransfer)
    }

    /// Whether these can all move to another day. A transfer that repeats is changed on its own.
    func canMoveDay(_ transactions: [Transaction]) -> Bool {
        !transactions.isEmpty && !transactions.contains { $0.isTransfer && $0.recurringType > 0 }
    }

    /// Moves them all to this account, as one step.
    func setAccount(_ account: AccountChoice, of transactions: [Transaction], upcoming: Bool = false, undoManager: UndoManager?) {
        changeAsking(transactions.filter { !$0.isTransfer && $0.accountChoice.key != account.key }, upcoming: upcoming, actionName: String(localized: "Change Account"), undoManager: undoManager) { transaction, _ in
            transaction.account = account.account
        }
    }

    /// Moves them all to this day, each at the time it had, as one step. Both sides of a transfer move.
    func setDay(_ day: Date, of transactions: [Transaction], undoManager: UndoManager?) {
        let calendar = calendar
        let legs = transactions.filter(\.isTransfer).compactMap(\.transferCounterpart).filter { !transactions.contains($0) }
        let moved = (transactions + legs).filter { !calendar.isDate($0.wrappedDate, inSameDayAs: day) }
        changeAsking(moved, actionName: String(localized: "Change Date"), undoManager: undoManager) { [data] transaction, inserted in
            data.setDate(MonthGrid.date(on: day, at: transaction.wrappedDate, calendar: calendar), on: transaction)
            // As when editing one: a repeating one moved back logs what's come due since.
            if transaction.recurringType > 0 { data.updateRecurringTransaction(transaction: transaction) { inserted.append($0) } }
        }
    }

    /// Changes several at once, as one step in the Edit menu. Undo puts each one's own values back and takes away the
    /// repeats the change logged; Redo makes the change again.
    fileprivate func change(_ transactions: [Transaction], actionName: String, undoManager: UndoManager?,
                        _ apply: @escaping (Transaction, inout [Transaction]) -> Void) {
        closeOpenRow?()
        let transactions = transactions.filter { !$0.isGone }
        guard !transactions.isEmpty else { return }
        let before = transactions.map { ($0, ObjectSnapshot($0)) }
        var inserted: [Transaction] = []
        for transaction in transactions { apply(transaction, &inserted) }
        data.save()
        undoManager?.registerUndo(withTarget: self) { model in
            for repeated in inserted where !repeated.isGone { model.data.deleteTransaction(repeated) }
            for (transaction, snapshot) in before where !transaction.isGone { snapshot.apply(to: transaction, in: model.context) }
            model.data.save()
            // Not a transfer's other side, which the Log doesn't list.
            model.show(before.map { $0.0 }.oneLegPerTransfer())
            undoManager?.registerUndo(withTarget: model) { model in
                model.change(transactions, actionName: actionName, undoManager: undoManager, apply)
            }
            undoManager?.setActionName(actionName)
        }
        undoManager?.setActionName(actionName)
    }
}

/// A deleted object's attributes and to-one relationships, to put it back on Undo with the same id, so other
/// devices see the same transaction return.
struct ObjectSnapshot {
    let entity: NSEntityDescription
    var values: [String: Any]
    let relations: [String: NSManagedObjectID]

    init(_ object: NSManagedObject) {
        entity = object.entity
        var values: [String: Any] = [:]
        for name in object.entity.attributesByName.keys {
            if let value = object.value(forKey: name) { values[name] = value }
        }
        self.values = values
        var relations: [String: NSManagedObjectID] = [:]
        for (name, relationship) in object.entity.relationshipsByName where !relationship.isToMany {
            if let target = object.value(forKey: name) as? NSManagedObject { relations[name] = target.objectID }
        }
        self.relations = relations
    }

    var isRepeating: Bool { (values[#keyPath(Transaction.recurringType)] as? Int16 ?? 0) > 0 }

    /// The same transaction without its repeat, for when a later payment carries that by now.
    func withoutRepeat() -> ObjectSnapshot {
        var copy = self
        copy.values[#keyPath(Transaction.recurringType)] = Int16(0)
        copy.values[#keyPath(Transaction.recurrenceEnd)] = nil
        copy.values[#keyPath(Transaction.recurrenceDay)] = Int16(0)
        return copy
    }

    /// Puts these values back on the same object, for Undo of an edit: every attribute, including ones that were
    /// empty, and each to-one relationship whose target still exists.
    func apply(to object: NSManagedObject, in context: NSManagedObjectContext) {
        for name in object.entity.attributesByName.keys {
            // Only what changed, so Core Data and CloudKit don't see untouched fields as edits.
            let wanted = values[name] as? NSObject
            if object.value(forKey: name) as? NSObject != wanted { object.setValue(wanted, forKey: name) }
        }
        for (name, relationship) in object.entity.relationshipsByName where !relationship.isToMany {
            if let id = relations[name] {
                if let target = try? context.existingObject(with: id), !target.isDeleted { object.setValue(target, forKey: name) }
            } else {
                object.setValue(nil, forKey: name)
            }
        }
    }

    func restore(in context: NSManagedObjectContext) -> NSManagedObject {
        let object = NSEntityDescription.insertNewObject(forEntityName: entity.name ?? "Transaction", into: context)
        for (name, value) in values { object.setValue(value, forKey: name) }
        for (name, id) in relations {
            // A category or account deleted meanwhile, say on another device, is left out.
            if let target = try? context.existingObject(with: id), !target.isDeleted { object.setValue(target, forKey: name) }
        }
        return object
    }
}

/// A transfer as it is now: both sides, and the interest logged with it.
@MainActor
struct TransferState {
    private let parts: [(transaction: Transaction, snapshot: ObjectSnapshot)]

    init(_ transaction: Transaction, data: DataController) {
        parts = Self.current(transaction, data).map { ($0, ObjectSnapshot($0)) }
    }

    private static func current(_ transaction: Transaction, _ data: DataController) -> [Transaction] {
        ([transaction, transaction.transferCounterpart].compactMap { $0 } + (transaction.transferID.map(data.interestCharges(forTransfer:)) ?? []))
            .filter { !$0.isGone }
    }

    /// Puts it back like this, without saving.
    func apply(over transaction: Transaction, data: DataController) {
        let context = data.container.viewContext
        let kept = Set(parts.map { $0.transaction.objectID })
        for extra in Self.current(transaction, data) where !kept.contains(extra.objectID) { context.delete(extra) }
        for part in parts {
            if part.transaction.isGone { _ = part.snapshot.restore(in: context) } else { part.snapshot.apply(to: part.transaction, in: context) }
        }
    }
}

extension MacModel {
    /// Undo for an edit of a transfer: both sides and its interest go back to `before`, and the repeats it logged
    /// (`inserted`) go. Redo is the same the other way round.
    func editedTransfer(_ transaction: Transaction, before: TransferState, inserted: [Transaction], undoManager: UndoManager?) {
        swapOnUndo(transaction, to: before, removing: inserted, restoring: [], actionName: String(localized: "Edit “\(title(transaction))”"), undoManager)
    }

    private func swapOnUndo(_ transaction: Transaction, to state: TransferState, removing: [Transaction], restoring: [ObjectSnapshot],
                            actionName: String, _ undoManager: UndoManager?) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { model in
            guard !transaction.isGone else { return }
            let now = TransferState(transaction, data: model.data)
            let interest = Set(removing.compactMap(\.transferID)).flatMap(model.data.interestCharges(forTransfer:))
            let removed = (removing + interest).filter { !$0.isGone }.map(ObjectSnapshot.init)
            for repeated in removing where !repeated.isGone { model.data.deleteTransaction(repeated) }
            let restored = restoring.compactMap { $0.restore(in: model.context) as? Transaction }
            state.apply(over: transaction, data: model.data)
            model.data.save()
            model.show(transaction)
            model.swapOnUndo(transaction, to: now, removing: restored.filter(\.isTransfer), restoring: removed, actionName: actionName, undoManager)
        }
        undoManager.setActionName(actionName)
    }
}

/// What the transaction editor opens for.
struct EditorRequest: Identifiable {
    let id = UUID()
    var editing: NSManagedObjectID?
    var income = false
    var transfer = false
    /// The payment after `editing`, picked in Upcoming.
    var upcoming = false
    /// A new one that repeats every month to start with.
    var repeats = false
}

/// Transactions as a CSV file, through the system share menu: an icon, or a chip with its name.
struct ShareCSVButton: View {
    let fileName: String
    var isChip = false
    let transactions: () -> [Transaction]
    @State private var anchor: NSView?

    var body: some View {
        Group {
            if isChip {
                ActionChip(title: String(localized: "Export"), symbol: "square.and.arrow.up", action: share)
                    .help("Share as CSV")
            } else {
                IconButton(symbol: "square.and.arrow.up", help: String(localized: "Share as CSV"), action: share)
            }
        }
        .background(MenuAnchor(view: $anchor))
        .clickProbe("share")
    }

    private func share() {
        guard let anchor else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(ExportCSV.fileName(fileName))
        do {
            try ExportCSV.text(for: transactions()).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSSound.beep()
            return
        }
        NSSharingServicePicker(items: [url]).show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }
}

/// The main currency on a Mac. The iPhone keeps it in its own app group defaults, which a Mac doesn't share, so
/// without this a new Mac would fall back to its region's currency: amounts saved without a currency (everything
/// from before currencies existed) would read as the wrong one, and new ones would be labelled with it.
/// The Mac can't change the main currency itself; it follows the iPhone:
/// 1. iCloud key-value storage's "currency", which the iPhone writes whenever the main currency changes.
/// 2. Failing that, on a Mac that has never had one, the currency most of the synced transactions are in.
enum MacCurrency {
    static func follow(data: DataController, cancellables: inout Set<AnyCancellable>) {
        let kvs = NSUbiquitousKeyValueStore.default
        kvs.synchronize()
        adoptFromICloud()
        data.whenStoreOpened { inferIfUnset(data) }

        NotificationCenter.default.publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: kvs)
            .receive(on: DispatchQueue.main)
            .sink { _ in adoptFromICloud() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: DataController.dataIsCurrentNotification)
            .receive(on: DispatchQueue.main)
            .sink { _ in
                publishIfUnset(data)
                // A currency change cut short, say by quitting, finishes once iCloud's data is in.
                MainCurrencyChangeManager.shared.resumeIfNeeded()
            }
            .store(in: &cancellables)
        // Until one is known, look again as iCloud brings transactions in.
        NotificationCenter.default.publisher(for: .NSManagedObjectContextObjectsDidChange, object: data.container.viewContext)
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { _ in inferIfUnset(data) }
            .store(in: &cancellables)
    }

    /// For someone who started on the Mac: once iCloud's data is fully brought in and no device has put a main
    /// currency in iCloud, this Mac's goes there, so an iPhone set up later uses it instead of its region's
    /// default. Never while sync is off or paused (that Mac is local-only), and never before the import, so an
    /// existing user's transactions decide the currency rather than this Mac's region.
    static func publishIfUnset(_ data: DataController) {
        guard !MacDemo.isRequested, data.isCloudKitSyncEnabled, data.isDataCurrentWithICloud else { return }
        let kvs = NSUbiquitousKeyValueStore.default
        kvs.synchronize()
        // Key-value storage syncs apart from CloudKit, so another device's currency may only arrive now.
        adoptFromICloud()
        guard kvs.string(forKey: "currency") == nil else { return }
        inferIfUnset(data)
        let code = (dimeDefaults?.string(forKey: "currency") ?? data.currencyConverter.mainCurrency).uppercased()
        guard code.count == 3 else { return }
        kvs.set(code, forKey: "currency")
        kvs.synchronize()
        dimeDefaults?.set(code, forKey: publishedKey)
    }

    /// The currency this Mac put in iCloud, while no other device has changed it since.
    static let publishedKey = "macPublishedCurrency"

    static var isSetOnAnotherDevice: Bool {
        guard let code = NSUbiquitousKeyValueStore.default.string(forKey: "currency") else { return false }
        return code != dimeDefaults?.string(forKey: publishedKey)
    }

    /// After Settings changed the main currency through MainCurrencyChangeManager, which also writes it to iCloud:
    /// remember that this Mac put it there, so Settings keeps offering the picker here.
    static func didChange(to code: String) {
        dimeDefaults?.set(code.uppercased(), forKey: publishedKey)
    }

    /// Settings on a Mac-first setup: the person changes the currency this Mac published.
    static func change(to code: String, data: DataController) {
        dimeDefaults?.set(code, forKey: "currency")
        let kvs = NSUbiquitousKeyValueStore.default
        if kvs.string(forKey: "currency") != nil, !isSetOnAnotherDevice {
            kvs.set(code, forKey: "currency")
            kvs.synchronize()
            dimeDefaults?.set(code, forKey: publishedKey)
        } else {
            publishIfUnset(data)
        }
    }

    /// Gives a new account, goal or debt the main currency it was made in, so its amounts keep their meaning
    /// if the main currency changes later.
    static func stamp(_ account: Account, with code: String) {
        if account.currencyCode == nil { account.currencyCode = code.uppercased() }
    }

    private static func adoptFromICloud() {
        guard let code = NSUbiquitousKeyValueStore.default.string(forKey: "currency")?.uppercased(), code.count == 3,
              dimeDefaults?.string(forKey: "currency") != code else { return }
        dimeDefaults?.set(code, forKey: "currency")
    }

    private static func inferIfUnset(_ data: DataController) {
        guard dimeDefaults?.string(forKey: "currency") == nil else { return }
        let request = NSFetchRequest<NSDictionary>(entityName: "Transaction")
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = ["currencyCode"]
        request.predicate = NSPredicate(format: "currencyCode != nil")
        guard let rows = try? data.container.viewContext.fetch(request), !rows.isEmpty else { return }
        var counts: [String: Int] = [:]
        for row in rows {
            if let code = row["currencyCode"] as? String { counts[code.uppercased(), default: 0] += 1 }
        }
        if let best = counts.max(by: { $0.value < $1.value })?.key {
            dimeDefaults?.set(best, forKey: "currency")
        }
    }
}
