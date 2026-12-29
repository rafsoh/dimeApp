//
//  LogPage.swift
//  DimeMac
//
//  Transactions as a table grouped by day, with a details panel on the right. Rows are 36 pt; a selected row has
//  8 pt around its content and lines up with the header's edges.
//

import CoreData
import SwiftUI

struct LogPage: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.undoManager) private var undoManager
    @FocusState private var searchFocused: Bool
    /// In a narrow window the search is an icon until it's used.
    @State private var showsSearch = false
    @FocusState private var listFocused: Bool

    var body: some View {
        let _ = model.revision
        let interval = model.interval()
        let groupFilter = model.filteredGroup
        let all = model.filteredTransactions(in: interval).filter { model.passesCategoryFilter($0, group: groupFilter) }
        let count = all.oneLegPerTransfer().count
        let shown = filtered(all)
        let net = model.earned(all) - model.spent(all)

        VStack(spacing: 0) {
            // The open search field needs the subtitle's room in a narrow window.
            let isSearchCollapsed = model.isPageNarrow && !showsSearch && model.search.isEmpty
            let isSubtitleHidden = model.isPageTiny || (model.isPageNarrow && !isSearchCollapsed)
            PageHeader(title: "Log", subtitle: isSubtitleHidden ? "" : subtitle(count: count, net: net, withNet: true),
                       shortSubtitle: isSubtitleHidden ? "" : subtitle(count: count, net: net, withNet: false)) {
                PeriodControl()
                FilterMenu()
                // There's no room beside the list for the details in a narrow window; the View menu still has them.
                if !model.isPageNarrow || model.inspectorVisible {
                    IconButton(symbol: "sidebar.right", help: model.inspectorVisible ? "Hide Details" : "Show Details", isOn: model.inspectorVisible) {
                        model.toggleInspector()
                    }
                    .clickProbe("details")
                }
                if isSearchCollapsed {
                    IconButton(symbol: "magnifyingglass", help: "Search (⌘F)") { openSearch() }
                        .clickProbe("search")
                } else {
                    SearchField(text: $model.search, focus: $searchFocused)
                        .clickProbe("search")
                        // Return goes to the results, with the first one selected; Esc clears the search and goes back.
                        .onSubmit {
                            if let first = shown.first { model.select(first.objectID) }
                            listFocused = true
                        }
                        .onExitCommand {
                            model.search = ""
                            listFocused = true
                        }
                        .onChange(of: searchFocused) { _, isFocused in
                            if !isFocused { showsSearch = false }
                        }
                }
                NewTransactionButton()
            }
            .background {
                Button("Find") { openSearch() }.keyboardShortcut("f", modifiers: .command).hidden()
            }

            HStack(spacing: 0) {
                if all.isEmpty && (model.accountFilter != nil || model.hasCategoryFilter) {
                    EmptyState(symbol: "line.3.horizontal.decrease", title: "Nothing matches these filters",
                               message: "Nothing in \(model.periodName.lowercased()) matches the account or category you picked.") {
                        Button("Clear Filters") { model.accountFilter = nil; model.clearCategoryFilter() }.buttonStyle(PrimaryButtonStyle())
                    }
                } else if all.isEmpty && model.search.isEmpty {
                    EmptyState(symbol: "list.bullet.rectangle.portrait", title: "No transactions yet",
                               message: model.offset == 0 && model.span == .week
                                   ? "Add an expense or income with ⌘N. Everything you log on your iPhone shows up here too."
                                   : "Nothing was logged in this period.") {
                        NewTransactionButton(title: "New Transaction")
                    }
                } else if shown.isEmpty {
                    EmptyState(symbol: "magnifyingglass", title: "No results for “\(model.search)”",
                               message: "Nothing in \(model.periodName.lowercased()) matches. Try another word, or search all time.") {
                        Button("Search All Time") { model.span = .year; model.offset = 0 }.buttonStyle(PrimaryButtonStyle())
                    }
                } else {
                    VStack(spacing: 0) {
                        FirstLogTipCard(hasLogs: shown.contains { !$0.isBalanceAdjustment })
                            .padding(.horizontal, 20)
                            .padding(.bottom, 8)
                        LogTable(days: group(shown), focused: $listFocused)
                    }
                }
                if model.inspectorVisible {
                    Rectangle().fill(DM.line).frame(width: 1)
                    Group {
                        if model.selection.count > 1 {
                            SelectionSummary(transactions: model.selectedTransactions)
                        } else {
                            TransactionDetails(transaction: model.selectedID.flatMap { model.transaction(with: $0) })
                        }
                    }
                    .frame(width: DM.inspectorWidth)
                }
            }
        }
        // Rows that left the period, or were filtered or searched away, aren't acted on unseen.
        .onChange(of: shown.map(\.objectID)) { _, visible in
            var selection = model.logSelection
            if selection.keep(only: visible) { model.logSelection = selection }
        }
        .onAppear {
            // Arrow keys work as soon as the Log shows, without clicking a row first.
            DispatchQueue.main.async { if !searchFocused { listFocused = true } }
        }
    }

    private func openSearch() {
        showsSearch = true
        // Once the field is there to take the cursor.
        DispatchQueue.main.async { searchFocused = true }
    }

    private func subtitle(count: Int, net: Double, withNet: Bool) -> String {
        var parts = [model.periodName]
        if model.accountFilter != nil { parts.append(model.accountFilterName) }
        if let category = model.categoryFilterName { parts.append(category) }
        guard count > 0 else { return (parts + ["No transactions"]).joined(separator: " · ") }
        parts.append("\(count) transaction\(count == 1 ? "" : "s")")
        if withNet {
            parts.append(MoneyText.string(net, currencyCode: model.mainCurrency, sign: net < 0 ? .expense : .income))
        }
        return parts.joined(separator: " · ")
    }

    private func filtered(_ transactions: [Transaction]) -> [Transaction] {
        // A transfer has two legs, money out of one account and into another: the log shows it once, by
        // whichever leg is here (only the incoming one when filtered to the account it went into).
        let transactions = transactions.oneLegPerTransfer()
        let query = model.search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return transactions }
        return transactions.filter {
            model.title($0).localizedCaseInsensitiveContains(query)
                || $0.wrappedCategoryName.localizedCaseInsensitiveContains(query)
                || model.accountLabel($0).localizedCaseInsensitiveContains(query)
        }
    }

    private func group(_ transactions: [Transaction]) -> [LogDay] {
        let calendar = model.calendar
        var days: [LogDay] = []
        for transaction in transactions {
            let day = calendar.startOfDay(for: transaction.wrappedDate)
            if days.last?.day == day {
                days[days.count - 1].transactions.append(transaction)
            } else {
                days.append(LogDay(day: day, transactions: [transaction]))
            }
        }
        return days
    }
}

struct LogDay: Identifiable {
    let day: Date
    var transactions: [Transaction]
    var id: Date { day }
}

/// One line of the Log's list: a day's heading or a transaction.
private enum LogItem: Identifiable {
    case day(LogDay)
    case row(Transaction)

    enum ID: Hashable {
        case day(Date)
        case row(NSManagedObjectID)
    }

    var id: ID {
        switch self {
        case .day(let day): return .day(day.day)
        case .row(let transaction): return .row(transaction.objectID)
        }
    }
}

/// Column widths for the Log table. Name always keeps the most room: below
/// 680 pt the Time column goes, and below 620 pt Account goes too, the way
/// Finder drops columns rather than squeezing names.
struct LogColumns: Equatable {
    var showsAccount = true
    var showsTime = true
    let category: CGFloat = 130
    let account: CGFloat = 120
    let time: CGFloat = 84
    let amount: CGFloat = 104

    init(width: CGFloat) {
        showsTime = width >= 680
        showsAccount = width >= 620
    }
}

/// The Log's transactions, driven by mouse or keyboard the way Finder and Things lists are:
/// - click selects one, ⌘-click adds or removes one, Shift-click selects a run;
/// - ↑ and ↓ move (Shift extends, ⌥ or ⌘ jumps to the first or last), Page Up and Page Down move by a screen;
/// - Return edits, Space shows or hides the details, Delete deletes, Esc deselects, ⌘A selects all.
private struct LogTable: View {
    let days: [LogDay]
    var focused: FocusState<Bool>.Binding
    @EnvironmentObject private var model: MacModel
    @Environment(\.undoManager) private var undoManager

    /// The selectable rows, top to bottom.
    private var order: [NSManagedObjectID] {
        days.flatMap { $0.transactions.map(\.objectID) }
    }

    private var items: [LogItem] {
        days.flatMap { day in [LogItem.day(day)] + day.transactions.map(LogItem.row) }
    }

    var body: some View {
        GeometryReader { proxy in
            table(LogColumns(width: proxy.size.width - 56))
        }
    }

    private func table(_ columns: LogColumns) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Name").frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
                Text("Category").frame(width: columns.category, alignment: .leading)
                if columns.showsAccount { Text("Account").frame(width: columns.account, alignment: .leading) }
                if columns.showsTime { Text("Time").frame(width: columns.time, alignment: .leading) }
                Text("Amount").frame(width: columns.amount, alignment: .trailing)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(DM.secondary)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .overlay(alignment: .bottom) { Rectangle().fill(DM.line).frame(height: 1) }
            .padding(.horizontal, 20)
            .accessibilityHidden(true)

            let joins = selectionJoins()
            ScrollViewReader { scroller in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            switch item {
                            case .day(let day):
                                dayHeader(day)
                            case .row(let transaction):
                                let id = transaction.objectID
                                LogRow(transaction: transaction, isSelected: model.selection.contains(id),
                                       joinsAbove: joins[id]?.above ?? false, joinsBelow: joins[id]?.below ?? false,
                                       columns: columns, actOn: rowsToActOn(transaction)) {
                                    click(transaction.objectID)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                }
                // The list takes keyboard focus like a native table, without the system's blue ring: the selected
                // rows already show where it is.
                .focusable()
                .focused(focused)
                .focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow, .pageUp, .pageDown, .home, .end]) { press in
                    handle(press, scroller: scroller)
                }
                .onKeyPress(.return) {
                    guard let transaction = model.selectedTransaction, !transaction.isTransfer else { return .ignored }
                    afterKeyPress { model.editor = EditorRequest(editing: transaction.objectID) }
                    return .handled
                }
                .onKeyPress(.space) {
                    afterKeyPress { withAnimation(.easeOut(duration: 0.15)) { model.toggleInspector() } }
                    return .handled
                }
                .onKeyPress(.escape) {
                    guard !model.selection.isEmpty else { return .ignored }
                    model.changeSelectionFromKey { $0.select(nil) }
                    return .handled
                }
                .onDeleteCommand(perform: deleteSelection)
                .onCommand(#selector(NSResponder.selectAll(_:))) {
                    model.logSelection.selectAll(order)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Transactions")
            }
        }
    }

    /// For each selected row, whether the rows just above and below it in the same day are selected too, so a run
    /// of selected rows reads as one block, the way Finder draws it. Day headings break the run.
    private func selectionJoins() -> [NSManagedObjectID: (above: Bool, below: Bool)] {
        let selection = model.selection
        guard selection.count > 1 else { return [:] }
        var joins: [NSManagedObjectID: (above: Bool, below: Bool)] = [:]
        for day in days {
            let ids = day.transactions.map(\.objectID)
            for (index, id) in ids.enumerated() where selection.contains(id) {
                joins[id] = (index > 0 && selection.contains(ids[index - 1]),
                             index + 1 < ids.count && selection.contains(ids[index + 1]))
            }
        }
        return joins
    }

    /// A row's context menu acts on the whole selection when the row is part of it, and on just that row otherwise.
    private func rowsToActOn(_ transaction: Transaction) -> () -> [Transaction] {
        { model.selection.contains(transaction.objectID) ? model.selectedTransactions : [transaction] }
    }

    private func click(_ id: NSManagedObjectID) {
        focused.wrappedValue = true
        let flags = NSEvent.modifierFlags
        model.logSelection.click(id, in: order, command: flags.contains(.command), shift: flags.contains(.shift))
    }

    private func handle(_ press: KeyPress, scroller: ScrollViewProxy) -> KeyPress.Result {
        let jumps = press.modifiers.contains(.option) || press.modifiers.contains(.command)
        let screen = 12
        let move: ListSelection<NSManagedObjectID>.Move
        switch press.key {
        case .home: move = .first
        case .end: move = .last
        case .upArrow: move = jumps ? .first : .up
        case .downArrow: move = jumps ? .last : .down
        case .pageUp: move = .pageUp(screen)
        case .pageDown: move = .pageDown(screen)
        default: return .ignored
        }
        guard !order.isEmpty else { return .ignored }
        var landed: NSManagedObjectID?
        let extend = press.modifiers.contains(.shift)
        model.changeSelectionFromKey { landed = $0.move(move, in: order, extend: extend) }
        // Keeps the row it lands on in view, scrolling no more than it takes.
        if let landed { afterKeyPress { scroller.scrollTo(LogItem.ID.row(landed)) } }
        return .handled
    }

    /// SwiftUI calls key handlers while it updates views, where changing the model is a runtime warning (and can be
    /// lost), so the change waits for the next turn of the run loop; the key is still reported handled right away.
    private func afterKeyPress(_ change: @escaping () -> Void) {
        DispatchQueue.main.async(execute: change)
    }

    /// Deletes the selected rows, then selects the row that followed them, so Delete can be pressed again.
    private func deleteSelection() {
        let selected = model.selectedTransactions
        guard !selected.isEmpty else { return }
        model.delete(selected, undoManager: undoManager, selectingAfter: model.logSelection.survivor(in: order))
    }

    private func dayHeader(_ day: LogDay) -> some View {
        let net = model.earned(day.transactions) - model.spent(day.transactions)
        return HStack {
            Text(dayTitle(day.day)).font(.system(size: 13, weight: .semibold))
            Spacer()
            MoneyText(amount: net, currencyCode: model.mainCurrency, sign: net < 0 ? .expense : .none, size: 12, colour: DM.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .frame(height: 48, alignment: .bottom)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = model.calendar
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

private struct LogRow: View {
    @ObservedObject var transaction: Transaction
    let isSelected: Bool
    /// Whether the selected row above or below is selected too: the corners between them are square.
    var joinsAbove = false
    var joinsBelow = false
    let columns: LogColumns
    /// What the context menu acts on, read when it opens.
    let actOn: () -> [Transaction]
    let onClick: () -> Void
    @EnvironmentObject private var model: MacModel
    @Environment(\.undoManager) private var undoManager
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 10) {
                if transaction.isTransfer || transaction.category == nil {
                    SymbolTile(symbol: transaction.isTransfer ? "arrow.left.arrow.right" : "plusminus")
                } else {
                    EmojiTile(emoji: transaction.category?.wrappedEmoji ?? "", colour: transaction.wrappedColour)
                }
                Text(model.title(transaction))
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                if transaction.recurringType > 0 {
                    DimeIcon("repeat", size: 12).foregroundStyle(DM.tertiary)
                }
            }
            .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            Text(transaction.isTransfer ? "Transfer" : transaction.wrappedCategoryName)
                .frame(width: columns.category, alignment: .leading)
                .foregroundStyle(DM.secondary)
                // A long name is cut off to fit the column; the whole one shows on hover.
                .help(transaction.isTransfer ? "" : transaction.wrappedCategoryName)
            if columns.showsAccount {
                Text(model.accountLabel(transaction))
                    .frame(width: columns.account, alignment: .leading)
                    .foregroundStyle(DM.secondary)
            }
            if columns.showsTime {
                Text(transaction.wrappedDate.formatted(date: .omitted, time: .shortened))
                    .frame(width: columns.time, alignment: .leading)
                    .foregroundStyle(DM.secondary)
            }
            // An amount is never cut off: a long one shrinks a little instead.
            MoneyText(amount: transaction.wrappedAmount, currencyCode: transaction.currencyCode ?? model.mainCurrency,
                      sign: transaction.income || transaction.isTransfer ? .none : .expense)
                .minimumScaleFactor(0.7)
                .frame(width: columns.amount, alignment: .trailing)
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(isSelected ? DM.selection : (isHovering ? DM.hover : .clear), in: UnevenRoundedRectangle(
            topLeadingRadius: isSelected && joinsAbove ? 0 : 6, bottomLeadingRadius: isSelected && joinsBelow ? 0 : 6,
            bottomTrailingRadius: isSelected && joinsBelow ? 0 : 6, topTrailingRadius: isSelected && joinsAbove ? 0 : 6,
            style: .continuous))
        // A quick crossfade as rows join or leave a run, so the block grows and shrinks smoothly.
        .animation(.easeOut(duration: 0.12), value: isSelected)
        .animation(.easeOut(duration: 0.12), value: joinsAbove)
        .animation(.easeOut(duration: 0.12), value: joinsBelow)
        .contentShape(Rectangle())
        .onHover { hovering in withAnimation(.easeOut(duration: 0.12)) { isHovering = hovering } }
        .onTapGesture(count: 2) {
            if !transaction.isTransfer { model.editor = EditorRequest(editing: transaction.objectID) }
        }
        .simultaneousGesture(TapGesture().onEnded(onClick))
        .contextMenu { TransactionMenu(transactions: actOn()) }
        // One VoiceOver stop per row, read as a sentence, with the row's actions in the Actions rotor.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { onClick() }
        .accessibilityAction(named: "Edit") {
            if !transaction.isTransfer { model.editor = EditorRequest(editing: transaction.objectID) }
        }
        .accessibilityAction(named: "Delete") { model.delete(transaction, undoManager: undoManager) }
    }

    private var accessibilityText: String {
        let amount = MoneyText.string(transaction.wrappedAmount, currencyCode: transaction.currencyCode ?? model.mainCurrency,
                                      sign: transaction.income || transaction.isTransfer ? .none : .expense)
        let kind = transaction.isTransfer ? "Transfer" : (transaction.income ? "Income" : transaction.wrappedCategoryName)
        let time = transaction.wrappedDate.formatted(date: .omitted, time: .shortened)
        return [model.title(transaction), amount, kind, model.accountLabel(transaction), time].joined(separator: ", ")
    }
}

/// The actions for one transaction or several, shared by a row's context menu and the Transaction menu in the
/// menu bar: Edit, Duplicate, Category and Delete. Edit and Duplicate need exactly one, and Category needs
/// transactions that all take the same kind of category.
struct TransactionMenu: View {
    let transactions: [Transaction]
    @EnvironmentObject private var model: MacModel
    @Environment(\.undoManager) private var undoManager
    /// The menu bar's copy has no window of its own: it acts on the front window's undo stack.
    var inMenuBar = false

    private var undo: UndoManager? { inMenuBar ? NSApp.keyWindow?.undoManager : undoManager }
    private var single: Transaction? { transactions.count == 1 ? transactions.first : nil }


    /// One line per category, with the system checkmark beside the category they all share already.
    @ViewBuilder private func categoryToggles(_ categories: [Category]) -> some View {
        ForEach(categories, id: \.objectID) { category in
            Toggle(isOn: Binding(
                get: { transactions.allSatisfy { $0.category?.objectID == category.objectID } },
                set: { _ in model.setCategory(category, of: transactions, undoManager: undo) })) {
                Text("\(category.wrappedEmoji)  \(category.wrappedName)")
            }
        }
    }

    var body: some View {
        let categories = model.sharedCategories(for: transactions)
        Button { if let single { model.editor = EditorRequest(editing: single.objectID) } } label: {
            Label("Edit…", systemImage: "pencil")
        }
        .disabled(single == nil || single?.isTransfer == true)
        Button { if let single { model.duplicate(single, undoManager: undo) } } label: {
            Label("Duplicate", systemImage: "plus.square.on.square")
        }
        .keyboardShortcut("d", modifiers: .command)
        .disabled(single == nil || single?.isTransfer == true)
        Divider()
        Menu {
            // Categories in no group, then each group's under its name, as the iPhone's picker lists them.
            ForEach(Array(model.categorySections(income: transactions.first?.income ?? false).enumerated()), id: \.offset) { _, section in
                if !categories.isEmpty {
                    if let group = section.group {
                        Section(group.wrappedName) { categoryToggles(section.categories) }
                    } else {
                        categoryToggles(section.categories)
                    }
                }
            }
        } label: {
            Label("Category", systemImage: "tag")
        }
        .disabled(categories.isEmpty)
        Divider()
        Button(role: .destructive) {
            // Menu shortcuts come before text fields: in one, ⌘⌫ keeps its usual meaning.
            if inMenuBar, NSApp.keyWindow?.firstResponder is NSText {
                NSApp.sendAction(#selector(NSResponder.deleteToBeginningOfLine(_:)), to: nil, from: nil)
            } else {
                model.delete(transactions, undoManager: undo)
            }
        } label: {
            Label(transactions.count > 1 ? "Delete \(transactions.count) Transactions" : "Delete", systemImage: "trash")
        }
        .keyboardShortcut(.delete, modifiers: .command)
        .disabled(transactions.isEmpty)
    }
}

/// The right-hand panel when several transactions are selected: how many, their total, and what can be done to
/// all of them at once.
struct SelectionSummary: View {
    let transactions: [Transaction]
    @EnvironmentObject private var model: MacModel
    @Environment(\.undoManager) private var undoManager
    @State private var anchor: NSView?

    var body: some View {
        let spent = model.spent(transactions)
        let earned = model.earned(transactions)
        let net = earned - spent
        let categories = model.sharedCategories(for: transactions)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                SymbolTile(symbol: "checkmark", size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(transactions.count) transactions").font(.system(size: 15, weight: .semibold))
                    Text(dateRange).font(.system(size: 12)).foregroundStyle(DM.secondary)
                }
            }
            MoneyText(amount: net, currencyCode: model.mainCurrency, sign: net < 0 ? .expense : .none, size: 28, weight: .semibold)
                .padding(.top, 20)
                .padding(.bottom, 12)
            if spent > 0 {
                PropertyRow(label: "Spent") { MoneyText(amount: spent, currencyCode: model.mainCurrency, sign: .expense, size: 13) }
            }
            if earned > 0 {
                PropertyRow(label: "Income") { MoneyText(amount: earned, currencyCode: model.mainCurrency, sign: .none, size: 13) }
            }
            HStack(spacing: 8) {
                Button("Category…") {
                    guard let anchor else { return }
                    popUpMenu(model.categoryMenuEntries(income: transactions.first?.income ?? false, isOn: { category in
                        transactions.allSatisfy { $0.category?.objectID == category.objectID }
                    }, pick: { category in
                        model.setCategory(category, of: transactions, undoManager: undoManager)
                    }), below: anchor)
                }
                .buttonStyle(SecondaryButtonStyle())
                .background(MenuAnchor(view: $anchor))
                .disabled(categories.isEmpty)
                .help(categories.isEmpty ? "Expenses and income have different categories, and transfers have none." : "")
                Button("Delete \(transactions.count)") { model.delete(transactions, undoManager: undoManager) }
                    .buttonStyle(SecondaryButtonStyle(destructive: true))
            }
            .padding(.top, 16)
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var dateRange: String {
        guard let newest = transactions.first?.wrappedDate, let oldest = transactions.last?.wrappedDate else { return "" }
        let format = Date.FormatStyle.dateTime.month(.abbreviated).day()
        if model.calendar.isDate(newest, inSameDayAs: oldest) { return newest.formatted(format) }
        return "\(oldest.formatted(format)) – \(newest.formatted(format))"
    }
}

/// The right-hand panel: the selected transaction's details.
struct TransactionDetails: View {
    let transaction: Transaction?
    @EnvironmentObject private var model: MacModel
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        if let transaction {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    if transaction.isTransfer || transaction.category == nil {
                        SymbolTile(symbol: transaction.isTransfer ? "arrow.left.arrow.right" : "plusminus", size: 40)
                    } else {
                        EmojiTile(emoji: transaction.category?.wrappedEmoji ?? "", colour: transaction.wrappedColour, size: 40)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.title(transaction)).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                        Text(transaction.wrappedDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                            .font(.system(size: 12)).foregroundStyle(DM.secondary)
                    }
                }
                MoneyText(amount: transaction.wrappedAmount, currencyCode: transaction.currencyCode ?? model.mainCurrency,
                          sign: transaction.income || transaction.isTransfer ? .none : .expense, size: 28, weight: .semibold)
                    .padding(.top, 20)
                    .padding(.bottom, 12)
                if !transaction.isTransfer {
                    PropertyRow(label: "Category") {
                        HStack(spacing: 6) {
                            if let category = transaction.category {
                                EmojiTile(emoji: category.wrappedEmoji, colour: category.wrappedColour, size: 16)
                            }
                            Text(transaction.wrappedCategoryName)
                        }
                    }
                }
                PropertyRow(label: "Account") { Text(model.accountLabel(transaction)) }
                PropertyRow(label: "Repeats") { Text(repeatName(transaction)) }
                if !transaction.wrappedNote.isEmpty {
                    PropertyRow(label: "Note") { Text(transaction.wrappedNote).lineLimit(3) }
                }
                HStack(spacing: 8) {
                    if !transaction.isTransfer {
                        Button("Edit…") { model.editor = EditorRequest(editing: transaction.objectID) }
                            .buttonStyle(SecondaryButtonStyle())
                        Button("Duplicate") { model.duplicate(transaction, undoManager: undoManager) }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                    Button("Delete") { model.delete(transaction, undoManager: undoManager) }
                        .buttonStyle(SecondaryButtonStyle(destructive: true))
                }
                .padding(.top, 16)
                Spacer()
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("Select a transaction to see its details.")
                .font(.system(size: 13))
                .foregroundStyle(DM.secondary)
                .multilineTextAlignment(.center)
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func repeatName(_ transaction: Transaction) -> String {
        let every = max(1, Int(transaction.recurringCoefficient))
        switch transaction.recurringType {
        case 1: return every == 1 ? "Daily" : "Every \(every) days"
        case 2: return every == 1 ? "Weekly" : "Every \(every) weeks"
        case 3: return every == 1 ? "Monthly" : "Every \(every) months"
        default: return "Never"
        }
    }
}
