//
//  FilterViews.swift
//  DimeMac
//
//  Choosing filters and seeing which are on: the button in the page's bar, the panel it opens, and a row under the
//  bar with one chip for each kind that's set. The Log and Insights each keep their own.
//

import CoreData
import SwiftUI

/// The bar's filter button.
struct FilterMenu: View {
    @Binding var filters: Filters
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @State private var showsPanel = false

    var body: some View {
        IconButton(symbol: "line.3.horizontal.decrease", help: String(localized: "Filter"), isOn: showsPanel || !filters.isEmpty) { showsPanel.toggle() }
            .accessibilityValue(filters.isEmpty ? "" : model.summaries(of: filters).map(\.text).joined(separator: ", "))
            .clickProbe("filter")
            // New View and Edit Filters start here. Once the page is up, so the panel has something to open under.
            .onChange(of: model.asksForFilters, initial: true) { _, asks in
                guard asks else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    guard model.asksForFilters else { return }
                    model.asksForFilters = false
                    showsPanel = true
                }
            }
            .floatingPanel(isPresented: $showsPanel) {
                FilterPanel(filters: $filters).environmentObject(model).environmentObject(data)
            }
    }
}

/// What's on, under the page's bar: the filters from the page's margin, and what changes them at its other edge, where
/// they stay put as filters come and go. Takes no room while there's nothing on.
struct FilterRow: View {
    @Binding var filters: Filters
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    /// Opened from a filter, under the filters; or from the Filter button, under that.
    @State private var showsPanel = false
    @State private var addsFilter = false
    @DMMetric private var height = DM.controlHeight

    var body: some View {
        let isChanged = model.isViewChanged
        // Clear Filters and Save View belong to a page, and Reset and Update View to a view.
        let isPlain = model.openViewID == nil
        // The smallest window has no room for it beside the filters. New View in the sidebar does the same.
        let savesView = isPlain && !filters.isEmpty && !model.isPageTiny
        VStack(spacing: 0) {
            // Stays while its own panel is open, which would close if the row under it went.
            if !filters.isEmpty || isChanged || showsPanel || addsFilter {
                HStack(spacing: 0) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(model.summaries(of: filters)) { summary in
                                FilterChip(summary: summary, onOpen: { showsPanel = true }) { filters.clear(summary.kind) }
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    // The space before + Filter. What doesn't fit fades out in it instead of being cut off.
                    .contentMargins(.trailing, 16, for: .scrollContent)
                    .mask {
                        HStack(spacing: 0) {
                            Rectangle()
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 16)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .floatingPanel(isPresented: $showsPanel) { panel }
                    HStack(spacing: 8) {
                        // No fill until they're pointed at, so their own insets are the space between them.
                        HStack(spacing: 0) {
                            Button { addsFilter = true } label: {
                                ChipFace(title: String(localized: "Filter"), isSet: false, isActive: addsFilter) { DimeIcon("plus", size: 16) }
                            }
                            .clickProbe("addFilter")
                            .floatingPanel(isPresented: $addsFilter) { panel }
                            if isPlain, !filters.isEmpty {
                                Button { filters = Filters() } label: {
                                    ChipFace(title: String(localized: "Clear Filters"), isSet: false) { EmptyView() }
                                }
                                .accessibilityIdentifier("clearFilters")
                                .clickProbe("clearFilters")
                            }
                            if isChanged {
                                Button { model.resetView() } label: {
                                    ChipFace(title: String(localized: "Reset"), isSet: false) { EmptyView() }
                                }
                                .accessibilityIdentifier("resetView")
                                .clickProbe("resetView")
                            }
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                        if savesView { SaveViewButton() }
                        if isChanged { UpdateViewButton() }
                    }
                    .fixedSize()
                    // The last one's words, not its hover fill, end where the amounts do. A filled button's edge does.
                    .padding(.trailing, savesView || isChanged ? 0 : -ChipFace<EmptyView>.inset)
                }
                .frame(height: height)
                .padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DM.pageMargin)
    }

    private var panel: some View {
        FilterPanel(filters: $filters).environmentObject(model).environmentObject(data)
    }
}

/// One kind of filter in words.
struct FilterSummary: Identifiable {
    let kind: Filters.Kind
    let text: String
    var symbol: String?
    var emojis: [String] = []
    var id: Filters.Kind { kind }
}

private struct FilterChip: View {
    let summary: FilterSummary
    let onOpen: () -> Void
    let onClear: () -> Void
    @State private var isHovered = false
    @State private var isCrossHovered = false
    @DMMetric private var height = DM.controlHeight

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onOpen) {
                HStack(spacing: 6) {
                    if let symbol = summary.symbol { AccountSymbol(symbol: symbol) }
                    if !summary.emojis.isEmpty {
                        HStack(spacing: 2) { ForEach(summary.emojis.indices, id: \.self) { EmojiGlyph(emoji: summary.emojis[$0]) } }
                    }
                    Text(verbatim: summary.text).dmText(.body, .medium).lineLimit(1).frame(maxWidth: 200).fixedSize()
                }
                .padding(.leading, 10)
                .frame(height: height)
                .contentShape(Rectangle())
            }
            .help(summary.text)
            .clickProbe("filterChip")
            Button(action: onClear) {
                DimeIcon("xmark", size: 12)
                    .foregroundStyle(isCrossHovered ? DM.ink : DM.secondary)
                    .frame(width: height, height: height)
                    .contentShape(Rectangle())
            }
            .onHover { isCrossHovered = $0 }
            .help("Remove Filter")
            .accessibilityLabel("Remove Filter")
            .accessibilityValue(summary.text)
            .clickProbe("removeFilter")
        }
        .buttonStyle(.plain)
        .focusable(false)
        .foregroundStyle(DM.ink)
        .background(isHovered ? DM.fillHover : DM.fill, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .animation(DMMotion.hover, value: isCrossHovered)
    }
}

// MARK: - Panel

/// Every choice at once, applied as it's made: categories on the left; accounts, tags, amount and days on the right.
struct FilterPanel: View {
    @Binding var filters: Filters
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @State private var from = ""
    @State private var to = ""
    @TracksIncome private var tracksIncome

    private let columnWidth: CGFloat = 220
    private let listHeight: CGFloat = 420

    var body: some View {
        let counts = FilterCounts(filters, model: model)
        HStack(alignment: .top, spacing: 12) {
            FilterList(height: listHeight) { categories(counts) }.frame(width: columnWidth)
            VStack(alignment: .leading, spacing: 12) {
                FilterList(height: 168) {
                    heading("Account")
                    ForEach(model.everydayChoices, id: \.key) { account in
                        FilterOption(name: account.name, count: counts.accounts[account.key] ?? 0, isOn: filters.accounts.contains(account.key)) {
                            filters.toggle(account: account.key)
                        } icon: {
                            AccountSymbol(symbol: account.symbol)
                        }
                        .clickProbe("filterAccount")
                    }
                }
                // Tags are for the Log. Insights only has them from a saved view, to take them off.
                if !tags.isEmpty, model.page == .log || !filters.tags.isEmpty {
                    FilterList(height: 108) {
                        heading("Tag")
                        ForEach(tags) { tag in
                            FilterOption(name: tag.name, count: counts.tags[tag.key] ?? 0, isOn: filters.tags.contains(tag.key)) {
                                filters.toggle(tag: tag.key)
                            } icon: {
                                DimeIcon("number", size: 16).foregroundStyle(DM.tagText)
                            }
                            .clickProbe("filterTag")
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    heading("Amount")
                    HStack(spacing: 8) {
                        AmountField(text: $from, currencyCode: model.mainCurrency, placeholder: "0").accessibilityLabel("Minimum amount")
                        Text(verbatim: "–").dmText(.body).foregroundStyle(DM.secondary).accessibilityHidden(true)
                        AmountField(text: $to, currencyCode: model.mainCurrency, placeholder: String(localized: "Any")).accessibilityLabel("Maximum amount")
                    }
                    .padding(.horizontal, DM.rowInset)
                }
                VStack(alignment: .leading, spacing: 0) {
                    heading("Days")
                    days.padding(.horizontal, DM.rowInset)
                }
            }
            .frame(width: columnWidth)
        }
        .padding(DM.rowInset)
        .onAppear {
            from = filters.minimum.map { AmountInput.text(for: $0) } ?? ""
            to = filters.maximum.map { AmountInput.text(for: $0) } ?? ""
        }
        .onChange(of: from) { _, text in filters.minimum = AmountInput.parse(text) }
        .onChange(of: to) { _, text in filters.maximum = AmountInput.parse(text) }
    }

    /// Those in use, and any that's on although nothing has it any more.
    private var tags: [NoteTag] {
        let known = model.tags
        return known + filters.tags.subtracting(known.map(\.key)).sorted().map { NoteTag($0) }
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title).dmText(.detail, .medium).foregroundStyle(DM.secondary).lineLimit(1)
            .padding(.horizontal, DM.rowInset)
            .frame(height: DMFloating.headerHeight)
            .accessibilityAddTraits(.isHeader)
    }

    /// Spending first, then income, each with its ungrouped categories before its groups.
    @ViewBuilder private func categories(_ counts: FilterCounts) -> some View {
        heading("Category")
        kind(income: false, counts)
        if tracksIncome {
            heading("Income").padding(.top, 8)
            kind(income: true, counts)
        }
        FilterOption(name: Uncategorised.name, count: counts.uncategorised, isOn: filters.isUncategorisedOn) {
            filters.toggleUncategorised()
        } icon: {
            DimeIcon(Uncategorised.symbol(income: false), size: 16)
        }
        .padding(.top, 8)
    }

    @ViewBuilder private func kind(income: Bool, _ counts: FilterCounts) -> some View {
        let sections = model.categorySections(income: income)
        ForEach(sections.indices, id: \.self) { index in
            let group = sections[index].group
            let members = sections[index].categories.map(\.objectID)
            if let group {
                FilterOption(name: group.wrappedName, count: members.reduce(0) { $0 + (counts.categories[$1] ?? 0) },
                             isOn: filters.categories.contains(.group(group.objectID)),
                             isPartlyOn: members.contains { filters.categories.contains(.category($0)) }) {
                    filters.toggle(group: group.objectID, members: members)
                } icon: {
                    DimeIcon("folder.fill", size: 16)
                }
            }
            ForEach(sections[index].categories, id: \.objectID) { category in
                FilterOption(name: category.wrappedName, count: counts.categories[category.objectID] ?? 0,
                             isOn: filters.isOn(category: category.objectID, in: group?.objectID), isIndented: group != nil) {
                    filters.toggle(category: category.objectID, in: group?.objectID, members: members)
                } icon: {
                    EmojiGlyph(emoji: category.wrappedEmoji)
                }
                .clickProbe("filterCategory")
            }
        }
    }

    private var days: some View {
        let calendar = model.calendar
        let order = (0 ..< 7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        return HStack(spacing: 4) {
            ForEach(order, id: \.self) { day in
                let isOn = filters.weekdays.contains(day)
                Button { filters.toggle(weekday: day) } label: {
                    Text(verbatim: calendar.veryShortStandaloneWeekdaySymbols[day - 1]).dmText(.body, .medium)
                        .foregroundStyle(isOn ? DM.inkReversed : DM.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: DM.controlHeight)
                        .background(isOn ? DM.ink : DM.fillOnCard, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(calendar.standaloneWeekdaySymbols[day - 1])
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .clickProbe("filterDay")
            }
        }
    }
}

/// As tall as what's in it, up to `height`, then it scrolls.
private struct FilterList<Content: View>: View {
    let height: CGFloat
    @ViewBuilder let content: Content
    @State private var needed: CGFloat = 0

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(GeometryReader { proxy in
                    Color.clear.onAppear { needed = proxy.size.height }.onChange(of: proxy.size.height) { _, new in needed = new }
                })
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: needed == 0 ? height : min(needed, height))
    }
}

private struct FilterOption<Icon: View>: View {
    let name: String
    let count: Int
    let isOn: Bool
    /// Some of a group.
    var isPartlyOn = false
    var isIndented = false
    let action: () -> Void
    @ViewBuilder let icon: Icon
    @State private var isHovered = false
    @DMMetric private var height = DMFloating.rowHeight

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                tick
                icon.foregroundStyle(DM.secondary)
                Text(verbatim: name).dmText(.body, .medium).foregroundStyle(DM.ink).lineLimit(1)
                Spacer(minLength: 8)
                if count > 0 { Text(verbatim: count.formatted()).dmText(.detail).monospacedDigit().foregroundStyle(DM.secondary) }
            }
            .padding(.leading, isIndented ? 24 : 0)
            .padding(.horizontal, DM.rowInset)
            .frame(height: height)
            .background(isHovered ? DM.hoverOnCard : .clear, in: RoundedRectangle(cornerRadius: DMFloating.rowRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityValue(count.formatted())
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("filter-\(name)")
    }

    private var tick: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(isOn || isPartlyOn ? DM.ink : DM.fillHoverOnCard)
            .overlay { if isOn || isPartlyOn { DimeIcon(isOn ? "checkmark" : "minus", size: 12).foregroundStyle(DM.inkReversed) } }
            .frame(width: 16, height: 16)
    }
}

/// How many transactions of the period each choice would show, given what the other kinds are set to.
@MainActor
private struct FilterCounts {
    var accounts: [String: Int] = [:]
    var categories: [NSManagedObjectID: Int] = [:]
    var tags: [String: Int] = [:]
    var uncategorised = 0

    init(_ filters: Filters, model: MacModel) {
        let all = model.transactions(in: model.interval())
        let forAccounts = model.matcher(filters.clearing(.accounts))
        let forCategories = model.matcher(filters.clearing(.categories))
        let forTags = model.matcher(filters.clearing(.tags))
        for transaction in all {
            if forAccounts(transaction, transaction.wrappedDate) { accounts[transaction.accountChoice.key, default: 0] += 1 }
            if model.counts(transaction), forCategories(transaction, transaction.wrappedDate) {
                if let category = transaction.category { categories[category.objectID, default: 0] += 1 } else { uncategorised += 1 }
            }
            if NoteTags.mayHaveTags(transaction.wrappedNote), forTags(transaction, transaction.wrappedDate) {
                // A transfer is two records and one row.
                if transaction.isTransferBetweenAccounts, transaction.income { continue }
                for tag in transaction.tags { tags[tag.key, default: 0] += 1 }
            }
        }
    }
}

// MARK: - Model

extension MacModel {
    /// Whether a transaction passes these filters, counted on the day given. Read once for a whole list.
    func matcher(_ filters: Filters) -> (Transaction, Date) -> Bool {
        guard !filters.isEmpty else { return { _, _ in true } }
        var categories: Set<NSManagedObjectID> = []
        var uncategorised: Set<Bool> = []
        for filter in filters.categories {
            switch filter {
            case let .category(id): categories.insert(id)
            case .uncategorised: uncategorised = [true, false]
            case let .uncategorisedOnly(income): uncategorised.insert(income)
            case let .group(id):
                if let group = try? context.existingObject(with: id) as? CategoryGroup, !group.isGone {
                    categories.formUnion(group.members(in: context).map(\.objectID))
                }
            }
        }
        let calendar = calendar
        return { [self] transaction, date in
            if !filters.accounts.isEmpty, !filters.accounts.contains(transaction.accountChoice.key) { return false }
            if !filters.categories.isEmpty {
                if let category = transaction.category {
                    guard categories.contains(category.objectID) else { return false }
                } else {
                    guard counts(transaction), uncategorised.contains(transaction.income) else { return false }
                }
            }
            if !filters.tags.isEmpty, !transaction.tags.contains(where: { filters.tags.contains($0.key) }) { return false }
            if filters.isSet(.amount), !filters.includes(amount: value(transaction)) { return false }
            return filters.weekdays.isEmpty || filters.includes(weekday: calendar.component(.weekday, from: date))
        }
    }

    /// The filters that are on, in the order the row shows them.
    func summaries(of filters: Filters) -> [FilterSummary] {
        let currency = mainCurrency
        return Filters.Kind.allCases.filter { filters.isSet($0) }.map { kind in
            switch kind {
            case .accounts:
                let picked = everydayChoices.filter { filters.accounts.contains($0.key) }
                // A goal or debt, from Show in Log.
                    + filters.accounts.filter { key in !everydayChoices.contains { $0.key == key } }.sorted().map { choice(forKey: $0) }
                return FilterSummary(kind: kind, text: picked.count > 2 ? String(localized: "\(picked.count) accounts") : picked.map(\.name).formatted(.list(type: .and, width: .narrow)),
                                     symbol: picked.first?.symbol)
            case .categories:
                let picked = filters.categories.map { look(of: $0) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                return FilterSummary(kind: kind, text: picked.count > 1 ? String(localized: "\(picked.count) categories") : picked.first?.name ?? "",
                                     symbol: picked.count == 1 ? picked[0].symbol : nil, emojis: Array(picked.compactMap(\.emoji).prefix(3)))
            case .tags:
                // Spelled as they were last logged.
                let known = tags.filter { filters.tags.contains($0.key) }
                let picked = known + filters.tags.subtracting(known.map(\.key)).sorted().map { NoteTag($0) }
                return FilterSummary(kind: kind, text: picked.map(\.label).joined(separator: " "))
            case .amount:
                func money(_ amount: Double) -> String {
                    MoneyText.string(amount, currencyCode: currency, showCents: amount != amount.rounded())
                }
                let text: String
                switch filters.amounts {
                case let (from?, to?): text = "\(money(from)) – \(money(to))"
                case let (from?, nil): text = String(localized: "At least \(money(from))")
                case let (nil, to?): text = String(localized: "At most \(money(to))")
                case (nil, nil): text = ""
                }
                return FilterSummary(kind: kind, text: text)
            case .weekdays:
                let weekend = Set((1 ... 7).filter { day in
                    calendar.nextDate(after: .now, matching: DateComponents(weekday: day), matchingPolicy: .nextTime).map(calendar.isDateInWeekend) ?? false
                })
                let text: String
                if filters.weekdays == weekend {
                    text = String(localized: "Weekends")
                } else if filters.weekdays == Set(1 ... 7).subtracting(weekend) {
                    text = String(localized: "Weekdays")
                } else {
                    text = (0 ..< 7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }.filter(filters.weekdays.contains)
                        .map { calendar.shortStandaloneWeekdaySymbols[$0 - 1] }.formatted(.list(type: .and, width: .narrow))
                }
                return FilterSummary(kind: kind, text: text)
            }
        }
    }

    private func look(of filter: CategoryFilter) -> (name: String, emoji: String?, symbol: String?) {
        switch filter {
        case let .category(id):
            let category = try? context.existingObject(with: id) as? Category
            return (category?.wrappedName ?? String(localized: "Deleted category"), category?.wrappedEmoji, nil)
        case let .group(id):
            let group = try? context.existingObject(with: id) as? CategoryGroup
            return (group?.wrappedName ?? String(localized: "Deleted group"), nil, "folder.fill")
        case .uncategorised, .uncategorisedOnly:
            return (Uncategorised.name, nil, Uncategorised.symbol(income: filter == .uncategorisedOnly(income: true)))
        }
    }

    /// Lets go of an account in both pages' filters, before it's deleted.
    func dropFilter(onAccount key: String) {
        logFilters.accounts.remove(key)
        insightsFilters.accounts.remove(key)
    }

    /// These filters without accounts and categories that are gone.
    func withoutMissing(_ filters: Filters) -> Filters {
        var kept = filters
        kept.accounts = filters.accounts.filter { choice(forKey: $0).key == $0 }
        kept.categories = filters.categories.filter { filter in
            switch filter {
            case let .category(id), let .group(id): return !((try? context.existingObject(with: id))?.isGone ?? true)
            case .uncategorised, .uncategorisedOnly: return true
            }
        }
        return kept
    }
}
