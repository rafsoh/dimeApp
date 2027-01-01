//
//  LogPage.swift
//  DimeMac
//
//  Transactions grouped by day. A transaction opens in place, as a card between its neighbours, and is edited there;
//  several selected ones get a bar with what can be done to all of them.
//

import CoreData
import SwiftUI

struct LogPage: View {
    @EnvironmentObject private var model: MacModel
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool
    @AppStorage(ReceiptScanner.enabledKey, store: dimeDefaults) private var scansReceipts = false
    @AppStorage("showUpcomingTransactions", store: dimeDefaults) private var showsUpcoming = true
    @AppStorage("showUpcomingTransactionsWhenUpcoming", store: dimeDefaults) private var limitsUpcoming = false

    private struct Search: Equatable {
        let text: String
        let filters: Filters
        let revision: Int
    }
    /// Kept until something changes: looking through everything takes a moment when there are years of it.
    @State private var found = Memo<Search, [Transaction]>()

    var body: some View {
        let interval = model.interval()
        // Nothing, rather than everything, while what a view was narrowed to is missing.
        let isBroken = model.isOpenViewBroken
        let isSearching = !model.search.trimmingCharacters(in: .whitespaces).isEmpty
        let isEverywhere = model.searchesEverything && !isBroken
        let all = isEverywhere || isBroken ? [] : model.transactions(in: interval, matching: model.logFilters)
        let shown = isEverywhere
            ? found(Search(text: model.search, filters: model.logFilters, revision: model.revision)) { model.found(matching: model.logFilters) }.filter { !$0.isGone }
            : searched(all)
        let upcoming = showsUpcoming && model.isCurrentPeriod && model.span != .custom && !isSearching ? model.upcomingTransactions(within: limitsUpcoming ? 14 : nil) : []

        VStack(spacing: 0) {
            PageBar {
                ViewTitle(page: .log)
            } trailing: {
                PeriodControls()
                FilterMenu(filters: $model.logFilters)
                SearchButton(text: $model.search, focus: $searchFocused)
                    // Return goes to the results, with the first one selected; Esc clears the search and goes back.
                    .onSubmit {
                        if let first = shown.first { model.select(first.objectID) }
                        listFocused = true
                    }
                    .onExitCommand {
                        model.search = ""
                        listFocused = true
                    }
                NewTransactionButton()
            }
            FilterRow(filters: $model.logFilters)
            ReceiptScanRows()

            if isBroken {
                BrokenViewState()
            } else if all.isEmpty && upcoming.isEmpty && !isSearching {
                if !model.logFilters.isEmpty {
                    EmptyState(symbol: "line.3.horizontal.decrease", title: String(localized: "Nothing matches these filters"),
                               message: String(localized: "Nothing in \(model.periodLabel(interval)) matches the filters you picked.")) {
                        Button("Clear Filters") { model.logFilters = Filters() }.buttonStyle(PrimaryButtonStyle())
                    }
                } else {
                    EmptyState(symbol: "list.bullet.rectangle.portrait", title: model.isCurrentPeriod ? String(localized: "No transactions yet") : String(localized: "No transactions"),
                               message: model.isCurrentPeriod
                                   ? String(localized: "Add a transaction with ⌘N. Everything you log on your iPhone shows up here too.")
                                   : String(localized: "Nothing was logged in \(model.periodLabel(interval)).")) {
                        NewTransactionButton(title: String(localized: "New Transaction"))
                    }
                }
            } else {
                GeometryReader { proxy in
                    let margin = DM.pageMargin
                    VStack(spacing: 0) {
                        LogTotals(transactions: shown, showsTrailing: isSearching) {
                            if isSearching {
                                Segmented(options: [(false, String(localized: "All time")), (true, model.stepperLabel(interval))], selection: $model.searchesPeriod)
                                    .fixedSize()
                                    .accessibilityIdentifier("searchScope")
                                    .clickProbe("searchScope")
                            }
                        }
                        .padding(.horizontal, margin)
                        if shown.isEmpty && isSearching {
                            EmptyState(symbol: "magnifyingglass", title: String(localized: "No results for “\(model.search)”"),
                                       message: isEverywhere ? "" : String(localized: "Nothing in \(model.periodLabel(interval)) matches.")) {
                                // They narrow the search too.
                                if !model.logFilters.isEmpty {
                                    Button("Clear Filters") { model.logFilters = Filters() }.buttonStyle(SecondaryButtonStyle())
                                }
                            }
                        } else {
                            LogTable(days: group(shown), upcoming: upcoming, margin: margin,
                                     columns: LogColumns(width: proxy.size.width - margin * 2), focused: $listFocused)
                        }
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onDrop(of: scansReceipts ? [.image, .fileURL] : [], isTargeted: nil, perform: ReceiptScans.drop)
        // Rows that left the period, or were filtered or searched away, aren't acted on unseen.
        // Also on coming back to the page: the period or filters may have changed on another one.
        .onChange(of: shown.map(\.objectID), initial: true) { _, visible in
            model.logOrder = visible
            var selection = model.logSelection
            if selection.keep(only: visible) { model.logSelection = selection }
        }
        // Going to another period while searching looks there.
        .onChange(of: model.period) { if isSearching { model.searchesPeriod = true } }
        .onAppear {
            // Arrow keys work as soon as the Log shows, without clicking a row first.
            DispatchQueue.main.async { if !searchFocused { listFocused = true } }
        }
    }

    private func searched(_ transactions: [Transaction]) -> [Transaction] {
        // A transfer has two legs, money out of one account and into another: the log shows it once, by
        // whichever leg is here (only the incoming one when filtered to the account it went into).
        let transactions = transactions.oneLegPerTransfer()
        guard let search = model.activeSearch else { return transactions }
        return transactions.filter(search)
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

/// Something that will be logged: a dated one that hasn't come yet, or a repeating one's next time.
struct UpcomingTransaction {
    let transaction: Transaction
    let date: Date
}

extension MacModel {
    /// What's still to come, soonest first, narrowed to the Log's filters: everything, or only the next `days`.
    /// Each transfer once.
    func upcomingTransactions(within days: Int?, now: Date = .now) -> [UpcomingTransaction] {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "%K > 0 OR %K > %@", #keyPath(Transaction.recurringType), #keyPath(Transaction.date), now as NSDate)
        let end = days.flatMap { calendar.date(byAdding: .day, value: $0, to: calendar.startOfDay(for: now)) } ?? .distantFuture
        let matches = matcher(logFilters)
        func date(_ transaction: Transaction) -> Date {
            transaction.wrappedDate > now ? transaction.wrappedDate : transaction.nextTransactionDate
        }
        // Filtered first: with only the receiving account shown, a transfer's incoming side is the one to keep.
        return ((try? context.fetch(request)) ?? [])
            .filter { !$0.isDeleted && matches($0, date($0)) }
            .oneLegPerTransfer()
            .map { UpcomingTransaction(transaction: $0, date: date($0)) }
            .filter { $0.date > now && $0.date < end }
            .sorted { $0.date < $1.date }
    }

    /// Opens a transaction for editing: in place when the Log shows it, in a sheet from anywhere else.
    /// `upcoming` is for the next payment of one that's logged already, which opens on its own.
    func edit(_ transaction: Transaction, upcoming: Bool = false) {
        if upcoming {
            startNew(EditorRequest(editing: transaction.objectID, upcoming: true))
        } else if page == .log, openMainWindows > 0, logOrder.contains(transaction.objectID) {
            openRequest = transaction.objectID
        } else {
            startNew(EditorRequest(editing: transaction.objectID))
        }
    }
}

/// What came in and went out in the rows shown.
private struct LogTotals<Trailing: View>: View {
    let transactions: [Transaction]
    let showsTrailing: Bool
    @ViewBuilder let trailing: Trailing
    @TracksIncome private var tracksIncome
    @EnvironmentObject private var model: MacModel

    var body: some View {
        let spent = model.spent(transactions)
        let earned = model.earned(transactions)
        Group {
            if showsTrailing {
                // On a line of its own where there isn't room beside the totals.
                ViewThatFits(in: .horizontal) {
                    beside(totals(spent, earned, spacing: 24).fixedSize())
                    beside(totals(spent, earned, spacing: 12).fixedSize())
                    VStack(alignment: .leading, spacing: 4) {
                        fitted(spent, earned)
                        trailing.frame(height: 28)
                    }
                }
            } else {
                fitted(spent, earned)
            }
        }
        .padding(.bottom, 4)
    }

    private func beside(_ totals: some View) -> some View {
        HStack(spacing: 0) {
            totals
            Spacer(minLength: 16)
            trailing
        }
        .frame(height: 28)
    }

    private func fitted(_ spent: Double, _ earned: Double) -> some View {
        HStack(spacing: 0) {
            // All three at one size: closer together before any of them shrinks.
            ViewThatFits(in: .horizontal) {
                totals(spent, earned, spacing: 24).fixedSize()
                totals(spent, earned, spacing: 12).fixedSize()
                totals(spent, earned, spacing: 12)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
        }
        .frame(height: 28)
    }

    private func totals(_ spent: Double, _ earned: Double, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            total("Spent", spent)
            if tracksIncome {
                total("Income", earned)
                total("Net", earned - spent, sign: .signed)
            }
        }
    }

    private func total(_ title: LocalizedStringKey, _ amount: Double, sign: MoneySign = .none) -> some View {
        HStack(spacing: 8) {
            Text(title).dmText(.body).foregroundStyle(DM.secondary)
            MoneyText(amount: amount, currencyCode: model.mainCurrency, sign: sign, weight: .semibold, style: .body).minimumScaleFactor(0.6)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// One line of the Log's list.
private enum LogItem: Identifiable {
    case upcoming
    case upcomingRow(UpcomingTransaction)
    case day(LogDay)
    case row(Transaction)

    enum ID: Hashable {
        case upcoming
        case upcomingRow(NSManagedObjectID)
        case day(Date)
        case row(NSManagedObjectID)
    }

    var id: ID {
        switch self {
        case .upcoming: return .upcoming
        case .upcomingRow(let item): return .upcomingRow(item.transaction.objectID)
        case .day(let day): return .day(day.day)
        case .row(let transaction): return .row(transaction.objectID)
        }
    }
}

/// Column widths for the Log table. Name always keeps the most room: as the page narrows Time goes first, then
/// Account, then Category, the way Finder drops columns rather than squeezing names.
struct LogColumns: Equatable {
    let showsCategory: Bool
    let showsAccount: Bool
    let showsTime: Bool
    /// The table's width, from the start of a row's picture to the end of its amount.
    let width: CGFloat
    static let gap: CGFloat = 16

    init(width: CGFloat) {
        self.width = width
        showsTime = width >= 720
        showsAccount = width >= 620
        showsCategory = width >= 460
    }

    /// The columns after the name.
    func trailing<Category: View, Account: View, Time: View, Amount: View>(
        category: Category, account: Account, time: Time, amount: Amount
    ) -> some View {
        Group {
            if showsCategory { category.frame(width: 120, alignment: .leading) }
            if showsAccount { account.frame(width: 140, alignment: .leading) }
            if showsTime { time.frame(width: 76, alignment: .leading) }
            amount.frame(width: 112, alignment: .trailing)
        }
    }
}

/// The Log's transactions, driven by mouse or keyboard the way Finder and Things lists are:
/// - click selects one, ⌘-click adds or removes one, Shift-click selects a run;
/// - without a key: a row's picture turns into a tick that adds or removes it, dragging takes every row it passes, and a
///   day's heading takes the whole day;
/// - ↑ and ↓ move (Shift extends, ⌥ or ⌘ jumps to the first or last), Page Up and Page Down move by a screen;
/// - double-click, Return or Space opens the row in place; Return again or a click elsewhere saves it, Esc puts it back;
/// - Delete deletes, Esc deselects, ⌘A selects all.
private struct LogTable: View {
    let days: [LogDay]
    let upcoming: [UpcomingTransaction]
    let margin: CGFloat
    let columns: LogColumns
    var focused: FocusState<Bool>.Binding
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @Environment(\.undoManager) private var undoManager

    /// Where the rows are, for dragging over them. Kept out of the view's state: changing it draws nothing.
    @State private var sweep = RowSweep()

    /// The row that's open. Its edits live here rather than in the row, which goes away when scrolled out of sight.
    @State private var open: OpenRow?
    /// The day whose heading the pointer is on: its rows show the ticks a click would fill.
    @State private var pointedDay: Date?

    private struct OpenRow {
        let id: NSManagedObjectID
        /// Nil for one that can only be looked at, such as a balance's correction.
        let form: TransactionForm?
    }

    /// The selectable rows, top to bottom.
    private var order: [NSManagedObjectID] {
        days.flatMap { $0.transactions.map(\.objectID) }
    }

    private var items: [LogItem] {
        var items: [LogItem] = []
        if !upcoming.isEmpty {
            items.append(.upcoming)
            if model.showsUpcoming { items += upcoming.map(LogItem.upcomingRow) }
        }
        return items + days.flatMap { day in [LogItem.day(day)] + day.transactions.map(LogItem.row) }
    }

    var body: some View {
        let joins = selectionJoins()
        ScrollViewReader { scroller in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            line(item, joins: joins, scroller: scroller)
                        }
                    }
                    .coordinateSpace(.named(RowSweep.rows))
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(RowSweep.viewport)).minY } action: { [sweep] in sweep.scrolled = $0 }
                    .simultaneousGesture(sweeping(scroller))
                    .padding(.horizontal, margin - DM.rowInset)
                    .padding(.bottom, model.selection.count > 1 ? 80 : 32)
                }
                // Empty space closes what's open, as clicking another row does.
                .background(Color.clear.contentShape(Rectangle()).onTapGesture { if open != nil { close() } else { model.select(nil) } })
            }
            .coordinateSpace(.named(RowSweep.viewport))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [sweep] in sweep.height = $0 }
            // The list takes keyboard focus like a native table, without the system's blue ring: the selected
            // rows already show where it is.
            .focusable()
            .focused(focused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow, .pageUp, .pageDown, .home, .end]) { press in
                handle(press, scroller: scroller)
            }
            .onKeyPress(keys: [.return, .space]) { _ in
                // This hears keys before the field being typed in: a space in a name isn't meant for the list.
                guard !isTyping else { return .ignored }
                if open != nil {
                    afterKeyPress { close() }
                    return .handled
                }
                guard let transaction = model.selectedTransaction else { return .ignored }
                afterKeyPress {
                    scroller.scrollTo(LogItem.ID.row(transaction.objectID))
                    openRow(transaction, scroller: scroller)
                }
                return .handled
            }
            .onKeyPress(.escape) {
                if open != nil {
                    afterKeyPress { cancel() }
                    return .handled
                }
                guard !model.selection.isEmpty else { return .ignored }
                model.changeSelectionFromKey { $0.select(nil) }
                return .handled
            }
            .onDeleteCommand(perform: deleteSelection)
            .onCommand(#selector(NSResponder.selectAll(_:))) {
                close()
                model.logSelection.selectAll(order)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Transactions")
            .onAppear {
                // Coming from Insights with a transaction picked: bring it into view.
                guard let id = model.selectedID else { return }
                DispatchQueue.main.async { scroller.scrollTo(LogItem.ID.row(id), anchor: .center) }
            }
            .onChange(of: model.openRequest, initial: true) { _, id in
                guard let id else { return }
                DispatchQueue.main.async {
                    model.openRequest = nil
                    guard let transaction = model.transaction(with: id) else { return }
                    // It may be far down the list.
                    scroller.scrollTo(LogItem.ID.row(id))
                    openRow(transaction, scroller: scroller)
                }
            }
            .onChange(of: model.scrollRequest, initial: true) { _, id in
                guard let id else { return }
                DispatchQueue.main.async {
                    model.scrollRequest = nil
                    // Something dated ahead is under Upcoming, at the top.
                    if order.contains(id) { scroller.scrollTo(LogItem.ID.row(id)) } else { scroller.scrollTo(LogItem.ID.upcoming) }
                }
            }
        }
        .dmScrollEdge()
        .overlay(alignment: .bottom) {
            if model.selection.count > 1 {
                SelectionBar(transactions: model.selectedTransactions)
                    .padding(.horizontal, margin)
                    .padding(.bottom, 16)
                    .transition(.opacity.combined(with: .offset(y: 8)))
            }
        }
        .animation(DMMotion.popover, value: model.selection.count > 1)
        .onChange(of: order) { _, order in
            // Deleted here or on another device, or filtered away: there's nothing left to show open.
            if let row = open, !order.contains(row.id) { close(refocuses: false) }
        }
        .onDisappear { close(refocuses: false) }
    }

    @ViewBuilder private func line(_ item: LogItem, joins: [NSManagedObjectID: (above: Bool, below: Bool)], scroller: ScrollViewProxy) -> some View {
        switch item {
        case .upcoming:
            UpcomingHeading(items: upcoming, isOpen: model.showsUpcoming) { withAnimation(DMMotion.open) { model.showsUpcoming.toggle() } }
        case .upcomingRow(let item):
            UpcomingRow(item: item, columns: columns)
        case .day(let day):
            DayHeading(day: day, title: dayTitle(day.day), isSelected: model.selection.isSuperset(of: day.transactions.map(\.objectID))) {
                close(refocuses: false)
                focused.wrappedValue = true
                model.logSelection.toggle(all: day.transactions.map(\.objectID))
            } onHover: { isOver in
                if isOver { pointedDay = day.day } else if pointedDay == day.day { pointedDay = nil }
            }
        case .row(let transaction):
            let id = transaction.objectID
            let row = open.flatMap { $0.id == id ? $0 : nil }
            OpeningRow(isOpen: row != nil, item: row, covers: true) { anchor in
                scroller.scrollTo(LogItem.ID.row(id), anchor: anchor)
            } row: {
                LogRow(transaction: transaction, isSelected: model.selection.contains(id), isOpen: row != nil,
                       joinsAbove: joins[id]?.above ?? false, joinsBelow: joins[id]?.below ?? false,
                       showsTick: pointedDay.map { model.calendar.isDate(transaction.wrappedDate, inSameDayAs: $0) } ?? false,
                       columns: columns, actOn: rowsToActOn(transaction)) { isOnPicture in
                    if isOnPicture { tick(id) } else { click(transaction, scroller: scroller) }
                } onOpen: {
                    openRow(transaction, scroller: scroller)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(RowSweep.rows)) } action: { [sweep] in sweep.frames[id] = $0 }
            } detail: { row in
                OpenTransaction(transaction: transaction, form: row.form, onSave: { close(isAsked: true) }, onCancel: cancel) {
                    close()
                    model.duplicate(transaction, undoManager: undoManager)
                } onDelete: {
                    deleteOpen(transaction)
                }
            }
        }
    }

    // MARK: Opening in place

    private func openRow(_ transaction: Transaction, scroller: ScrollViewProxy) {
        guard open?.id != transaction.objectID else { return }
        close(refocuses: false)
        var form: TransactionForm?
        if TransactionForm.canEdit(transaction) {
            let new = TransactionForm()
            new.load(EditorRequest(editing: transaction.objectID), model: model, data: data)
            form = new
        }
        let id = transaction.objectID
        model.select(id)
        open = OpenRow(id: id, form: form)
        model.closeOpenRow = { close(refocuses: false) }
    }

    /// Saves and closes. When it can't be saved as it is, someone who pressed Return is told and stays; someone who
    /// clicked away keeps everything but what can't be, which goes back to what it was.
    private func close(refocuses: Bool = true, isAsked: Bool = false) {
        guard let row = open else { return }
        if let form = row.form, !form.save(undoManager: undoManager) {
            if isAsked {
                NSSound.beep()
                return
            }
            form.saveWhatCanBe(undoManager: undoManager)
        }
        open = nil
        model.closeOpenRow = nil
        if refocuses { focused.wrappedValue = true }
    }

    private func cancel() {
        open?.form?.discard()
        open = nil
        model.closeOpenRow = nil
        focused.wrappedValue = true
    }

    private func deleteOpen(_ transaction: Transaction) {
        let next = model.logSelection.survivor(in: order)
        open = nil
        model.closeOpenRow = nil
        focused.wrappedValue = true
        withAnimation(DMMotion.open) { model.delete([transaction], undoManager: undoManager, selectingAfter: next) }
    }

    // MARK: Selection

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

    private func click(_ transaction: Transaction, scroller: ScrollViewProxy) {
        let id = transaction.objectID
        // The second half of a double-click arrives here too, just after it opened the row.
        guard open?.id != id else { return }
        let flags = NSEvent.modifierFlags
        if open != nil, flags.isDisjoint(with: [.command, .shift]) {
            // While one is open, a click moves on to the next. The rows shift as it does, so the second click of a
            // double-click can land on a different one, and isn't meant for it.
            guard (NSApp.currentEvent?.clickCount ?? 1) < 2 else { return }
            openRow(transaction, scroller: scroller)
            return
        }
        close(refocuses: false)
        focused.wrappedValue = true
        model.logSelection.click(id, in: order, command: flags.contains(.command), shift: flags.contains(.shift))
    }

    /// A click on a row's picture: adds the row or takes it away, whatever else is selected. With Shift, it takes the run.
    private func tick(_ id: NSManagedObjectID) {
        close(refocuses: false)
        focused.wrappedValue = true
        model.logSelection.click(id, in: order, command: !NSEvent.modifierFlags.contains(.shift), shift: NSEvent.modifierFlags.contains(.shift))
    }

    /// Dragging over rows selects them, and carries on past the top or bottom of the window.
    private func sweeping(_ scroller: ScrollViewProxy) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(RowSweep.rows))
            .onChanged { value in
                if !sweep.isActive {
                    // In an open row, dragging selects its text.
                    guard open == nil, !sweep.isIgnored else { return }
                    guard let start = sweep.row(at: value.startLocation.y, in: order) else { sweep.isIgnored = true; return }
                    let adds = !NSEvent.modifierFlags.isDisjoint(with: [.command, .shift])
                    sweep.begin(at: start, keeping: adds ? model.selection : [])
                    focused.wrappedValue = true
                }
                sweep.pointer = value.location.y + sweep.scrolled
                if let row = sweep.row(at: value.location.y, in: order) { extend(to: row) }
                sweep.scrollPastEdge { step in
                    guard let end = sweep.end, let index = order.firstIndex(of: end), order.indices.contains(index + step) else { return }
                    let next = order[index + step]
                    withAnimation(.linear(duration: RowSweep.interval)) { scroller.scrollTo(LogItem.ID.row(next)) }
                    extend(to: next)
                }
            }
            .onEnded { _ in sweep.finish() }
    }

    private func extend(to row: NSManagedObjectID) {
        guard let start = sweep.start, sweep.end != row else { return }
        sweep.end = row
        model.logSelection.drag(from: start, to: row, in: order, keeping: sweep.kept)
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
        // In a field, all but a plain ↑ or ↓ move the cursor or select text.
        if isTyping, jumps || press.modifiers.contains(.shift) || ![.upArrow, .downArrow].contains(press.key) { return .ignored }
        if open != nil { afterKeyPress { close() } }
        var landed: NSManagedObjectID?
        let extend = press.modifiers.contains(.shift)
        model.changeSelectionFromKey { landed = $0.move(move, in: order, extend: extend) }
        // Keeps the row it lands on in view, scrolling no more than it takes.
        if let landed { afterKeyPress { scroller.scrollTo(LogItem.ID.row(landed)) } }
        return .handled
    }

    /// Whether the keyboard is in a field of the open row.
    private var isTyping: Bool { open != nil && NSApp.keyWindow?.firstResponder is NSText }

    /// SwiftUI calls key handlers while it updates views, where changing the model is a runtime warning (and can be
    /// lost), so the change waits for the next turn of the run loop; the key is still reported handled right away.
    private func afterKeyPress(_ change: @escaping () -> Void) {
        DispatchQueue.main.async(execute: change)
    }

    /// Deletes the selected rows, then selects the row that followed them, so Delete can be pressed again.
    private func deleteSelection() {
        // With a row open, Delete belongs to its text; its own button deletes it.
        guard open == nil else { return }
        let selected = model.selectedTransactions
        guard !selected.isEmpty else { return }
        model.delete(selected, undoManager: undoManager, selectingAfter: model.logSelection.survivor(in: order))
    }

    // MARK: Days

    private func dayTitle(_ day: Date) -> String {
        let calendar = model.calendar
        if calendar.isDateInToday(day) { return String(localized: "Today") }
        if calendar.isDateInYesterday(day) { return String(localized: "Yesterday") }
        let style = Date.FormatStyle.dateTime.weekday(.wide).month(.abbreviated).day()
        // Another year is named: a search, or dates picked on the calendar, can go over several.
        return day.formatted(calendar.isDate(day, equalTo: .now, toGranularity: .year) ? style : style.year()).sentenceCased
    }
}

/// Dragging over the Log's rows: which one it started on, where it is, and what was selected before.
@MainActor
private final class RowSweep {
    nonisolated static let rows = "logRows"
    nonisolated static let viewport = "logViewport"
    static let interval = 0.06
    /// How near the top or bottom of the list the pointer has to be for it to scroll.
    private static let edge: CGFloat = 28

    var frames: [NSManagedObjectID: CGRect] = [:]
    /// How far down the list's top is in what's on screen: negative once it's scrolled.
    var scrolled: CGFloat = 0
    var height: CGFloat = 0
    /// Where the pointer is on screen, from the top of the list.
    var pointer: CGFloat = 0
    private(set) var start: NSManagedObjectID?
    var end: NSManagedObjectID?
    private(set) var kept: Set<NSManagedObjectID> = []
    /// It started somewhere that isn't a row, such as a day's heading.
    var isIgnored = false
    private var timer: Timer?

    var isActive: Bool { start != nil }

    func begin(at row: NSManagedObjectID, keeping kept: Set<NSManagedObjectID>) {
        start = row
        self.kept = kept
    }

    /// The row at this height, or the nearest one above it when it's between days. Rows scrolled out of sight may have
    /// moved since, so only those near what's on screen count.
    func row(at y: CGFloat, in order: [NSManagedObjectID]) -> NSManagedObjectID? {
        let visible = (-scrolled - 80) ... (-scrolled + height + 80)
        var above: (id: NSManagedObjectID, bottom: CGFloat)?
        for id in order {
            guard let frame = frames[id], visible.contains(frame.midY) else { continue }
            if frame.minY <= y, y < frame.maxY { return id }
            if isActive, frame.maxY <= y, frame.maxY > above?.bottom ?? -.infinity { above = (id, frame.maxY) }
        }
        return above?.id
    }

    /// While the pointer is held at the edge, moves on a row at a time.
    func scrollPastEdge(_ move: @escaping (Int) -> Void) {
        let step = pointer < Self.edge ? -1 : (pointer > height - Self.edge ? 1 : 0)
        guard step != 0 else { return stop() }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.isActive, NSEvent.pressedMouseButtons & 1 == 1 else { return timer.invalidate() }
                let step = self.pointer < Self.edge ? -1 : (self.pointer > self.height - Self.edge ? 1 : 0)
                if step != 0 { move(step) }
            }
        }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
    }

    func finish() {
        stop()
        start = nil
        end = nil
        kept = []
        isIgnored = false
    }
}

/// A day and what it came to. Clicking it selects the day's transactions, or deselects them; under the pointer, their
/// pictures turn into the ticks it fills.
private struct DayHeading: View {
    let day: LogDay
    let title: String
    let isSelected: Bool
    let action: () -> Void
    let onHover: (Bool) -> Void
    @EnvironmentObject private var model: MacModel

    var body: some View {
        let net = model.earned(day.transactions) - model.spent(day.transactions)
        Button(action: action) {
            VStack(spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(verbatim: title).dmText(.heading)
                    Spacer(minLength: 0)
                    MoneyText(amount: net, currencyCode: model.mainCurrency, sign: net < 0 ? .expense : (net > 0 ? .income : .none),
                              colour: DM.secondary, style: .body)
                }
                .lineLimit(1)
                Rectangle().fill(DM.line).frame(height: 1)
            }
            .padding(.horizontal, DM.rowInset)
            .padding(.top, 20)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover(perform: onHover)
        .help(isSelected ? "Deselect All" : "Select All")
        .contextMenu {
            Button { DayPicture.save(day, model: model) } label: { Label("Save as Photo", systemImage: "photo") }
        }
        .clickProbe("logDay")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isHeader, .isSelected] : .isHeader)
        .accessibilityAction(named: "Save as Photo") { DayPicture.save(day, model: model) }
    }
}

// MARK: - Upcoming

/// What's coming, headed as a day is. Clicking it shows or hides the list.
private struct UpcomingHeading: View {
    let items: [UpcomingTransaction]
    let isOpen: Bool
    let action: () -> Void
    @EnvironmentObject private var model: MacModel

    var body: some View {
        let counted = items.map(\.transaction)
        let net = model.earned(counted) - model.spent(counted)
        Button(action: action) {
            VStack(spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    HStack(spacing: 6) {
                        Text("Upcoming").dmText(.heading)
                        DimeIcon("chevron.right", size: 12).foregroundStyle(DM.tertiary).rotationEffect(.degrees(isOpen ? 90 : 0))
                    }
                    Spacer(minLength: 0)
                    if net != 0 {
                        MoneyText(amount: net, currencyCode: model.mainCurrency, sign: net < 0 ? .expense : .income, colour: DM.secondary, style: .body)
                    }
                }
                .lineLimit(1)
                Rectangle().fill(DM.line).frame(height: 1)
            }
            .padding(.horizontal, DM.rowInset)
            .padding(.top, 20)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(isOpen ? "Open" : "Closed")
    }
}

/// Something coming, drawn as any other row, with its day where the time is.
private struct UpcomingRow: View {
    let item: UpcomingTransaction
    let columns: LogColumns
    @EnvironmentObject private var model: MacModel
    @DMMetric private var height = DM.row

    /// The next payment of one that's logged already, which is what `item.transaction` is.
    private var isNextPayment: Bool { item.transaction.recurringType > 0 && item.transaction.wrappedDate <= .now }

    var body: some View {
        let transaction = item.transaction
        let day = item.date.formatted(.dateTime.month(.abbreviated).day())
        HStack(spacing: LogColumns.gap) {
            LogName(transaction: transaction, showsCategory: !columns.showsCategory, isUpcoming: true, day: columns.showsTime ? nil : day)
            columns.trailing(
                category: Text(verbatim: transaction.isTransfer ? String(localized: "Transfer") : transaction.wrappedCategoryName).foregroundStyle(DM.secondary),
                account: Text(verbatim: model.accountLabel(transaction)).foregroundStyle(DM.secondary),
                time: Text(verbatim: day).foregroundStyle(DM.secondary),
                amount: LogAmount(transaction: transaction))
        }
        .dmText(.body)
        .lineLimit(1)
        .padding(.horizontal, DM.rowInset)
        .frame(height: height)
        .rowBackground()
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if TransactionForm.canEdit(transaction) { model.edit(transaction, upcoming: isNextPayment) } }
        // What's listed is the next time of one that was logged already, so changes here leave that one alone.
        .contextMenu { TransactionMenu(transactions: [transaction], isNextPayment: isNextPayment) }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Rows

/// A transaction's tile, name and tags, and whether it repeats.
private struct LogName: View {
    @ObservedObject var transaction: Transaction
    /// Beside the name when there's no column for it.
    let showsCategory: Bool
    /// Under Upcoming nearly everything repeats, so it isn't marked there.
    var isUpcoming = false
    /// When it's due, where there's no column for it.
    var day: String?
    /// A tick in place of the picture: on for a selected row, off to say a click there would select it.
    var tick: Bool?
    @EnvironmentObject private var model: MacModel

    var body: some View {
        HStack(spacing: 12) {
            LogTile(transaction: transaction)
                .opacity(tick == nil ? 1 : 0)
                .overlay { if let tick { SelectionTick(isOn: tick).transition(.opacity) } }
                .animation(DMMotion.hover, value: tick)
            Text(verbatim: model.title(transaction)).dmText(.body, .medium).layoutPriority(1).help(model.title(transaction))
            if let day { Text(verbatim: day).dmText(.detail).foregroundStyle(DM.secondary) }
            if transaction.recurringType > 0, !isUpcoming {
                DimeIcon("repeat", size: 12).foregroundStyle(DM.tertiary)
            }
            if NoteTags.mayHaveTags(transaction.wrappedNote) {
                let tags = model.shownTags(of: transaction).map(\.label).joined(separator: " ")
                if !tags.isEmpty {
                    Text(verbatim: tags).dmText(.detail, .medium).foregroundStyle(DM.tagText).help(tags)
                }
            }
            if showsCategory, !transaction.isTransfer {
                Text(verbatim: transaction.wrappedCategoryName).dmText(.detail).foregroundStyle(DM.secondary)
            }
        }
        .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
    }
}

/// The box a row's picture turns into while selecting: filled with a tick once the row is selected.
struct SelectionTick: View {
    let isOn: Bool
    var size: CGFloat = DM.tile

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size / 3, style: .continuous)
        shape.fill(isOn ? DM.ink : DM.background)
            .overlay { if !isOn { shape.strokeBorder(DM.tertiary, lineWidth: 1.5) } }
            .overlay { DimeIcon("checkmark", size: size * 0.6).foregroundStyle(DM.inkReversed).opacity(isOn ? 1 : 0) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private extension MacModel {
    /// The tags to show beside a name: in a list of one tag, only the others.
    func shownTags(of transaction: Transaction) -> [NoteTag] {
        let only = logFilters.tags.count == 1 ? logFilters.tags.first : nil
        return transaction.tags.filter { $0.key != only }
    }
}

struct LogTile: View {
    @ObservedObject var transaction: Transaction
    /// Turns a ring of colour around it while Auto-Categorise picks its category, as on the iPhone.
    @ObservedObject private var categorizer = AutoCategorizer.shared
    /// Just logged from a receipt, it takes over the ring from the receipt's row for a moment.
    @ObservedObject private var scanner = ReceiptScanner.shared

    var body: some View {
        tile
            .overlay {
                if categorizer.pending.contains(transaction.objectID) || scanner.revealing.contains(transaction.objectID) {
                    AutoCategoryTileRing(cornerRadius: DM.tile / 3 + 2).padding(-2).transition(.opacity)
                }
            }
    }

    @ViewBuilder private var tile: some View {
        if let category = transaction.category, !transaction.isTransfer {
            EmojiTile(emoji: category.wrappedEmoji, colour: category.wrappedColour)
        } else {
            SymbolTile(symbol: transaction.isBalanceAdjustment ? "plusminus"
                : (transaction.isTransfer ? "arrow.left.arrow.right" : Uncategorised.symbol(income: transaction.income)))
        }
    }
}

struct LogAmount: View {
    @ObservedObject var transaction: Transaction
    var weight: Font.Weight = .medium
    @EnvironmentObject private var model: MacModel
    @ShowsAmountSign private var showsSign

    var body: some View {
        let isSpent = !transaction.income && !transaction.isTransfer
        let isEarned = transaction.income && !transaction.isTransfer
        // An amount is never cut off: a long one shrinks a little instead.
        MoneyText(amount: transaction.wrappedAmount, currencyCode: transaction.currencyCode ?? model.mainCurrency,
                  sign: isSpent && showsSign ? .expense : .none, weight: weight,
                  colour: isEarned && !showsSign ? DM.incomeText : DM.ink, style: .body)
            .minimumScaleFactor(0.6)
    }
}

private struct LogRow: View {
    @ObservedObject var transaction: Transaction
    let isSelected: Bool
    /// Open for editing, with the form drawn over it.
    let isOpen: Bool
    /// Whether the selected row above or below is selected too: the corners between them are square.
    var joinsAbove = false
    var joinsBelow = false
    /// The pointer is on its day's heading, which selects the whole day.
    var showsTick = false
    let columns: LogColumns
    /// What the context menu acts on, read when it opens.
    let actOn: () -> [Transaction]
    /// Says whether the click was on the row's picture, which ticks it.
    let onClick: (Bool) -> Void
    let onOpen: () -> Void
    @EnvironmentObject private var model: MacModel
    @Environment(\.undoManager) private var undoManager
    @Environment(\.layoutDirection) private var direction
    @State private var isHovering = false
    @State private var isOnPicture = false
    @DMMetric private var height = DM.row

    var body: some View {
        let above = isSelected && joinsAbove ? 0 : DM.radius
        let below = isSelected && joinsBelow ? 0 : DM.radius
        let category = transaction.isTransfer ? String(localized: "Transfer") : transaction.wrappedCategoryName
        HStack(spacing: LogColumns.gap) {
            LogName(transaction: transaction, showsCategory: !columns.showsCategory, tick: tick)
            columns.trailing(
                // A long name is cut off to fit the column; the whole one shows on hover.
                category: Text(verbatim: category).foregroundStyle(DM.secondary).help(category),
                account: Text(verbatim: model.accountLabel(transaction)).foregroundStyle(DM.secondary).help(model.accountLabel(transaction)),
                time: Text(verbatim: transaction.wrappedDate.formatted(date: .omitted, time: .shortened)).foregroundStyle(DM.secondary),
                amount: LogAmount(transaction: transaction))
        }
        .dmText(.body)
        .lineLimit(1)
        .padding(.horizontal, DM.rowInset)
        .frame(height: height)
        .background(isSelected ? DM.selection : (isHovering ? DM.hover : .clear), in: UnevenRoundedRectangle(
            topLeadingRadius: above, bottomLeadingRadius: below, bottomTrailingRadius: below, topTrailingRadius: above, style: .continuous))
        // A quick crossfade as rows join or leave a run, so the block grows and shrinks smoothly.
        .animation(DMMotion.hover, value: isSelected)
        .animation(DMMotion.hover, value: joinsAbove)
        .animation(DMMotion.hover, value: joinsBelow)
        .contentShape(Rectangle())
        .onHover { hovering in withAnimation(DMMotion.hover) { isHovering = hovering && !isOpen } }
        .onContinuousHover { phase in
            var isOver = false
            if case let .active(point) = phase { isOver = !isOpen && isPicture(point) }
            if isOver != isOnPicture { isOnPicture = isOver }
        }
        .onChange(of: isOpen) { isHovering = false; isOnPicture = false }
        .gesture(SpatialTapGesture(count: 2).onEnded { if !isPicture($0.location) { onOpen() } })
        .simultaneousGesture(SpatialTapGesture().onEnded { onClick(isPicture($0.location)) })
        .clickProbe("logRow")
        .contextMenu { TransactionMenu(transactions: actOn()) }
        // One VoiceOver stop per row, read as a sentence, with the row's actions in the Actions rotor.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { onClick(false) }
        .accessibilityAction(named: "Open") { onOpen() }
        .accessibilityAction(named: "Delete") { model.delete(transaction, undoManager: undoManager) }
        .opacity(isOpen ? 0 : 1)
        .animation(DMMotion.hover, value: isOpen)
        .allowsHitTesting(!isOpen)
        .accessibilityHidden(isOpen)
    }

    /// The picture and the space around it, as tall as the row, so it's easy to hit.
    private func isPicture(_ point: CGPoint) -> Bool {
        let x = direction == .rightToLeft ? columns.width + DM.rowInset * 2 - point.x : point.x
        return x < DM.rowInset + DM.tile + 6
    }

    /// Ticks show on every selected row once there are several, and under the pointer.
    private var tick: Bool? {
        if isOnPicture || showsTick { return isSelected }
        return isSelected && model.selection.count > 1 ? true : nil
    }

    private var accessibilityText: String {
        let amount = MoneyText.string(transaction.wrappedAmount, currencyCode: transaction.currencyCode ?? model.mainCurrency,
                                      sign: transaction.income || transaction.isTransfer ? .none : .expense)
        let kind = transaction.isTransfer ? String(localized: "Transfer") : (transaction.income ? String(localized: "Income") : transaction.wrappedCategoryName)
        let time = transaction.wrappedDate.formatted(date: .omitted, time: .shortened)
        return [model.title(transaction), amount, kind, model.accountLabel(transaction), time]
            .joined(separator: ", ") + model.shownTags(of: transaction).map { ", " + $0.label }.joined()
    }
}

/// A transaction opened where it is in a list, here or on Insights: to edit, or for a balance's correction to look at.
struct OpenTransaction: View {
    let transaction: Transaction
    /// Nil for one that can only be looked at.
    let form: TransactionForm?
    /// Where it isn't the Log that it's open in.
    var onShowInLog: (() -> Void)?
    let onSave: () -> Void
    let onCancel: () -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void

    /// The closed row's height and the weight of its name, so nothing on that line moves or changes size as it opens.
    var lineHeight = DM.row
    var weight = Font.Weight.medium

    var body: some View {
        Group {
            if let form {
                OpenTransactionRow(transaction: transaction, form: form, height: lineHeight, weight: weight, onShowInLog: onShowInLog,
                                   onSave: onSave, onCancel: onCancel, onDuplicate: onDuplicate, onDelete: onDelete)
            } else {
                OpenTransferRow(transaction: transaction, height: lineHeight, weight: weight, onDelete: onDelete)
            }
        }
        .clickProbe("logOpen")
    }
}

/// Everything about a transaction can be changed here; Return saves.
private struct OpenTransactionRow: View {
    @ObservedObject var transaction: Transaction
    @ObservedObject var form: TransactionForm
    @DMMetric var height: CGFloat
    let weight: Font.Weight
    let onShowInLog: (() -> Void)?
    let onSave: () -> Void
    let onCancel: () -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void

    private enum Field { case name, amount }
    @FocusState private var focus: Field?
    @ShowsAmountSign private var showsSign

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                tile
                TextField(namePlaceholder, text: $form.draft.name)
                    .textFieldStyle(.plain)
                    .lineSpacing(0)
                    .dmText(.body, weight)
                    .focused($focus, equals: .name)
                    .nameSuggestions(for: form, isActive: focus == .name)
                    .accessibilityLabel("Name")
                    .accessibilityIdentifier("name")
                amount
            }
            // As tall as the row was, so its picture and name stay where they were.
            .frame(height: height)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    propertyChips
                    momentChips
                    Spacer(minLength: 12)
                    conversion
                    actions
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) { propertyChips }
                    HStack(spacing: 6) {
                        momentChips
                        Spacer(minLength: 12)
                        actions
                    }
                    conversion
                }
            }
            .padding(.leading, DM.tile + 12)
            if let note = form.repeatNote {
                Text(verbatim: note).dmText(.detail).foregroundStyle(DM.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, DM.tile + 12)
                    .padding(.top, 4)
                    .accessibilityIdentifier("repeatNote")
            }
        }
        .padding(.horizontal, DM.rowInset)
        .padding(.bottom, DM.rowInset)
        .contentShape(Rectangle())
        // A click on the card itself isn't a click away from it.
        .onTapGesture {}
        .onSubmit(onSave)
        .onExitCommand(perform: onCancel)
        .onAppear {
            DispatchQueue.main.async {
                focus = .name
                // A field selects all its text when it gets the keyboard, so a stray key would replace the name.
                FieldEditor.settle { focus == .name }
            }
        }
        // Picking from a menu takes the keyboard away from the fields. It comes back here, so Return still saves.
        .onChange(of: form.draft.chosenCurrency) { _, code in
            guard code != nil else { return }
            focus = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                focus = .amount
                FieldEditor.settle { focus == .amount }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard !(note.object is NSPanel) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                if focus == nil {
                    focus = .name
                    FieldEditor.settle { focus == .name }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openTransaction")
    }

    private var isTransfer: Bool { form.draft.kind == .transfer }

    @ViewBuilder private var tile: some View {
        if isTransfer {
            LogTile(transaction: transaction)
        } else if let category = form.categories.first(where: { $0.objectID == form.draft.categoryID }) {
            EmojiTile(emoji: category.wrappedEmoji, colour: category.wrappedColour)
        } else {
            SymbolTile(symbol: Uncategorised.symbol(income: form.draft.kind == .income))
        }
    }

    private var namePlaceholder: String {
        if isTransfer {
            // What it's called while it has no note.
            let names = [form.draft.accountKey, form.draft.toAccountKey].map { key in form.accounts.first { $0.key == key }?.name ?? "" }
            return names.joined(separator: " → ")
        }
        return form.categories.first { $0.objectID == form.draft.categoryID }?.wrappedName ?? String(localized: "Name")
    }

    private var amount: some View {
        let leads = CurrencyLayout.of(form.currency).symbolLeads
        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            if form.draft.kind == .expense, showsSign { Text(verbatim: "−").dmText(.body, weight) }
            if leads { currency }
            // As wide as the text itself: a field sized to fit leaves a gap after the symbol.
            Text(verbatim: form.draft.amountText.isEmpty ? "0" : form.draft.amountText)
                .dmText(.body, weight)
                .fixedSize()
                .hidden()
                .overlay(alignment: .trailing) {
                    TextField("0", text: $form.draft.amountText)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                        .lineSpacing(0)
                        .dmText(.body, weight)
                        .focused($focus, equals: .amount)
                        .amountField(of: form)
                        .accessibilityLabel("Amount")
                        .accessibilityIdentifier("amount")
                        .padding(.leading, -12)
                        // A field draws its text a point further right than a label does.
                        .offset(x: -1)
                }
            if !leads {
                // The space every other amount has before its symbol.
                Text(verbatim: "\u{00A0}").dmText(.body, weight)
                currency
            }
        }
        .foregroundStyle(amountColour)
        .layoutPriority(1)
    }

    /// The same as when it's closed.
    private var amountColour: Color { form.draft.kind == .income && !showsSign ? DM.incomeText : DM.ink }

    private var currency: some View {
        CurrencySymbolButton(code: Binding(get: { form.currency }, set: { form.pickCurrency($0) }), suggested: form.suggestedCurrencies,
                             size: DMText.body.size, weight: weight, colour: amountColour)
    }

    @ViewBuilder private var propertyChips: some View {
        if isTransfer {
            AccountChip(label: String(localized: "From"), accounts: form.accounts, key: $form.draft.accountKey)
            SwapAccountsButton(draft: $form.draft)
            AccountChip(label: String(localized: "To"), accounts: form.accounts, key: $form.draft.toAccountKey)
        } else {
            CategoryChip(form: form)
            AccountChip(label: String(localized: "Account"), accounts: form.accounts, key: $form.draft.accountKey)
        }
    }

    @ViewBuilder private var momentChips: some View {
        DateChip(date: $form.draft.date)
        RepeatChip(type: $form.draft.repeatType, every: $form.draft.repeatEvery, end: $form.draft.repeatEnd, start: form.draft.date)
        TagChip(form: form) {
            focus = .name
            // The field selects all its text when it gets the keyboard, and the next key would replace it.
            FieldEditor.settle { focus == .name }
        }
    }

    @ViewBuilder private var conversion: some View {
        if let preview = form.amountPreview {
            Text(verbatim: preview).dmText(.detail).foregroundStyle(DM.secondary).lineLimit(1)
        }
    }

    @ViewBuilder private var actions: some View {
        if let onShowInLog {
            IconButton(symbol: MacPage.log.symbol, help: String(localized: "Show in Log"), action: onShowInLog)
                .accessibilityIdentifier("showInLog")
        }
        if !isTransfer { IconButton(symbol: "doc.on.doc", help: String(localized: "Duplicate (⌘D)"), action: onDuplicate) }
        IconButton(symbol: "trash", help: String(localized: "Delete"), action: onDelete)
    }
}

/// A balance's correction, or a transfer whose other side hasn't synced yet, opened in the list. These can only be deleted here.
private struct OpenTransferRow: View {
    @ObservedObject var transaction: Transaction
    @DMMetric var height: CGFloat
    let weight: Font.Weight
    let onDelete: () -> Void
    @EnvironmentObject private var model: MacModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                LogTile(transaction: transaction)
                Text(verbatim: model.title(transaction)).dmText(.body, weight).lineLimit(1)
                Spacer(minLength: 12)
                LogAmount(transaction: transaction, weight: weight)
            }
            // As tall as the row was, so its picture and name stay where they were.
            .frame(height: height)
            HStack(spacing: 6) {
                Text(verbatim: "\(model.accountLabel(transaction)) · \(DateField.text(for: transaction.wrappedDate))")
                    .dmText(.body).foregroundStyle(DM.secondary).lineLimit(1)
                Spacer(minLength: 12)
                IconButton(symbol: "trash", help: String(localized: "Delete"), action: onDelete)
            }
            .padding(.leading, DM.tile + 12)
        }
        .padding(.horizontal, DM.rowInset)
        .padding(.bottom, DM.rowInset)
        .contentShape(Rectangle())
        .onTapGesture {}
    }
}

/// What several selected rows come to, and what can be done to all of them, floating over the list.
private struct SelectionBar: View {
    let transactions: [Transaction]
    @EnvironmentObject private var model: MacModel
    @Environment(\.undoManager) private var undoManager
    @State private var showsCalendar = false

    var body: some View {
        // With words where they fit, and icons where they don't.
        ViewThatFits(in: .horizontal) {
            bar(isCompact: false).fixedSize()
            bar(isCompact: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selection")
    }

    private func bar(isCompact: Bool) -> some View {
        let net = model.earned(transactions) - model.spent(transactions)
        let canMove = model.canMove(transactions)
        return HStack(spacing: isCompact ? 4 : 8) {
            IconButton(symbol: "xmark", help: String(localized: "Deselect (Esc)")) { model.select(nil) }
            Text("\(transactions.count) selected").dmText(.body, .medium).fixedSize()
            MoneyText(amount: net, currencyCode: model.mainCurrency, sign: net < 0 ? .expense : (net > 0 ? .income : .none),
                      colour: DM.secondary, style: .body)
                .minimumScaleFactor(0.7)
                .padding(.trailing, isCompact ? 0 : 8)
            if isCompact { Spacer(minLength: 0) }
            categoryMenu(isCompact)
            accountMenu(isCompact, canMove)
            dateButton(isCompact, model.canMoveDay(transactions))
            ShareCSVButton(fileName: model.searchesEverything ? "Dime" : "Dime \(model.periodLabel(model.interval()))", isChip: !isCompact) { transactions }
            if isCompact {
                IconButton(symbol: "trash", help: String(localized: "Delete"), action: delete)
            } else {
                ActionChip(title: String(localized: "Delete"), symbol: "trash", colour: DM.over, action: delete).clickProbe("bulkDelete")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
        .dmCard(floats: true)
    }

    private func delete() { model.delete(transactions, undoManager: undoManager) }

    private func categoryMenu(_ isCompact: Bool) -> some View {
        let isOff = model.sharedCategories(for: transactions).isEmpty
        return BulkMenu(title: String(localized: "Category"), symbol: "tag", isCompact: isCompact) {
            model.categoryMenuEntries(income: transactions.first?.income ?? false, isOn: { category in
                transactions.allSatisfy { $0.category?.objectID == category.objectID }
            }, pick: { category in
                model.setCategory(category, of: transactions, undoManager: undoManager)
            })
        }
        .clickProbe("bulkCategory")
        .disabled(isOff)
        .opacity(isOff ? 0.4 : 1)
        .help(isOff ? "Expenses and income have different categories, and transfers have none." : "Change Category")
    }

    private func accountMenu(_ isCompact: Bool, _ canMove: Bool) -> some View {
        BulkMenu(title: String(localized: "Account"), symbol: "creditcard", isCompact: isCompact) {
            model.everydayChoices.map { account in
                MenuEntry(title: account.name, symbol: account.symbol, isOn: transactions.allSatisfy { $0.accountChoice.key == account.key }) {
                    model.setAccount(account, of: transactions, undoManager: undoManager)
                }
            }
        }
        .clickProbe("bulkAccount")
        .disabled(!canMove)
        .opacity(canMove ? 1 : 0.4)
        .help(canMove ? "Change Account" : "Deselect transfers to change this.")
    }

    private func dateButton(_ isCompact: Bool, _ canMove: Bool) -> some View {
        Group {
            if isCompact {
                IconButton(symbol: "calendar", help: String(localized: "Date"), isOn: showsCalendar) { showsCalendar.toggle() }
            } else {
                ActionChip(title: String(localized: "Date"), symbol: "calendar", isActive: showsCalendar) { showsCalendar.toggle() }
            }
        }
        .clickProbe("bulkDate")
        .floatingPanel(isPresented: $showsCalendar) {
            MoveToDayPanel(start: transactions.first?.wrappedDate ?? .now) { day in
                showsCalendar = false
                model.setDay(day, of: transactions, undoManager: undoManager)
            }
        }
        .disabled(!canMove)
        .opacity(canMove ? 1 : 0.4)
        .help(canMove ? "Change Date" : "Deselect transfers to change this.")
    }
}

/// A menu for everything selected: a chip with its name, or its icon alone where there's no room.
private struct BulkMenu: View {
    let title: String
    let symbol: String
    let isCompact: Bool
    let entries: () -> [MenuEntry]
    @State private var anchor: NSView?

    var body: some View {
        if isCompact {
            IconButton(symbol: symbol, help: title) { if let anchor { popUpMenu(entries(), below: anchor) } }
                .background(MenuAnchor(view: $anchor))
        } else {
            MenuChip(label: title, title: title, entries: entries) { DimeIcon(symbol, size: 16) }
        }
    }
}

/// A calendar that moves nothing until Set, since the arrow keys go through days on the way.
private struct MoveToDayPanel: View {
    let start: Date
    let onSet: (Date) -> Void
    @State private var day: Date?

    var body: some View {
        VStack(spacing: 0) {
            CalendarPicker(date: start, showsTime: false, onChange: { day = $0 }, onDone: { onSet(day ?? start) })
            Button { onSet(day ?? start) } label: { Text("Set").frame(maxWidth: .infinity) }
                .buttonStyle(PrimaryButtonStyle())
                .padding([.horizontal, .bottom], 12)
        }
        .fixedSize()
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
    /// In Upcoming, for the payment after this one: what's logged already stays as it is.
    var isNextPayment = false

    /// The menu bar's shortcuts reach here from every window. With Settings or a sheet in front, the rows behind it are
    /// left alone.
    private var isInFront: Bool { !inMenuBar || (NSApp.keyWindow != nil && NSApp.keyWindow === model.mainWindow) }

    private func act(_ change: () -> Void) {
        if isInFront { change() } else { NSSound.beep() }
    }

    private var undo: UndoManager? { inMenuBar ? NSApp.keyWindow?.undoManager : undoManager }
    private var single: Transaction? { transactions.count == 1 ? transactions.first : nil }

    /// The system checkmark is beside the category they all share already.
    private func categoryToggles(_ categories: [Category]) -> some View {
        ForEach(categories, id: \.objectID) { category in
            Toggle(isOn: Binding(
                get: { transactions.allSatisfy { $0.category?.objectID == category.objectID } },
                set: { _ in act { model.setCategory(category, of: transactions, upcoming: isNextPayment, undoManager: undo) } })) {
                Text("\(category.wrappedEmoji)  \(category.wrappedName)")
            }
        }
    }

    var body: some View {
        let categories = model.sharedCategories(for: transactions)
        Button { if let single { act { model.edit(single, upcoming: isNextPayment) } } } label: {
            Label("Edit", systemImage: "pencil")
        }
        .disabled(single.map { !TransactionForm.canEdit($0) } ?? true)
        Button { if let single { act { model.duplicate(single, undoManager: undo) } } } label: {
            Label("Duplicate", systemImage: "plus.square.on.square")
        }
        .keyboardShortcut("d", modifiers: .command)
        .disabled(single == nil || single?.isTransfer == true)
        Button { if let single { act { model.closeOpenRow?(); _ = model.data.addQuickAddTemplate(from: single) } } } label: {
            Label("Save as Quick Add Template", systemImage: "bolt")
        }
        .disabled(single == nil || single?.isTransfer == true || !model.data.canAddQuickAddTemplate)
        // Only where there's a repeat to stop. The menu bar's copy keeps its items, so it's dimmed there instead.
        // One that's still to come is deleted instead, which asks whether to stop.
        let canStop = single.map { $0.recurringType > 0 && $0.wrappedDate <= .now } ?? false
        if inMenuBar || canStop {
            Button { if let single { act { model.stopRecurring(single, undoManager: undo) } } } label: {
                Label("Stop Recurring", systemImage: "xmark")
            }
            .disabled(!canStop)
        }
        Divider()
        Menu {
            if !categories.isEmpty {
                ForEach(Array(model.categorySections(income: transactions.first?.income ?? false).enumerated()), id: \.offset) { _, section in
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
        Menu {
            ForEach(model.everydayChoices, id: \.key) { account in
                Toggle(isOn: Binding(
                    get: { transactions.allSatisfy { $0.accountChoice.key == account.key } },
                    set: { _ in act { model.setAccount(account, of: transactions, upcoming: isNextPayment, undoManager: undo) } })) {
                    Text(verbatim: account.name)
                }
            }
        } label: {
            Label("Account", systemImage: "creditcard")
        }
        .disabled(!model.canMove(transactions))
        Divider()
        deleteButton
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            // Menu shortcuts come before text fields: in one, ⌘⌫ keeps its usual meaning.
            if inMenuBar, NSApp.keyWindow?.firstResponder is NSText {
                NSApp.sendAction(#selector(NSResponder.deleteToBeginningOfLine(_:)), to: nil, from: nil)
            } else {
                act {
                    if isNextPayment, let single {
                        model.deleteNextPayment(of: single, undoManager: undo)
                    } else {
                        model.delete(transactions, undoManager: undo)
                    }
                }
            }
        } label: {
            Label(transactions.count > 1 ? "Delete \(transactions.count) Transactions" : "Delete", systemImage: "trash")
        }
        .keyboardShortcut(.delete, modifiers: .command)
        .disabled(transactions.isEmpty)
    }
}
