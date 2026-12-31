//
//  LogFilterViews.swift
//  dime
//
//  Filtering the Log: the sheet that every filter is set in, the pill in the header that says what's on, and the
//  narrowed list with what it comes to.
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

// MARK: - The sheet

/// Every filter at once, applied as it's picked, so the total above the sheet counts along. Lines keep the kinds
/// apart; what's in each says which it is, so none of them has a heading.
struct LogFilterSheet: View {
    @Binding var filters: LogFilters
    @ObservedObject var reader: LogFilterReader
    let tracksIncome: Bool
    let firstLoggedDate: Date?
    /// The first and last day, week, month or year there is to pick.
    let dateBounds: (ChartTimeFrame) -> ClosedRange<Date>

    @Environment(\.dismiss) private var dismiss
    @Environment(\.managedObjectContext) private var moc

    @FetchRequest(sortDescriptors: []) private var categories: FetchedResults<Category>
    @FetchRequest(sortDescriptors: []) private var groups: FetchedResults<CategoryGroup>
    @FetchRequest(sortDescriptors: []) private var memberships: FetchedResults<GroupMembership>
    @FetchRequest(sortDescriptors: [SortDescriptor(\.order), SortDescriptor(\.dateCreated)]) private var accounts: FetchedResults<Account>
    @State private var tags: [NoteTag] = []

    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var currency: String = Locale.current.currencyCode ?? "USD"
    @State private var minimumText = ""
    @State private var maximumText = ""
    @State private var width: CGFloat?

    private let margin: CGFloat = 20

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    dates
                    divider
                    kinds
                    divider
                    categoryChips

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
                    amounts
                }
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboardInteractively()
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { width = proxy.size.width }
                    .onChange(of: proxy.size.width) { width = $0 }
            }
        }
        .environment(\.floatingBarWidth, width)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sheetBackground()
        .onAppear {
            tags = NoteTags.all(in: moc)
            readAmounts()
        }
        .onChange(of: filters.base) { _ in readAmounts() }
        .sideBarSheet {
            ToolbarItem(placement: .topBarLeading) {
                if !filters.isEmpty {
                    Button(action: clear) {
                        Label("Clear Filters", systemImage: Self.clearSymbol)
                    }
                }
            }
            SideBarConfirmItem(title: "Done") { dismiss() }
        }
        .modifier(LogFilterDetents())
    }

    // MARK: Header

    private static let clearSymbol = "arrow.counterclockwise"

    private var header: some View {
        HStack {
            if !filters.isEmpty {
                GlassIconButton(systemName: Self.clearSymbol, accessibilityLabel: "Clear Filters", action: clear)
                    .hiddenInSideBar()
                    .transition(.opacity)
            }

            Spacer()

            GlassIconButton(systemName: "checkmark", accessibilityLabel: "Done", foreground: .LightIcon, tint: .DarkBackground, fallback: .DarkBackground) {
                dismiss()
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
        .animation(.easeOut(duration: 0.2), value: filters.isEmpty)
        .padding(.horizontal, margin)
        .padding(.top, 20)
        .padding(.bottom, 4)
    }

    private var title: Text {
        guard !filters.isEmpty, let result = reader.result else { return Text("Filter") }
        return Text("\(result.count) transactions")
    }

    private func clear() {
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.easeOut(duration: 0.2)) { filters = LogFilters() }
    }

    private func change(_ edit: (inout LogFilters) -> Void) {
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.easeOut(duration: 0.2)) { edit(&filters) }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.Outline)
            .frame(height: 1)
            .padding(.horizontal, margin)
            .accessibilityHidden(true)
    }

    private func section<Content: View>(_ name: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, margin)
            .padding(.vertical, 16)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(name))
    }

    // MARK: Dates

    private var dates: some View {
        section("Time frame") {
            VStack(alignment: .leading, spacing: 12) {
                // Close together, so all five fit one line on a regular iPhone.
                FilterChips(spacing: 6) {
                    ForEach(ChartTimeFrame.logOptions, id: \.self) { frame in
                        FilterChip(title: NSLocalizedString(frame.rawValue, comment: "").firstCapitalized, isOn: filters.dates?.frame == frame, sidePadding: 9) {
                            pick(frame)
                        }
                    }
                }

                if let period = filters.dates?.period {
                    stepper(for: period)
                } else if filters.dates != nil {
                    CustomDateRangePicker(dates: customDates, firstLoggedDate: firstLoggedDate, isSearching: false)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func pick(_ frame: ChartTimeFrame) {
        change { filters in
            if filters.dates?.frame == frame {
                filters.show(nil)
            } else if let type = frame.periodType {
                filters.show(LogDateFilter(InsightsPeriod(type: type, start: dateBounds(frame).upperBound)))
            } else {
                filters.show(.custom(InsightsPeriod.customSelection(nil)))
            }
        }
    }

    private func stepper(for period: InsightsPeriod) -> some View {
        let bounds = dateBounds(filters.dates?.frame ?? .month)
        func shifted(by offset: Int) -> InsightsPeriod? {
            let shifted = period.shifted(by: offset)
            return offset == 0 || bounds.contains(shifted.start) ? shifted : nil
        }
        return GlassStepperCapsule(previousLabel: period.previousLabel, nextLabel: period.nextLabel) { offset in
            shifted(by: offset)?.title
        } onStep: { offset in
            guard let shifted = shifted(by: offset) else { return }
            withAnimation(.easeInOut(duration: 0.2)) { filters.show(LogDateFilter(shifted)) }
        }
        .frame(maxWidth: .infinity)
    }

    private var customDates: Binding<ClosedRange<Date>> {
        Binding {
            if case let .custom(dates) = filters.dates { return dates }
            return InsightsPeriod.customSelection(nil)
        } set: { filters.show(.custom($0)) }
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
                    change { $0.toggleUpcoming() }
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

    private var categoryChips: some View {
        section("Category") {
            FilterChips {
                ForEach([false, true], id: \.self) { income in
                    let resolved = CategoryGroups.resolve(groups: Array(groups), categories: Array(categories), memberships: Array(memberships), income: income)
                    ForEach(resolved.rows) { row in
                        switch row {
                        case let .category(category):
                            chip(for: category, in: nil, members: [])
                        case let .group(group, members):
                            chip(for: group, members: members)
                            ForEach(members, id: \.objectID) { chip(for: $0, in: group, members: members) }
                        }
                    }
                }

                FilterChip(title: Uncategorised.name, isOn: filters.base.isUncategorisedOn) {
                    change { $0.base.toggleUncategorised() }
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

    /// Goals and debts only when one is on already, from its balance.
    private var accountChoices: [AccountChoice] {
        [.main] + accounts.filter { $0.accountKind == .everyday || filters.base.accounts.contains($0.key) }.map(AccountChoice.account)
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
        }
    }

    private var amounts: some View {
        section("Amount") {
            HStack(spacing: 10) {
                AmountRangeField(text: $minimumText, placeholder: "0", label: "Minimum amount", currency: currency)
                Text(verbatim: "–")
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .accessibilityHidden(true)
                AmountRangeField(text: $maximumText, placeholder: String(localized: "Any"), label: "Maximum amount", currency: currency)
            }
            .onChange(of: minimumText) { filters.base.minimum = AmountInput.parse($0) }
            .onChange(of: maximumText) { filters.base.maximum = AmountInput.parse($0) }
        }
    }

    /// Brings the fields up to date with filters changed elsewhere, without touching what's being typed.
    private func readAmounts() {
        if AmountInput.parse(minimumText) != filters.base.minimum { minimumText = filters.base.minimum.map { AmountInput.text(for: $0) } ?? "" }
        if AmountInput.parse(maximumText) != filters.base.maximum { maximumText = filters.base.maximum.map { AmountInput.text(for: $0) } ?? "" }
    }
}

/// Half height, with the Log's total in full view above it.
private struct LogFilterDetents: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content
                .presentationDetents(SheetDetents.halfThenFull)
                .presentationDragIndicator(.visible)
                .presentationContentInteraction(.scrolls)
                // Undimmed, so the total reads clearly. On the Duo the tabs beside the sheet would stay live, so not there.
                .presentationBackgroundInteraction(VerticalBar.isActiveInKeyWindow ? .disabled : .enabled(upThrough: .medium))
        } else if #available(iOS 16.0, *) {
            content
                .presentationDetents(SheetDetents.halfThenFull)
                .presentationDragIndicator(.hidden)
        } else {
            content
        }
    }
}

private struct AmountRangeField: View {
    @Binding var text: String
    let placeholder: String
    let label: LocalizedStringKey
    let currency: String
    @FocusState private var isFocused: Bool

    var body: some View {
        let layout = CurrencyLayout.of(currency)
        HStack(spacing: 4) {
            if layout.symbolLeads { symbol(layout.symbol) }
            TextField("", text: $text, prompt: Text(verbatim: placeholder).foregroundColor(Color.SubtitleText))
                .font(.app(.body, weight: .semibold))
                .foregroundColor(Color.PrimaryText)
                .keyboardType(.decimalPad)
                .focused($isFocused)
                .accessibilityLabel(label)
            if !layout.symbolLeads { symbol(layout.symbol) }
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(Capsule().fill(FilterChipStyle.fill(isOn: false)))
        .contentShape(Capsule())
        .onTapGesture { isFocused = true }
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
    var sidePadding: CGFloat = 14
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
            .padding(.horizontal, sidePadding)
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
    init(title: String, isOn: Bool, sidePadding: CGFloat = 14, action: @escaping () -> Void) {
        self.init(title: title, isOn: isOn, sidePadding: sidePadding, action: action) { EmptyView() }
    }
}

/// Chips in lines, as many to each as fit.
private struct FilterChips<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder let content: Content

    var body: some View {
        if #available(iOS 16.0, *) {
            SentenceFlowLayout(spacing: spacing, lineSpacing: 8) { content }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) { content }
        }
    }
}

// MARK: - What's on

/// What the Log is narrowed to. Tapping it opens the filters; the cross clears them.
struct LogFilterPill: View {
    let summary: LogFilters.Summary
    let onOpen: () -> Void
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onOpen) {
                LogFilterSummaryLabel(summary: summary)
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.PrimaryText)
                    .padding(.leading, 16)
                    .frame(height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Filter"))
            .accessibilityValue(Text(verbatim: summary.spoken.joined(separator: ", ")))
            .accessibilityAddTraits(.isButton)

            Button(action: onClear) {
                Image(systemName: "xmark")
                    .font(.app(.footnote, weight: .bold))
                    .foregroundColor(Color.SubtitleText)
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear Filters")
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.trailing, 4)
        .glassCapsule()
    }
}

struct LogFilterSummaryLabel: View {
    let summary: LogFilters.Summary

    var body: some View {
        HStack(spacing: 6) {
            if !summary.emojis.isEmpty {
                Text(verbatim: summary.emojis.joined())
                    .fixedSize()
            }
            if !summary.texts.isEmpty {
                Text(verbatim: summary.text)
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
            // Upcoming has its total in its own heading.
            if showsTotal, !filters.isUpcoming {
                LogFilterTotal(result: reader.result)
            }

            Group {
                if filters.isUpcoming {
                    FutureListView(dataController: dataController, filterMode: true, limitedMode: false, filters: filters)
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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var showsIncome: Bool {
        guard let result else { return false }
        return result.filters.kinds == [.income] || result.spent.value == 0 && result.income.value > 0
    }

    var body: some View {
        if let result, result.filters.kinds != [.transfer] {
            let total = showsIncome ? result.income : result.spent
            VStack(spacing: 4) {
                Text(showsIncome ? LocalizedStringKey("Earned") : LocalizedStringKey("Spent"))
                    .font(.app(.title3, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)

                EmptyView()
                    .modifier(NumberView(number: total.value, dynamicTypeSize: dynamicTypeSize, netTotal: false, positive: true, hasCents: Int((total.value * 100).rounded()) % 100 != 0))
                    .animation(.easeOut(duration: 0.35), value: total.value)

                ConversionNote(report: total.report)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 20)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        } else if result == nil {
            Color.clear.frame(height: 150)
        }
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
