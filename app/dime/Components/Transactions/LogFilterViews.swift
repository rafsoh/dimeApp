//
//  LogFilterViews.swift
//  dime
//
//  Filtering the Log: the panel that every filter is set in, which the Log makes room for, the dates at the bottom
//  of the Log, and the narrowed list with what it comes to.
//

import CoreData
import SwiftUI

private struct LogTagKey: EnvironmentKey {
    static let defaultValue: NoteTag? = nil
}

extension EnvironmentValues {
    /// The tag a list is filtered to, which its rows then leave out, or nil.
    var logTag: NoteTag? {
        get { self[LogTagKey.self] }
        set { self[LogTagKey.self] = newValue }
    }
}

private struct SeeInInsightsKey: EnvironmentKey {
    static let defaultValue: ((LogFilters, Bool) -> Void)? = nil
}

extension EnvironmentValues {
    /// Opens Insights on the Log's filters, on spending or on income. Nil where there's no way there.
    var seeInInsights: ((LogFilters, Bool) -> Void)? {
        get { self[SeeInInsightsKey.self] }
        set { self[SeeInInsightsKey.self] = newValue }
    }
}

// MARK: - What's on

/// The Log's filters and whether their panel is open, shared by the Log and the panel beside or below it.
@MainActor
final class LogFilterModel: ObservableObject {
    enum Place { case log, insights }

    let place: Place
    @Published var filters = LogFilters()
    @Published private(set) var isOpen = false
    /// Whether the dates are only the period the Log's total was already showing, which nobody picked.
    @Published private(set) var isDateSuggested = false
    let reader = LogFilterReader()
    /// The Log's filters, for Insights to open on. Insights lets go of it once it has.
    @Published var opening: LogFilters?
    /// Whether Insights has put back the account it showed last time.
    var hasAccount = false

    init(place: Place = .log) { self.place = place }

    /// The same filters, for the dates the Log has them for.
    func open(from log: LogFilters) {
        var copy = log
        copy.show(nil)
        copy.kinds = []
        filters = copy
        hasAccount = true
        opening = log
    }

    /// Whether the Log is narrowed. The suggested dates count once there's something else to go with them.
    var isFiltering: Bool {
        guard isDateSuggested else { return !filters.isEmpty }
        var rest = filters
        rest.show(nil)
        return !rest.isEmpty
    }

    func open() {
        guard !isOpen else { return }
        withAnimation(LogFilterMotion.spring) { isOpen = true }
        suggestDates()
        // Ready before the first pick, so the total counts from here rather than starting out blank.
        if isDateSuggested {
            let suggested = self.filters
            Task { await reader.load(suggested, search: nil) }
        }
    }

    func close() {
        guard isOpen else { return }
        withAnimation(LogFilterMotion.spring) {
            isOpen = false
            dropUnusedDates()
        }
    }

    /// Lets go of everything. The dates stay the first time with `keepsDates`, when there's something else to clear:
    /// they were there before what's being cleared, and are changed in a bar of their own.
    func clear(keepsDates: Bool = false) {
        var rest = filters
        rest.show(nil)
        let kept = filters.isUpcoming ? beforeUpcoming : DatesShown(dates: filters.dates, isSuggested: isDateSuggested)
        filters = LogFilters()
        isDateSuggested = false
        beforeUpcoming = nil
        if keepsDates, !rest.isEmpty {
            filters.show(kept?.dates)
            isDateSuggested = kept?.isSuggested ?? false
            dropUnusedDates()
        } else if isOpen {
            suggestDates()
        }
    }

    func show(_ dates: LogDateFilter?) {
        filters.show(dates)
        isDateSuggested = false
    }

    /// Filters from elsewhere, such as search, whose dates were picked if they're new.
    func apply(_ filters: LogFilters) {
        if filters.dates != self.filters.dates { isDateSuggested = false }
        self.filters = filters
        beforeUpcoming = nil
        dropUnusedDates()
    }

    /// Upcoming has no dates of its own to pick, so the ones from before it come back after it.
    func toggleUpcoming() {
        if filters.isUpcoming {
            filters.toggleUpcoming()
            filters.show(beforeUpcoming?.dates)
            isDateSuggested = beforeUpcoming?.isSuggested ?? false
            beforeUpcoming = nil
        } else {
            beforeUpcoming = DatesShown(dates: filters.dates, isSuggested: isDateSuggested)
            filters.toggleUpcoming()
            isDateSuggested = false
        }
    }

    private struct DatesShown {
        let dates: LogDateFilter?
        let isSuggested: Bool
    }

    private var beforeUpcoming: DatesShown?

    /// Suggested dates are only for the panel, or to go with something else.
    private func dropUnusedDates() {
        guard !isOpen, isDateSuggested, !isFiltering else { return }
        filters = LogFilters()
        isDateSuggested = false
    }

    /// Starts from the period the Log's total is for, so opening the filters changes no number.
    func suggestDates() {
        guard place == .log, isOpen, isDateSuggested || filters.isEmpty else { return }
        let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")
        // As the total's own menu saves them, from 1. All time, the fifth, is no dates.
        let frames: [Int: ChartTimeFrame] = [1: .day, 2: .week, 3: .month, 4: .year]
        // Balances are for no period, and one account's balance only shows with no dates.
        let showsBalances = defaults?.integer(forKey: "logInsightsType") == LogInsightsView.balancesType
        guard !showsBalances, let type = frames[defaults?.object(forKey: "logInsightsTimeFrame") as? Int ?? 2]?.periodType else {
            filters.show(nil)
            isDateSuggested = false
            return
        }
        let firstDayOfMonth = defaults?.object(forKey: "firstDayOfMonth") as? Int ?? 1
        filters.show(LogDateFilter(InsightsPeriod(type: type, start: InsightsPeriod.start(containing: .now, type: type, firstDayOfMonth: firstDayOfMonth))))
        isDateSuggested = true
    }
}

enum LogFilterMotion {
    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.84)
}

#if DEBUG
/// `-measureFilters` opens and shuts the filters a few times and logs how smoothly each went: `UITEST frames` lines with
/// the frames that came late, the longest wait for one, and how long the main thread was busy.
@MainActor
final class FilterFrameMeter: NSObject {
    private static var shared: FilterFrameMeter?

    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    private var frames = 0
    private var late = 0
    private var longest: CFTimeInterval = 0

    static func run(_ model: LogFilterModel) {
        guard shared == nil, ProcessInfo.processInfo.arguments.contains("-measureFilters") else { return }
        let meter = FilterFrameMeter()
        shared = meter
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            for round in 1 ... 6 {
                await meter.measure("\(model.place) open \(round)") { model.open() }
                await meter.measure("\(model.place) close \(round)") { model.close() }
            }
            NSLog("UITEST frames done")
            shared = nil
        }
    }

    private func measure(_ name: String, _ move: () -> Void) async {
        (last, frames, late, longest) = (nil, 0, 0, 0)
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        move()
        try? await Task.sleep(nanoseconds: 700_000_000)
        let busy = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1_000_000
        link.invalidate()
        NSLog("UITEST frames %@: %d shown, %d late, longest %.0f ms, main thread busy %.0f ms", name, frames, late, longest * 1000, busy)
        try? await Task.sleep(nanoseconds: 500_000_000)
    }

    @objc private func tick(_ link: CADisplayLink) {
        frames += 1
        if let last {
            let wait = link.timestamp - last
            longest = max(longest, wait)
            late += max(0, Int((wait / max(link.duration, 0.001)).rounded()) - 1)
        }
        last = link.timestamp
    }
}
#endif

// MARK: - Two panels

/// The space between the Log and its filters.
enum LogFilterGap {
    static let size: CGFloat = 16
    static let radius: CGFloat = 30
    /// How much of the filters below the Log is kept under the bottom of the screen, to come into view when they're
    /// pulled past their height.
    static let overhang: CGFloat = 100
    /// The filters' height above the keyboard: their header and the amount.
    static let typingHeight: CGFloat = 136
    /// Black, or a dark grey where the panels are black themselves.
    static let color = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.17, alpha: 1) : .black })
}

/// A panel's outline: round where it faces the gap, and running on past the safe area everywhere else.
struct LogPanelShape: Shape {
    enum Facing { case top, bottom, leading, trailing }

    let facing: Facing
    var radius: CGFloat
    /// How far it runs on where it faces the gap, for when there's no gap.
    var overrun: CGFloat = 0
    /// What the safe area takes off the sides.
    var sides = EdgeInsets()
    /// How far up from the bottom of the screen its lower edge is, when it's `isRaised`. The page keeps its size as that
    /// moves: only its outline is drawn again at each step, which is far less work than laying the page out.
    var raise: CGFloat = 0
    var isRaised = false

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(raise, AnimatablePair(radius, overrun)) }
        set {
            raise = newValue.first
            radius = newValue.second.first
            overrun = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let far: CGFloat = 600
        let up = max(0, raise)
        let radius = isRaised ? LogFilterGap.radius * min(1, up / 90) : radius
        let overrun = isRaised ? sides.bottom - up : overrun
        let isVertical = facing == .top || facing == .bottom
        let facesRight = facing == .trailing
        let top = facing == .top ? overrun : far
        let bottom = facing == .bottom ? overrun : far
        let left = isVertical ? sides.leading : (facesRight ? far : overrun)
        let right = isVertical ? sides.trailing : (facesRight ? overrun : far)
        let frame = CGRect(x: rect.minX - left, y: rect.minY - top, width: rect.width + left + right, height: rect.height + top + bottom)

        let corners: UIRectCorner
        switch facing {
        case .top: corners = [.topLeft, .topRight]
        case .bottom: corners = [.bottomLeft, .bottomRight]
        case .leading: corners = [.topLeft, .bottomLeft]
        case .trailing: corners = [.topRight, .bottomRight]
        }
        // Side by side, the corners are the screen's own top and bottom, which `far` would leave out of sight.
        let shown = isVertical ? frame : CGRect(x: frame.minX, y: rect.minY - sides.top, width: frame.width, height: rect.height + sides.top + sides.bottom)
        let size = max(0, radius)
        return Path(UIBezierPath(roundedRect: shown, byRoundingCorners: corners, cornerRadii: CGSize(width: size, height: size)).cgPath)
    }
}

/// Moves the filters with the page's edge, by `raise` alone. `rest` is how far up they are where they're laid out.
struct LogPanelRise: GeometryEffect {
    var raise: CGFloat
    let rest: CGFloat

    var animatableData: CGFloat {
        get { raise }
        set { raise = newValue }
    }

    func effectValue(size _: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 0, y: rest - max(0, raise)))
    }
}

/// The filters below the page, left alone while they only move: dragging the gap would otherwise go through every
/// filter again at each step.
struct LogFilterPanelBelow: View, Equatable {
    let model: LogFilterModel
    let resize: AnyGesture<DragGesture.Value>

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.model === rhs.model }

    var body: some View {
        LogFilterPanel(model: model, reader: model.reader, resize: resize, overhang: LogFilterGap.overhang)
    }
}

/// The gap under the Log, with the handle that moves it.
struct LogFilterHandle: View {
    @Binding var isTall: Bool
    let onClose: () -> Void

    var body: some View {
        Capsule()
            .fill(Color.white.opacity(0.55))
            .frame(width: 40, height: 4)
            .frame(maxWidth: .infinity)
            .frame(height: LogFilterGap.size)
            .contentShape(Rectangle().inset(by: -10))
            .accessibilityElement()
            .accessibilityLabel(Text("Filter"))
            .accessibilityAdjustableAction { direction in
                withAnimation(LogFilterMotion.spring) {
                    switch direction {
                    case .increment: isTall = true
                    case .decrement:
                        if isTall { isTall = false } else { onClose() }
                    @unknown default: break
                    }
                }
            }
    }
}

// MARK: - The filters

/// Every filter at once, applied as it's picked, so the Log above counts along. Lines keep the kinds apart; what's
/// in each says which it is, so none of them has a heading. The dates are at the bottom of the Log itself.
struct LogFilterPanel: View {
    @ObservedObject var model: LogFilterModel
    @ObservedObject var reader: LogFilterReader
    /// Moves the gap from the header too, where there's one to move.
    var resize: AnyGesture<DragGesture.Value>?
    /// How much of its bottom is out of sight.
    var overhang: CGFloat = 0

    @AppStorage("incomeTracking", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var tracksIncome = true
    @Environment(\.managedObjectContext) private var moc

    @FetchRequest(sortDescriptors: []) private var categories: FetchedResults<Category>
    @FetchRequest(sortDescriptors: []) private var groups: FetchedResults<CategoryGroup>
    @FetchRequest(sortDescriptors: []) private var memberships: FetchedResults<GroupMembership>
    @FetchRequest(sortDescriptors: [SortDescriptor(\.order), SortDescriptor(\.dateCreated)]) private var accounts: FetchedResults<Account>
    @State private var tags: [NoteTag] = []

    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var currency: String = Locale.current.currencyCode ?? "USD"
    @State private var minimumText = ""
    @State private var maximumText = ""
    @State private var isKeyboardUp = false
    @FocusState private var amountField: AmountField?

    /// Below the Log there's only room above the keyboard for the amount being typed. With nothing else there, it
    /// also can't be scrolled away as the system follows the cursor.
    private var showsAmountsAlone: Bool { overhang > 0 && isKeyboardUp && amountField != nil }

    private let margin: CGFloat = 20

    var body: some View {
        let expenses = rows(income: false)
        let incomes = rows(income: true)

        ScrollViewReader { scroller in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if !showsAmountsAlone {
                        // Insights picks spending or income in its own top row, and shows only what has happened.
                        if model.place == .log {
                            kinds
                            divider
                        }

                        // Without a type picked, spending comes first and income has a part of its own.
                        if !expenses.isEmpty || incomes.isEmpty {
                            categoryChips("Expense", rows: expenses, showsUncategorised: true)
                        }

                        if !incomes.isEmpty {
                            if !expenses.isEmpty { divider }
                            categoryChips("Income", rows: incomes, showsUncategorised: expenses.isEmpty)
                        }

                        if accountChoices.count > 1 {
                            divider
                            accountChips
                        }

                        if !shownTags.isEmpty {
                            divider
                            tagChips
                        }

                        divider
                        weekdays
                        divider
                    }

                    amounts
                        .id(Self.amountsID)
                }
                .padding(.bottom, showsAmountsAlone ? 0 : 16 + overhang)
                .animation(LogFilterMotion.spring, value: showsAmountsAlone)
            }
            // Back where they were among the rest, too.
            .onChange(of: showsAmountsAlone) { _ in
                DispatchQueue.main.async { scroller.scrollTo(Self.amountsID, anchor: .top) }
            }
        }
        // Below the Log they sit on the keyboard, and move down once it has gone.
        .scrollDismissesKeyboardInteractively(atOnce: overhang > 0)
        // Chips fade out under the header as they scroll.
        .tabHeader { header }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(Color.PrimaryBackground.ignoresSafeArea())
        .onAppear {
            tags = NoteTags.all(in: moc)
            readAmounts()
        }
        .onChange(of: filters.base) { _ in readAmounts() }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in isKeyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in isKeyboardUp = false }
        .sideBarSheet {
            ToolbarItem(placement: .topBarLeading) {
                if model.isFiltering {
                    Button(action: clear) {
                        Label("Clear Filters", systemImage: Self.clearSymbol)
                    }
                }
            }
            SideBarConfirmItem(title: "Done") { model.close() }
        }
    }

    private var filters: LogFilters { model.filters }

    // MARK: Header

    private static let clearSymbol = "arrow.counterclockwise"

    private var header: some View {
        HStack {
            if model.isFiltering {
                GlassIconButton(systemName: Self.clearSymbol, accessibilityLabel: "Clear Filters", action: clear)
                    .hiddenInSideBar()
                    .transition(.opacity)
            }

            Spacer()

            GlassIconButton(systemName: "checkmark", accessibilityLabel: "Done", foreground: .LightIcon, tint: .DarkBackground, fallback: .DarkBackground) {
                model.close()
            }
            .hiddenInSideBar()
        }
        .frame(height: 44)
        .overlay {
            title
                .font(.app(.title3, weight: .semibold))
                .foregroundColor(Color.PrimaryText)
                .lineLimit(1)
                .padding(.horizontal, 56)
                .accessibilityAddTraits(.isHeader)
        }
        .animation(.easeOut(duration: 0.2), value: model.isFiltering)
        .padding(.horizontal, margin)
        .padding(.top, 12)
        .padding(.bottom, 4)
        .contentShape(Rectangle())
        .gesture(resize)
    }

    private var title: Text {
        guard model.isFiltering, let result = reader.result else { return Text("Filter") }
        return Text("\(result.count) transactions")
    }

    private func clear() {
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.easeOut(duration: 0.2)) { model.clear(keepsDates: true) }
    }

    private func change(_ edit: (inout LogFilters) -> Void) {
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.easeOut(duration: 0.2)) { edit(&model.filters) }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.Outline.opacity(0.6))
            .frame(height: 1)
            .padding(.horizontal, margin)
            .accessibilityHidden(true)
    }

    private func section<Content: View>(_ name: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 16)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(name))
    }

    // MARK: Types

    private var kinds: some View {
        section("Type") {
            FilterChips {
                ForEach(EntryKind.allCases.filter { tracksIncome || $0 != .income }, id: \.self) { kind in
                    FilterChip(title: kind.name, isOn: filters.kinds.contains(kind)) {
                        change { $0.toggle(kind) }
                    }
                }
                FilterChip(title: String(localized: "Recurring"), isOn: filters.isRecurring) {
                    change { $0.isRecurring.toggle() }
                }
                FilterChip(title: String(localized: "Upcoming"), isOn: filters.isUpcoming) {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.easeOut(duration: 0.2)) { model.toggleUpcoming() }
                }
            }
        }
    }

    // MARK: Categories

    /// Only the kind picked above, and any that's on.
    private func isListed(_ category: Category, in group: CategoryGroup?) -> Bool {
        if filters.base.isOn(category: category.objectID, in: group?.objectID) { return true }
        if category.income && !tracksIncome { return false }
        let kinds = filters.kinds.subtracting([.transfer])
        return kinds.isEmpty || kinds.contains(category.income ? .income : .expense)
    }

    /// What to list on one side, spending or income, leaving out groups and categories that aren't listed.
    private func rows(income: Bool) -> [CategoryGroups.Resolved.Row] {
        CategoryGroups.resolve(groups: Array(groups), categories: Array(categories), memberships: Array(memberships), income: income).rows.filter { row in
            switch row {
            case let .category(category): return isListed(category, in: nil)
            case let .group(group, members): return members.contains { isListed($0, in: group) }
            }
        }
    }

    private func categoryChips(_ name: LocalizedStringKey, rows: [CategoryGroups.Resolved.Row], showsUncategorised: Bool) -> some View {
        section(name) {
            FilterChips {
                ForEach(rows) { row in
                    switch row {
                    case let .category(category):
                        chip(for: category, in: nil, members: [])
                    case let .group(group, members):
                        chip(for: group, members: members)
                        ForEach(members, id: \.objectID) { chip(for: $0, in: group, members: members) }
                    }
                }

                if showsUncategorised {
                    FilterChip(title: Uncategorised.name, isOn: filters.base.isUncategorisedOn) {
                        change { $0.base.toggleUncategorised() }
                    }
                }
            }
        }
    }

    @ViewBuilder private func chip(for category: Category, in group: CategoryGroup?, members: [Category]) -> some View {
        if isListed(category, in: group) {
            FilterChip(title: category.wrappedName, isOn: filters.base.isOn(category: category.objectID, in: group?.objectID)) {
                change { $0.base.toggle(category: category.objectID, in: group?.objectID, members: members.map(\.objectID)) }
            } icon: {
                Text(category.wrappedEmoji)
            }
        }
    }

    @ViewBuilder private func chip(for group: CategoryGroup, members: [Category]) -> some View {
        if members.contains(where: { isListed($0, in: group) }) {
            FilterChip(title: group.wrappedName, isOn: filters.base.categories.contains(.group(group.objectID))) {
                change { $0.base.toggle(group: group.objectID, members: members.map(\.objectID)) }
            } icon: {
                GroupFolderIcon(tint: group.tint(members: members))
            }
        }
    }

    // MARK: Accounts and tags

    /// Goals and debts only in Insights, or when one is on already, from its balance.
    private var accountChoices: [AccountChoice] {
        [.main] + accounts.filter { model.place == .insights || $0.accountKind == .everyday || filters.base.accounts.contains($0.key) }.map(AccountChoice.account)
    }

    private var accountChips: some View {
        section("Account") {
            FilterChips {
                ForEach(accountChoices) { account in
                    let isOn = filters.base.accounts.contains(account.key)
                    FilterChip(title: account.name, isOn: isOn) {
                        change { $0.base.toggle(account: account.key) }
                    } icon: {
                        AccountIconView(symbol: account.symbol)
                            .foregroundColor(isOn ? Color.LightIcon : Color.SubtitleText)
                    }
                }
            }
        }
    }

    /// Those in use, and any that's on although nothing has it any more.
    private var shownTags: [NoteTag] {
        tags + filters.base.tags.subtracting(tags.map(\.key)).sorted().map { NoteTag($0) }
    }

    private var tagChips: some View {
        section("Tag") {
            FilterChips {
                ForEach(shownTags) { tag in
                    FilterChip(title: tag.label, isOn: filters.base.tags.contains(tag.key)) {
                        change { $0.base.toggle(tag: tag.key) }
                    }
                }
            }
        }
    }

    // MARK: Days and amounts

    private var weekdays: some View {
        let calendar = TransactionSearchQuery.appCalendar()
        return section("Days") {
            HStack(spacing: 6) {
                ForEach(LogFilters.weekdayOrder(startingOn: calendar.firstWeekday), id: \.self) { day in
                    let isOn = filters.base.weekdays.contains(day)
                    Button {
                        change { $0.base.toggle(weekday: day) }
                    } label: {
                        Text(verbatim: calendar.veryShortStandaloneWeekdaySymbols[day - 1])
                            .font(.app(.body, weight: .semibold))
                            .foregroundColor(isOn ? Color.LightIcon : Color.PrimaryText)
                            .frame(maxWidth: .infinity)
                            .frame(height: FilterChipStyle.height)
                            .background(Capsule().fill(FilterChipStyle.fill(isOn: isOn)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(BouncyButton(duration: 0.15, scale: 0.95))
                    .accessibilityLabel(Text(verbatim: calendar.standaloneWeekdaySymbols[day - 1]))
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.horizontal, margin)
        }
    }

    private static let amountsID = "amounts"

    private var amounts: some View {
        section("Amount") {
            HStack(spacing: 10) {
                AmountRangeField(text: $minimumText, placeholder: "0", label: "Minimum amount", currency: currency, field: .minimum, focus: $amountField)
                Text(verbatim: "–")
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .accessibilityHidden(true)
                AmountRangeField(text: $maximumText, placeholder: String(localized: "Any"), label: "Maximum amount", currency: currency, field: .maximum, focus: $amountField)
            }
            .padding(.horizontal, margin)
            .onChange(of: minimumText) { model.filters.base.minimum = AmountInput.parse($0) }
            .onChange(of: maximumText) { model.filters.base.maximum = AmountInput.parse($0) }
        }
    }

    /// Brings the fields up to date with filters changed elsewhere, without touching what's being typed.
    private func readAmounts() {
        if AmountInput.parse(minimumText) != filters.base.minimum { minimumText = filters.base.minimum.map { AmountInput.text(for: $0) } ?? "" }
        if AmountInput.parse(maximumText) != filters.base.maximum { maximumText = filters.base.maximum.map { AmountInput.text(for: $0) } ?? "" }
    }
}

private enum AmountField { case minimum, maximum }

private struct AmountRangeField: View {
    @Binding var text: String
    let placeholder: String
    let label: LocalizedStringKey
    let currency: String
    let field: AmountField
    let focus: FocusState<AmountField?>.Binding

    var body: some View {
        let layout = CurrencyLayout.of(currency)
        HStack(spacing: 4) {
            if layout.symbolLeads { symbol(layout.symbol) }
            TextField("", text: $text, prompt: Text(verbatim: placeholder).foregroundColor(Color.SubtitleText))
                .font(.app(.body, weight: .semibold))
                .foregroundColor(Color.PrimaryText)
                .keyboardType(.decimalPad)
                .focused(focus, equals: field)
                .accessibilityLabel(label)
            if !layout.symbolLeads { symbol(layout.symbol) }
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(Capsule().fill(FilterChipStyle.fill(isOn: false)))
        .contentShape(Capsule())
        .onTapGesture { focus.wrappedValue = field }
        .onChange(of: text) { typed in
            let clean = AmountInput.sanitized(typed)
            if clean != typed { text = clean }
        }
    }

    private func symbol(_ symbol: String) -> some View {
        Text(verbatim: symbol)
            .font(.app(.body, weight: .medium))
            .foregroundColor(Color.SubtitleText)
            .accessibilityHidden(true)
    }
}

// MARK: - Chips

enum FilterChipStyle {
    static let height: CGFloat = 40

    static func fill(isOn: Bool) -> Color {
        isOn ? Color.DarkBackground : Color.PrimaryText.opacity(0.08)
    }
}

struct FilterChip<Icon: View>: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    @ViewBuilder let icon: Icon

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                icon
                Text(verbatim: title)
                    .foregroundColor(isOn ? Color.LightIcon : Color.PrimaryText)
                    .lineLimit(1)
            }
            // One weight on and off, so picking one never moves the rest.
            .font(.app(.body, weight: .medium))
            .padding(.horizontal, 14)
            .frame(height: FilterChipStyle.height)
            .background(Capsule().fill(FilterChipStyle.fill(isOn: isOn)))
            .contentShape(Capsule())
        }
        .buttonStyle(BouncyButton(duration: 0.15, scale: 0.95))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

extension FilterChip where Icon == EmptyView {
    init(title: String, isOn: Bool, action: @escaping () -> Void) {
        self.init(title: title, isOn: isOn, action: action) { EmptyView() }
    }
}

/// Chips in lines, as many to each as fit.
private struct FilterChips<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        lines.padding(.horizontal, 20)
    }

    @ViewBuilder private var lines: some View {
        if #available(iOS 16.0, *) {
            SentenceFlowLayout(spacing: 8, lineSpacing: 8) { content }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) { content }
        }
    }
}

// MARK: - Dates

/// At the bottom of the Log while it's filtered: which dates it covers, and a stepper through them.
struct LogDateBar: View {
    @ObservedObject var model: LogFilterModel
    let firstLoggedDate: Date?
    /// The first and last day, week, month or year there is to pick.
    let dateBounds: (ChartTimeFrame) -> ClosedRange<Date>
    /// It's there all along, so it can move with the Log's bottom edge as the filters open.
    let isShown: Bool

    @State private var showMenu = false
    /// What it showed last, to leave with once the filters have let go of their dates.
    @State private var last: LogDateFilter?

    private var dates: LogDateFilter? { isShown ? model.filters.dates : last }

    var body: some View {
        Group {
            if let period = dates?.period {
                let bounds = dateBounds(frame.wrappedValue)
                DatePeriodBar(selection: frame, showMenu: $showMenu, options: ChartTimeFrame.logOptions, onAllTime: showAllTime, period: period, earliestStart: bounds.lowerBound, latestStart: bounds.upperBound) { start in
                    model.show(LogDateFilter(InsightsPeriod(type: period.type, start: start)))
                }
            } else if dates != nil {
                CustomDatePeriodBar(selection: frame, showMenu: $showMenu, options: ChartTimeFrame.logOptions, onAllTime: showAllTime, dates: customDates, firstLoggedDate: firstLoggedDate)
            } else {
                DatePeriodMenu(selection: frame, showMenu: $showMenu, options: ChartTimeFrame.logOptions, onAllTime: showAllTime, isAllTime: true)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .onAppear { last = model.filters.dates }
        .onChange(of: dates) { last = $0 }
    }

    private func showAllTime() {
        withAnimation(.easeInOut(duration: 0.2)) { model.show(nil) }
    }

    private var frame: Binding<ChartTimeFrame> {
        Binding {
            dates?.frame ?? .month
        } set: { frame in
            withAnimation(.easeInOut(duration: 0.2)) {
                if let type = frame.periodType {
                    model.show(LogDateFilter(InsightsPeriod(type: type, start: dateBounds(frame).upperBound)))
                } else {
                    model.show(.custom(InsightsPeriod.customSelection(nil)))
                }
            }
        }
    }

    private var customDates: Binding<ClosedRange<Date>> {
        Binding {
            if case let .custom(range) = dates { return range }
            return InsightsPeriod.customSelection(nil)
        } set: { model.show(.custom($0)) }
    }
}

/// The filters in the search field.
struct LogFilterSummaryLabel: View {
    let summary: LogFilters.Summary
    /// Letters to show at most. Cut here, not by the space left, which the field would halve.
    private let limit = 14

    private var text: String {
        summary.text.count > limit ? summary.text.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…" : summary.text
    }

    var body: some View {
        HStack(spacing: 6) {
            if !summary.emojis.isEmpty {
                Text(verbatim: summary.emojis.joined())
                    .fixedSize()
            }
            if !summary.texts.isEmpty {
                Text(verbatim: text)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - The narrowed Log

/// The transactions that pass, under what they come to.
struct FilteredLogView: View {
    let filters: LogFilters
    /// Narrows them further to what's searched for.
    var search: FilteredSearchView.Query?
    var showsTotal = true
    let showCents: Bool
    /// Bumped by the log on every change to the view context.
    let dataVersion: Int
    @ObservedObject var reader: LogFilterReader

    @ObservedObject private var dataController = DataController.shared
    @Environment(\.managedObjectContext) private var moc
    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var currency: String = Locale.current.currencyCode ?? "USD"
    @AppStorage("logInsightsType", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var insightsType = 1
    @FetchRequest(sortDescriptors: []) private var accounts: FetchedResults<Account>
    /// New exchange rates, a new day.
    @State private var refreshCount = 0

    private struct Key: Equatable {
        let filters: LogFilters
        let search: String?
        let dataVersion: Int
        let currency: String
        let refreshCount: Int
    }

    private var key: Key {
        Key(filters: filters, search: search?.text, dataVersion: dataVersion, currency: currency, refreshCount: refreshCount)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let balanceAccount {
                AccountBalanceTitle(account: balanceAccount, dataVersion: dataVersion, refreshCount: refreshCount)
            // Nothing to add up when nothing matches: the list says so by itself.
            } else if showsTotal, reader.result?.count != 0 {
                let headline = headline
                // Upcoming has its total in its own heading.
                if filters.isUpcoming {
                    LogFilterHeadline(headline: headline)
                        .padding(.top, 12)
                } else {
                    LogFilterTotal(result: reader.result, headline: headline)
                }
            }

            Group {
                if filters.isUpcoming {
                    FutureListView(dataController: dataController, filterMode: true, limitedMode: false, filters: filters, search: search?.predicate)
                        .padding(.top, 10)
                } else if let predicate {
                    LogPredicateList(predicate: predicate, countsTransfers: filters.onlyAccount != nil)
                }
            }
            .environment(\.logAccount, onlyAccount)
            .environment(\.logTag, filters.onlyTag)
        }
        .task(id: key) {
            // An import changes the store many times a second; let a burst be read once. A filter just picked doesn't wait.
            if reader.result?.filters == filters { try? await Task.sleep(nanoseconds: 200_000_000) }
            guard !Task.isCancelled else { return }
            await reader.load(filters, search: search?.predicate)
        }
        .onReceive(dataController.objectWillChange) { _ in refreshCount &+= 1 }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in refreshCount &+= 1 }
    }

    private var headline: LogFilters.Headline {
        filters.headline(in: moc, accounts: [.main] + accounts.map(AccountChoice.account), currency: currency, calendar: TransactionSearchQuery.appCalendar())
    }

    /// The account to show the balance of, rather than what was spent in it: with Balances picked, and nothing
    /// filtered but that account.
    private var balanceAccount: AccountChoice? {
        guard showsTotal, search == nil, insightsType == LogInsightsView.balancesType, let onlyAccount else { return nil }
        var account = LogFilters()
        account.base.accounts = [onlyAccount.key]
        return filters == account ? onlyAccount : nil
    }

    private var onlyAccount: AccountChoice? {
        guard let key = filters.onlyAccount else { return nil }
        if key == MainAccount.key { return .main }
        return accounts.first { $0.key == key }.map(AccountChoice.account)
    }

    /// Nil until the first read, for filters the store can't check by itself. After that the last list stays up
    /// until the next is ready, rather than blinking.
    private var predicate: NSPredicate? {
        guard filters.needsReading else {
            return NSCompoundPredicate(andPredicateWithSubpredicates: [filters.predicate(in: moc), search?.predicate].compactMap { $0 })
        }
        guard let ids = reader.result?.ids else { return nil }
        return NSPredicate(format: "SELF IN %@", ids.map { moc.object(with: $0) })
    }
}

/// Spent, or earned when that's all there is. Nothing for transfers alone, which are neither.
private struct LogFilterTotal: View {
    let result: LogFilterResult?
    let headline: LogFilters.Headline
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.seeInInsights) private var seeInInsights
    @AppStorage("showCents", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var showCents = true
    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var currency: String = Locale.current.currencyCode ?? "USD"
    @State private var width: CGFloat = 0

    /// Worked out from where the number is going, so its size and height change once, in one movement.
    private func scale(_ value: Double, hasCents: Bool) -> CGFloat {
        let layout = CurrencyLayout.of(currency)
        let number = value.formatted(.number.precision(.fractionLength(showCents && hasCents ? 2 : 0)))
        return NumberView.scale(toFit: layout.prefix + number + layout.suffix, in: width, fontSize: NumberView.fontSize(dynamicTypeSize))
    }

    private var showsIncome: Bool {
        guard let result else { return false }
        return result.filters.kinds == [.income] || result.spent.value == 0 && result.income.value > 0
    }

    var body: some View {
        if let result, result.filters.kinds != [.transfer] {
            let total = showsIncome ? result.income : result.spent
            let hasCents = Int((total.value * 100).rounded()) % 100 != 0
            VStack(spacing: 4) {
                LogFilterHeadline(headline: headline, word: showsIncome ? "Earned" : "Spent")

                EmptyView()
                    .modifier(NumberView(number: total.value, dynamicTypeSize: dynamicTypeSize, netTotal: false, positive: true, hasCents: hasCents, scale: scale(total.value, hasCents: hasCents)))
                    .frame(maxWidth: .infinity)
                    .background {
                        GeometryReader { proxy in
                            Color.clear
                                .onAppear { width = proxy.size.width }
                                .onChange(of: proxy.size.width) { width = $0 }
                        }
                    }
                    .animation(.easeOut(duration: 0.35), value: total.value)

                ConversionNote(report: total.report)

                if let seeInInsights, result.count > 0, result.filters.fitsInsights {
                    Button {
                        seeInInsights(result.filters, showsIncome)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chart.bar.fill")
                                .font(.app(.caption, weight: .semibold))
                            Text("See in Insights")
                                .font(.app(.subheadline, weight: .semibold))
                        }
                        .foregroundColor(Color.PrimaryText)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                        .background(Color.SettingsBackground, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(BouncyButton(duration: 0.15, scale: 0.95))
                    .padding(.top, 8)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 20)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        } else if result == nil {
            Color.clear.frame(height: 150)
        } else {
            LogFilterHeadline(headline: headline)
                .padding(.vertical, 20)
        }
    }
}

/// What the Log is narrowed to: the picked categories' own tiles, then everything in words.
private struct LogFilterHeadline: View {
    let headline: LogFilters.Headline
    /// Spent or earned, said when there are no categories to say what the total is of.
    var word: LocalizedStringKey?

    @ScaledMetric(relativeTo: .title3) private var side: CGFloat = 28

    private var text: Text? {
        let words = Text(verbatim: headline.text)
        guard headline.categories.isEmpty, let word else { return headline.text.isEmpty ? nil : words }
        return headline.text.isEmpty ? Text(word) : Text(word) + Text(verbatim: " · ") + words
    }

    var body: some View {
        if let text {
            HStack(spacing: 8) {
                if !headline.categories.isEmpty {
                    HStack(spacing: -side / 4) {
                        ForEach(headline.categories.prefix(4), id: \.id) { slice in
                            LogFilterTile(slice: slice, side: side)
                                .transition(.scale(scale: 0.5).combined(with: .opacity))
                        }
                    }
                }

                text
                    .font(.app(.title3, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
            }
            .frame(minHeight: 36)
            .frame(maxWidth: .infinity)
            .animation(LogFilterMotion.spring, value: headline)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityElement(children: .combine)
        }
    }
}

/// A category's tile, small, with an edge that keeps it apart from the one it overlaps.
private struct LogFilterTile: View {
    let slice: CategorySlice
    let side: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.3, style: .continuous)

        shape
            .fill(slice.tokenColour.opacity(0.25))
            .background(Color.PrimaryBackground, in: shape)
            .frame(width: side, height: side)
            .overlay {
                if let category = slice.category {
                    Text(verbatim: category.wrappedEmoji)
                        .font(.system(size: side * 0.5))
                } else {
                    Image(systemName: slice.group == nil ? Uncategorised.symbol(income: slice.income) : "folder.fill")
                        .font(.system(size: side * 0.42, weight: .semibold))
                        .foregroundColor(slice.tokenColour)
                }
            }
            .padding(2)
            .background(Color.PrimaryBackground, in: RoundedRectangle(cornerRadius: side * 0.3 + 2, style: .continuous))
            .padding(-2)
            .accessibilityHidden(true)
    }
}

private struct LogPredicateList: View {
    @FetchRequest<Transaction> private var transactions: FetchedResults<Transaction>
    let countsTransfers: Bool

    init(predicate: NSPredicate, countsTransfers: Bool) {
        _transactions = FetchRequest<Transaction>(sortDescriptors: [
            SortDescriptor(\.day, order: .reverse),
            SortDescriptor(\.date, order: .reverse)
        ], predicate: predicate)
        self.countsTransfers = countsTransfers
    }

    var body: some View {
        if transactions.isEmpty {
            EmptyStateView(systemImage: "line.3.horizontal.decrease", title: "Nothing matches these filters")
                .fillsScrollViewport()
        } else {
            ListView(transactions: _transactions, countsTransfers: countsTransfers)
        }
    }
}

// MARK: - Search

/// Under the search field: what's typed, as filters.
struct LogFilterSuggestionRow: View {
    let suggestions: [LogFilterSuggestion]
    let onPick: (LogFilterSuggestion) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(suggestions) { suggestion in
                    FilterChip(title: suggestion.title, isOn: false) {
                        UISelectionFeedbackGenerator().selectionChanged()
                        onPick(suggestion)
                    } icon: {
                        switch suggestion.icon {
                        case let .emoji(emoji): Text(verbatim: emoji)
                        case let .symbol(symbol): Image(systemName: symbol).foregroundColor(Color.SubtitleText)
                        case let .account(symbol): AccountIconView(symbol: symbol).foregroundColor(Color.SubtitleText)
                        case .none: EmptyView()
                        }
                    }
                }
            }
            .padding(.horizontal, 30)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}
