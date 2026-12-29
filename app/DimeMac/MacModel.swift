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
        case .log: return "Log"
        case .insights: return "Insights"
        case .plan: return "Plan"
        case .accounts: return "Accounts"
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

enum Span: Int, CaseIterable, Hashable {
    case week, month, year

    var component: Calendar.Component {
        switch self {
        case .week: return .weekOfYear
        case .month: return .month
        case .year: return .year
        }
    }

    var title: String {
        switch self {
        case .week: return "Week"
        case .month: return "Month"
        case .year: return "Year"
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

struct CategoryTotal: Identifiable {
    let id: NSManagedObjectID?
    let emoji: String
    let colour: String
    let name: String
    let total: Double
    /// A group's categories, largest first. Empty for a category.
    var members: [CategoryTotal] = []
    var isGroup: Bool { !members.isEmpty }
}

@MainActor
final class MacModel: ObservableObject {
    @Published var page: MacPage = .log
    /// Plan's Budgets (0) or Goals & debts (1) tab, kept here so it survives page switches.
    @Published var planTab = 0
    /// The Log and Insights account filter: nil is all accounts, otherwise an AccountChoice key.
    @Published var accountFilter: String?
    /// The Log's category filter, by category; nil is every category.
    @Published var categoryFilter: NSManagedObjectID? {
        didSet { if categoryFilter != nil { groupFilter = nil } }
    }
    /// The Log's filter to every category in a group. Only one of this and `categoryFilter` is set.
    @Published var groupFilter: NSManagedObjectID? {
        didSet { if groupFilter != nil { categoryFilter = nil } }
    }
    @Published var span: Span = .week
    @Published var offset = 0
    @Published var search = ""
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
    @Published var selectedAccountKey: String = AccountChoice.main.key
    /// What the person chose for the details panel and the sidebar. A narrow window hides them without changing
    /// these, so they come back when there's room again.
    @Published var showsInspector = true
    @Published var showsSidebar = true
    /// In full screen the traffic lights go to the menu bar, so page headers don't leave room for them.
    @Published var isFullScreen = false
    /// The main window's width, which decides whether the sidebar and details fit.
    @Published var windowWidth: CGFloat = 1280
    /// Shown by hand while the window was too narrow for them, until it's wide again.
    @Published private var sidebarPinned = false
    @Published private var inspectorPinned = false

    /// Below these widths the details panel, then the sidebar, step aside, so the Log keeps room to read.
    static let inspectorFits: CGFloat = 1000
    static let sidebarFits: CGFloat = 800

    var sidebarVisible: Bool { showsSidebar && (windowWidth >= Self.sidebarFits || sidebarPinned) }
    var inspectorVisible: Bool { showsInspector && (windowWidth >= Self.inspectorFits || inspectorPinned) }

    /// How much of the window the page has, beside the sidebar.
    var pageWidth: CGFloat { windowWidth - (sidebarVisible ? DM.sidebarWidth + 1 : 0) }
    /// Whether the page is too narrow for every control and full-width columns.
    var isPageNarrow: Bool { pageWidth < 820 }
    /// Narrower still, as when the sidebar is opened by hand in the smallest window.
    var isPageTiny: Bool { pageWidth < 600 }

    func toggleSidebar() {
        if sidebarVisible {
            if windowWidth < Self.sidebarFits { sidebarPinned = false } else { showsSidebar = false }
        } else {
            showsSidebar = true
            sidebarPinned = windowWidth < Self.sidebarFits
        }
    }

    func toggleInspector() {
        if inspectorVisible {
            if windowWidth < Self.inspectorFits { inspectorPinned = false } else { showsInspector = false }
        } else {
            showsInspector = true
            inspectorPinned = windowWidth < Self.inspectorFits
        }
    }

    func windowResized(to width: CGFloat) {
        guard abs(width - windowWidth) >= 1 else { return }
        windowWidth = width
        if width >= Self.sidebarFits { sidebarPinned = false }
        if width >= Self.inspectorFits { inspectorPinned = false }
    }
    @Published var editor: EditorRequest?
    /// How many main windows are open, so File > New can open one first when there's none.
    var openMainWindows = 0
    /// Bumped whenever the store changes, so pages read fresh numbers.
    @Published private(set) var revision = 0

    let data: DataController
    private var cancellables: Set<AnyCancellable> = []

    init(data: DataController) {
        self.data = data
        // `-macPage insights` (or log, plan, accounts, editor) opens on that page, for screenshots.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-macPage"), index + 1 < arguments.count {
            let name = arguments[index + 1]
            if let page = MacPage(rawValue: name) {
                self.page = page
            } else if name == "goals" {
                self.page = .plan
                self.planTab = 1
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
                } else {
                    selectFirstTransaction()
                }
            }
        }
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
        }
        if MacDemo.isRequested {
            data.whenStoreOpened {
                Task { @MainActor in MacDemo.seed(data) }
            }
        }
        NotificationCenter.default.publisher(for: .NSManagedObjectContextObjectsDidChange, object: data.container.viewContext)
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.revision += 1 }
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
        let current = calendar.dateInterval(of: span.component, for: now) ?? DateInterval(start: now, duration: 1)
        let start = calendar.date(byAdding: span.component, value: offset, to: current.start) ?? current.start
        return calendar.dateInterval(of: span.component, for: start) ?? current
    }

    func periodLabel(_ interval: DateInterval) -> String {
        let end = interval.end.addingTimeInterval(-1)
        switch span {
        case .week:
            let sameMonth = calendar.isDate(interval.start, equalTo: end, toGranularity: .month)
            let start = interval.start.formatted(.dateTime.month(.abbreviated).day())
            let finish = sameMonth ? end.formatted(.dateTime.day()) : end.formatted(.dateTime.month(.abbreviated).day())
            return "\(start) – \(finish)"
        case .month:
            return interval.start.formatted(.dateTime.month(.wide).year())
        case .year:
            return interval.start.formatted(.dateTime.year())
        }
    }

    /// Every label the period control can show, for sizing it to the widest: each month of this year in full, a
    /// week inside each month and one crossing into the next, and the year. Week labels use two-digit days.
    var periodLabelSamples: [String] {
        let year = calendar.component(.year, from: .now)
        var samples: [String] = [String(year)]
        for month in 1...12 {
            guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
                  let twentyFirst = calendar.date(from: DateComponents(year: year, month: month, day: 21)),
                  let twentyEighth = calendar.date(from: DateComponents(year: year, month: month, day: 28)),
                  let nextMonth = calendar.date(byAdding: .month, value: 1, to: first),
                  let crossing = calendar.date(byAdding: .day, value: 3, to: nextMonth) else { continue }
            samples.append(first.formatted(.dateTime.month(.wide).year()))
            let start = twentyFirst.formatted(.dateTime.month(.abbreviated).day())
            samples.append("\(start) – \(twentyEighth.formatted(.dateTime.day()))")
            let crossStart = twentyEighth.formatted(.dateTime.month(.abbreviated).day())
            samples.append("\(crossStart) – \(crossing.formatted(.dateTime.month(.abbreviated).day()))")
        }
        return Array(Set(samples)).sorted()
    }

    /// "This week", "Last month", or the period itself.
    var periodName: String {
        switch (span, offset) {
        case (.week, 0): return "This week"
        case (.week, -1): return "Last week"
        case (.month, 0): return "This month"
        case (.month, -1): return "Last month"
        case (.year, 0): return "This year"
        case (.year, -1): return "Last year"
        default: return periodLabel(interval())
        }
    }

    // MARK: Transactions

    /// Logged transactions in `interval`, newest first. Upcoming recurring ones aren't counted until their day.
    /// `transactions(in:)` narrowed to the account filter, for the Log and Insights.
    func filteredTransactions(in interval: DateInterval) -> [Transaction] {
        let all = transactions(in: interval)
        guard let key = accountFilter else { return all }
        return all.filter { $0.accountChoice.key == key }
    }

    var accountFilterName: String {
        guard let key = accountFilter else { return "All accounts" }
        return choice(forKey: key).name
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

    // MARK: Groups

    /// A type's categories as the iPhone's picker lists them: those in no group first, then each group's.
    func categorySections(income: Bool) -> [(group: CategoryGroup?, categories: [Category])] {
        let resolved = CategoryGroups.resolve(in: context, income: income)
        var ungrouped: [Category] = []
        var groups: [(group: CategoryGroup?, categories: [Category])] = []
        for row in resolved.rows {
            switch row {
            case let .category(category): ungrouped.append(category)
            case let .group(group, members): groups.append((group, members))
            }
        }
        return (ungrouped.isEmpty ? [] : [(nil, ungrouped)]) + groups
    }

    /// Menu lines for the categories of a type: those in no group, then each group under its name.
    func categoryMenuEntries(income: Bool, isOn: (Category) -> Bool, pick: @escaping (Category) -> Void) -> [MenuEntry] {
        var entries: [MenuEntry] = []
        for section in categorySections(income: income) {
            if let group = section.group {
                if !entries.isEmpty { entries.append(.separator) }
                entries.append(.header(group.wrappedName))
            }
            for category in section.categories {
                entries.append(MenuEntry(title: "\(category.wrappedEmoji)  \(category.wrappedName)", isOn: isOn(category)) { pick(category) })
            }
        }
        return entries
    }

    /// The group the Log is filtered to, while it can still be seen.
    var filteredGroup: (group: CategoryGroup, members: [Category])? {
        guard let id = groupFilter, let group = try? context.existingObject(with: id) as? CategoryGroup, !group.isGone else { return nil }
        let resolved = CategoryGroups.resolve(in: context, income: group.income)
        guard resolved.isVisible(group) else { return nil }
        return (group, resolved.members(of: group))
    }

    var hasCategoryFilter: Bool { categoryFilter != nil || groupFilter != nil }

    /// The category or group filter's name, for the Log's subtitle.
    var categoryFilterName: String? {
        if let categoryFilter { return (try? context.existingObject(with: categoryFilter) as? Category)?.wrappedName }
        return filteredGroup?.group.wrappedName
    }

    func clearCategoryFilter() {
        categoryFilter = nil
        groupFilter = nil
    }

    /// Whether a transaction passes the Log's category or group filter.
    func passesCategoryFilter(_ transaction: Transaction, group: (group: CategoryGroup, members: [Category])?) -> Bool {
        if let group {
            guard let category = transaction.category else { return false }
            return group.members.contains(category)
        }
        if groupFilter != nil { return false }
        return categoryFilter == nil || transaction.category?.objectID == categoryFilter
    }

    /// Totals by category, with each group's categories added up under the group, largest first.
    func groupedCategoryTotals(_ transactions: [Transaction], income: Bool = false) -> [CategoryTotal] {
        let totals = categoryTotals(transactions, income: income)
        let resolved = CategoryGroups.resolve(in: context, income: income)
        guard resolved.hasGroups else { return totals }
        var byID: [NSManagedObjectID: CategoryTotal] = [:]
        for total in totals { if let id = total.id { byID[id] = total } }
        var grouped: [CategoryTotal] = totals.filter { total in
            guard let id = total.id, let category = try? context.existingObject(with: id) as? Category else { return true }
            return resolved.group(of: category) == nil
        }
        for row in resolved.rows {
            guard case let .group(group, members) = row else { continue }
            let parts = members.compactMap { byID[$0.objectID] }.sorted { $0.total > $1.total }
            guard !parts.isEmpty else { continue }
            grouped.append(CategoryTotal(id: group.objectID, emoji: "", colour: group.wrappedColour(members: members),
                                         name: group.wrappedName, total: parts.reduce(0) { $0 + $1.total }, members: parts))
        }
        return grouped.sorted { $0.total > $1.total }
    }

    func categoryTotals(_ transactions: [Transaction], income: Bool = false) -> [CategoryTotal] {
        var totals: [NSManagedObjectID?: Double] = [:]
        var samples: [NSManagedObjectID?: Transaction] = [:]
        for transaction in transactions where counts(transaction) && transaction.income == income {
            let key = transaction.category?.objectID
            totals[key, default: 0] += value(transaction)
            samples[key] = transaction
        }
        return totals.map { key, total in
            let sample = samples[key]
            return CategoryTotal(id: key, emoji: sample?.category?.wrappedEmoji ?? "❓", colour: sample?.wrappedColour ?? "#8E8E93",
                                 name: sample?.category?.wrappedName ?? "Uncategorised", total: total)
        }
        .sorted { $0.total > $1.total }
    }

    // MARK: Budgets

    /// A budget this period: what can be spent (its amount plus anything rolled over), what was spent, and what's left.
    struct BudgetFigures {
        let total: Double
        let spent: Double
        var left: Double { total - spent }
        var isOver: Bool { spent > total }
    }

    func figures(for budget: Budget) -> BudgetFigures {
        let carry = data.rolloverCarryIn(for: budget, category: budget.category, at: budget.startDate ?? .now) ?? 0
        let total = budget.amount + carry
        // The leftover already counts the carry.
        return BudgetFigures(total: total, spent: total - data.budgetLeftover(budget: budget).value)
    }

    /// A group budget this period, and what each of its categories spent, largest first.
    func figures(for budget: GroupBudget, members: [Category]) -> (figures: BudgetFigures, split: [(category: Category, spent: Double)]) {
        let carry = data.rolloverCarryIn(for: budget, scope: .members(members), at: budget.startDate ?? .now) ?? 0
        let total = budget.amount + carry
        let transactions = data.results(for: data.fetchRequestForGroupBudgetTransactions(budget: budget, members: members))
        var spentBy: [NSManagedObjectID: Double] = [:]
        for transaction in transactions {
            if let category = transaction.category { spentBy[category.objectID, default: 0] += value(transaction) }
        }
        let split: [(category: Category, spent: Double)] = members.compactMap { member in spentBy[member.objectID].map { (category: member, spent: $0) } }.sorted { $0.spent > $1.spent }
        return (BudgetFigures(total: total, spent: total - data.groupBudgetLeftover(budget, members: members).value), split)
    }

    func figures(for budget: MainBudget) -> BudgetFigures {
        let carry = data.rolloverCarryIn(for: budget, category: nil, at: budget.startDate ?? .now) ?? 0
        let total = budget.amount + carry
        return BudgetFigures(total: total, spent: total - data.budgetLeftover(overallBudget: budget).value)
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

    /// Every account, goals and debts included, so a key from a goal or debt payment never falls back to Main.
    func choice(forKey key: String) -> AccountChoice {
        if let found = everydayChoices.first(where: { $0.key == key }) { return found }
        let others = (data.accounts(of: .goal) + data.accounts(of: .debt)).map(AccountChoice.account)
        return others.first { $0.key == key } ?? .main
    }

    func accountLabel(_ transaction: Transaction) -> String {
        if transaction.isTransfer, let legs = transaction.transferAccounts {
            return "\(legs.from?.name ?? "?") → \(legs.to?.name ?? "?")"
        }
        return transaction.accountName
    }

    func title(_ transaction: Transaction) -> String {
        if transaction.isTransfer, let title = transaction.transferTitle, transaction.wrappedNote.isEmpty {
            return title
        }
        return transaction.displayTitle
    }

    /// Selects the newest transaction of the period, so the details panel has something to show.
    func selectFirstTransaction() {
        select(transactions(in: interval()).first?.objectID)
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

    // MARK: Changes

    func duplicate(_ transaction: Transaction, undoManager: UndoManager? = nil) {
        let copy = data.newTransaction(note: transaction.wrappedNote, category: transaction.category, income: transaction.income,
                                       amount: transaction.wrappedAmount, currencyCode: transaction.currencyCode, account: transaction.account,
                                       date: .now, repeatType: 0, repeatCoefficient: 1, delay: false)
        select(copy.objectID)
        added([copy], undoManager: undoManager, actionName: "Duplicate")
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
    func edited(_ transaction: Transaction, before: ObjectSnapshot, inserted: [Transaction], undoManager: UndoManager?) {
        guard let undoManager else { return }
        let name = "Edit “\(title(transaction))”"
        let after = ObjectSnapshot(transaction)
        let added = inserted.map(ObjectSnapshot.init)
        undoManager.registerUndo(withTarget: self) { model in
            guard !transaction.isGone else { return }
            for occurrence in inserted where !occurrence.isGone { model.data.deleteTransaction(occurrence) }
            before.apply(to: transaction, in: model.context)
            model.data.save()
            model.select(transaction.objectID)
            undoManager.registerUndo(withTarget: model) { model in
                guard !transaction.isGone else { return }
                after.apply(to: transaction, in: model.context)
                let again = added.compactMap { $0.restore(in: model.context) as? Transaction }
                model.data.save()
                model.select(transaction.objectID)
                model.edited(transaction, before: before, inserted: again, undoManager: undoManager)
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
    /// new transaction.
    func delete(_ transactions: [Transaction], undoManager: UndoManager?, selectingAfter next: NSManagedObjectID? = nil,
                actionName: String? = nil) {
        let transactions = transactions.filter { !$0.isGone }
        guard !transactions.isEmpty else { return }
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
        let snapshots = objects.map { (ObjectSnapshot($0), picked.contains($0.objectID)) }
        let name = actionName ?? (transactions.count == 1 ? "Delete “\(title(transactions[0]))”" : "Delete \(transactions.count) Transactions")

        select(next.flatMap { picked.contains($0) ? nil : $0 })
        for transaction in transactions where !transaction.isGone {
            data.deleteTransaction(transaction)
        }
        data.save()

        undoManager?.registerUndo(withTarget: self) { model in
            var shown: [Transaction] = []
            for (snapshot, wasPicked) in snapshots {
                let object = snapshot.restore(in: model.context)
                if wasPicked, let transaction = object as? Transaction { shown.append(transaction) }
            }
            model.data.save()
            model.select(shown.first?.objectID)
            model.logSelection.selected = Set(shown.map(\.objectID))
            // Redo deletes them again.
            undoManager?.registerUndo(withTarget: model) { $0.delete(shown, undoManager: undoManager, actionName: actionName) }
            undoManager?.setActionName(name)
        }
        undoManager?.setActionName(name)
    }

    func setCategory(_ category: Category, of transaction: Transaction, undoManager: UndoManager? = nil) {
        setCategory(category, of: [transaction], undoManager: undoManager)
    }

    /// Gives them all this category as one step. Undo puts each one's own category back, and Redo applies it again.
    func setCategory(_ category: Category, of transactions: [Transaction], undoManager: UndoManager? = nil) {
        let transactions = transactions.filter { !$0.isGone && !$0.isTransfer }
        guard !transactions.isEmpty else { return }
        let previous = transactions.map { ($0, $0.category) }
        for transaction in transactions { transaction.category = category }
        data.save()
        undoManager?.registerUndo(withTarget: self) { model in
            for (transaction, old) in previous where !transaction.isGone {
                transaction.category = old.flatMap { $0.isGone ? nil : $0 }
            }
            model.data.save()
            undoManager?.registerUndo(withTarget: model) { model in
                guard !category.isGone else { return }
                model.setCategory(category, of: previous.map { $0.0 }, undoManager: undoManager)
            }
            undoManager?.setActionName("Change Category")
        }
        undoManager?.setActionName("Change Category")
    }
}

/// A deleted object's attributes and to-one relationships, to put it back on Undo with the same id, so other
/// devices see the same transaction return.
struct ObjectSnapshot {
    let entity: NSEntityDescription
    let values: [String: Any]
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

/// What the transaction editor opens for.
struct EditorRequest: Identifiable {
    let id = UUID()
    var editing: NSManagedObjectID?
    var income = false
    var transfer = false
}

/// Transactions as CSV, for Settings' export and Insights' share button.
enum DimeCSV {
    static func text(for transactions: [Transaction]) -> String {
        var lines = ["Date,Name,Category,Type,Amount,Currency,Account"]
        let formatter = ISO8601DateFormatter()
        for transaction in transactions {
            let currency = transaction.currencyCode ?? CurrencyConverter.currentMainCurrency()
            // As many decimals as the currency has: 3 for KWD, none for JPY.
            let digits = CurrencyDigits.fractionDigits(for: currency)
            let fields = [
                formatter.string(from: transaction.wrappedDate),
                transaction.wrappedNote,
                transaction.wrappedCategoryName,
                transaction.isTransfer ? "Transfer" : (transaction.income ? "Income" : "Expense"),
                String(format: "%.\(digits)f", transaction.wrappedAmount),
                currency,
                transaction.accountName,
            ]
            lines.append(fields.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }
}

/// Insights' share button: the period's transactions as a CSV file, through the system share menu.
struct ShareCSVButton: View {
    let fileName: String
    let transactions: () -> [Transaction]
    @State private var anchor: NSView?

    var body: some View {
        IconButton(symbol: "square.and.arrow.up", help: "Share as CSV") {
            guard let anchor else { return }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName + ".csv")
            do {
                try DimeCSV.text(for: transactions()).write(to: url, atomically: true, encoding: .utf8)
            } catch {
                NSSound.beep()
                return
            }
            NSSharingServicePicker(items: [url]).show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        }
        .background(MenuAnchor(view: $anchor))
        .clickProbe("share")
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
