//
//  PlanPage.swift
//  DimeMac
//
//  What's left to spend. The overall budget comes first, with each category's part of it, then every budget, goal
//  and debt in the same columns. A budget opens in place to its last six periods and its settings.
//

import CoreData
import SwiftUI

struct PlanPage: View {
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @State private var budgetSheet: BudgetSheetRequest?
    /// The budget the delete confirmation is for.
    @State private var budgetToDelete: NSManagedObject?
    @State private var confirmsDelete = false
    @State private var newGoal: NewGoalRequest?
    @State private var opened: NSManagedObjectID?
    @State private var showsOverall = false
    @State private var cursor: NSManagedObjectID?
    private struct ContentKey: Equatable {
        let revision: Int
        let order: Int
    }
    @State private var memo = Memo<ContentKey, PlanContent>()
    /// Goes up when rows are dragged: their order is kept outside the store, so nothing else would change.
    @State private var order = 0
    @DMMetric private var rowHeight = DM.row
    @State private var newAnchor: NSView?
    @FocusState private var tableFocused: Bool

    var body: some View {
        let content = memo(ContentKey(revision: model.revision, order: order)) { PlanContent(model: model) }
        VStack(spacing: 0) {
            PageBar {
                PageTitle(title: "Plan")
            } trailing: {
                Button { if let newAnchor { showNewMenu(from: newAnchor) } } label: {
                    HStack(spacing: 5) {
                        DimeIcon("plus", size: 14)
                        Text("New")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .fixedSize()
                .background(MenuAnchor(view: $newAnchor))
                .accessibilityHint(Text("Opens a menu"))
                .accessibilityIdentifier("newPlan")
                .clickProbe("newPlan")
            }

            if content.isEmpty {
                EmptyState(symbol: "clock", title: String(localized: "Plan what you’ll spend"),
                           message: String(localized: "Set a limit for all your spending, or for one category, and Dime shows how much is left each day.")) {
                    Button("Set Overall Budget") { budgetSheet = .new(.overall) }.buttonStyle(PrimaryButtonStyle())
                    Button("Set Category Budget") { budgetSheet = .new() }.buttonStyle(SecondaryButtonStyle())
                }
            } else {
                GeometryReader { proxy in
                    let margin = DM.pageMargin
                    let columns = PlanColumns(width: proxy.size.width - margin * 2)
                    ScrollViewReader { scroller in
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 0) {
                                hero(content, isNarrow: !columns.showsMeter)
                                if !content.budgets.isEmpty { budgetTable(content, columns, scroller).padding(.top, 20) }
                                if !content.goals.isEmpty { goalTable(content, columns).padding(.top, 24) }
                            }
                            .overlayPreferenceValue(PaceNote.Key.self) { PaceNoteLayer(note: $0) }
                            .padding(.top, 4)
                            .padding(.horizontal, margin)
                            .padding(.bottom, 32)
                        }
                    }
                }
            }
        }
        .onAppear {
            if data.isStoreLoaded { data.updateBudgetDates() }
            DispatchQueue.main.async { tableFocused = true }
        }
        .sheet(item: $newGoal) { request in
            SavingsSheet(isDebt: request.isDebt).environmentObject(data).environmentObject(model)
        }
        .sheet(item: $budgetSheet) { request in
            BudgetSheet(request: request).environmentObject(data).environmentObject(model)
        }
        .confirmationDialog(deleteTitle, isPresented: $confirmsDelete, presenting: budgetToDelete) { budget in
            Button("Delete Budget", role: .destructive) {
                opened = nil
                data.delete(budget)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Your transactions stay as they are. This can’t be undone.")
        }
    }

    private func showNewMenu(from anchor: NSView) {
        var entries: [MenuEntry] = []
        if data.overallBudget == nil { entries.append(MenuEntry(title: String(localized: "Overall Budget")) { budgetSheet = .new(.overall) }) }
        let hasGroups = CategoryGroups.resolve(in: model.context, income: false).hasGroups
        entries.append(MenuEntry(title: hasGroups ? String(localized: "Category or Group Budget") : String(localized: "Category Budget")) { budgetSheet = .new() })
        entries.append(.separator)
        entries.append(MenuEntry(title: String(localized: "Goal")) { newGoal = NewGoalRequest(isDebt: false) })
        entries.append(MenuEntry(title: String(localized: "Debt")) { newGoal = NewGoalRequest(isDebt: true) })
        popUpMenu(entries, below: anchor)
    }

    private var deleteTitle: String {
        if let budget = budgetToDelete as? Budget, !budget.isDeleted {
            return String(localized: "Delete the ‘\(budget.wrappedName)’ budget?")
        }
        if let budget = budgetToDelete as? GroupBudget, !budget.isDeleted {
            return String(localized: "Delete the ‘\(budget.group?.wrappedName ?? "")’ budget?")
        }
        return String(localized: "Delete your overall budget?")
    }

    private func askToDelete(_ budget: NSManagedObject) {
        budgetToDelete = budget
        confirmsDelete = true
    }

    /// Keeps the order on this Mac, as the iPhone keeps its own.
    private func move<Item: Identifiable>(_ id: Item.ID, to index: Int, in items: [Item], list: String, object: (Item) -> NSManagedObject?) {
        guard let moved = items.first(where: { $0.id == id }) else { return }
        var ordered = items.filter { $0.id != id }
        ordered.insert(moved, at: min(max(index, 0), ordered.count))
        LocalOrder.save(ordered.compactMap(object), list: list)
        order += 1
    }

    @ViewBuilder private func moveButtons<Item: Identifiable>(_ item: Item, in items: [Item], list: String, object: @escaping (Item) -> NSManagedObject?) -> some View {
        if items.count > 1, let index = items.firstIndex(where: { $0.id == item.id }) {
            Button("Move Up") { move(item.id, to: index - 1, in: items, list: list, object: object) }.disabled(index == 0)
            Button("Move Down") { move(item.id, to: index + 1, in: items, list: list, object: object) }.disabled(index == items.count - 1)
        }
    }

    /// Edit and Delete, for a budget row's context menu and the overall budget's.
    @ViewBuilder private func budgetMenu(_ plan: PlanBudget) -> some View {
        let budget = plan.object
        Button("Show in Log") { model.showInLog(plan) }
        Divider()
        Button("Edit Budget") { budgetSheet = .edit(budget) }
        Divider()
        Button("Delete Budget", role: .destructive) { askToDelete(budget) }
    }

    // MARK: Left to spend

    @ViewBuilder private func hero(_ content: PlanContent, isNarrow: Bool) -> some View {
        if let overall = content.overall {
            let left = overall.total - overall.spent
            VStack(alignment: .leading, spacing: 0) {
                let isOpen = showsOverall
                HStack(spacing: 12) {
                    Text(verbatim: "\(overall.leftTitle) · \(content.title)").dmText(.body, .medium).foregroundStyle(DM.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                    IconButton(symbol: "chevron.down", help: isOpen ? String(localized: "Closes it") : String(localized: "Shows its history and settings"), isOn: isOpen) {
                        withAnimation(DMMotion.open) { showsOverall.toggle() }
                    }
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .clickProbe("overallHistory")
                }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    MoneyText(amount: left, currencyCode: model.mainCurrency, sign: left < 0 ? .expense : .none, weight: .semibold,
                              colour: left < 0 ? DM.over : DM.ink, style: .display)
                        .minimumScaleFactor(0.6)
                    Text(verbatim: overall.perDayText(currency: model.mainCurrency)).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1)
                }
                PaceMeter(budget: overall, segments: content.overallParts, currencyCode: model.mainCurrency, labelsToday: true)
                    .padding(.top, 20)
                HStack {
                    Text(verbatim: [String(localized: "\(MoneyText.string(overall.spent, currencyCode: model.mainCurrency)) spent"),
                                    overall.forecast(currency: model.mainCurrency)].compactMap { $0 }.joined(separator: " · "))
                    Spacer(minLength: 16)
                    LinkText(String(localized: "\(MoneyText.string(overall.total, currencyCode: model.mainCurrency, showCents: overall.total != overall.total.rounded())) overall budget"),
                             label: String(localized: "Edit Overall Budget")) {
                        budgetSheet = .edit(overall.object)
                    }
                }
                .dmText(.body)
                .foregroundStyle(DM.secondary)
                .lineLimit(1)
                .padding(.top, 10)
                if isOpen {
                    BudgetOpenDetail(budget: overall, isNarrow: isNarrow, onEdit: { budgetSheet = .edit(overall.object) }, onDelete: { askToDelete(overall.object) })
                        .clickProbe("overallOpen")
                        .padding(.top, 20)
                        .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
            .contextMenu { budgetMenu(overall) }
        } else {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("No overall budget").dmText(.heading)
                    Text("Set one limit for all your spending and see what’s left each day.").dmText(.body).foregroundStyle(DM.secondary)
                }
                Spacer(minLength: 0)
                Button("Set Overall Budget") { budgetSheet = .new(.overall) }.buttonStyle(SecondaryButtonStyle()).fixedSize()
            }
        }
    }

    // MARK: Budgets

    private func budgetTable(_ content: PlanContent, _ columns: PlanColumns, _ scroller: ScrollViewProxy) -> some View {
        VStack(spacing: 0) {
            columns.header("Budget", "Spent", "Budget", "Left", "Per day")
            ReorderableRows(items: content.budgets, rowHeight: rowHeight, open: opened) { id, index in
                move(id, to: index, in: content.budgets, list: "budgets") { $0.object as NSManagedObject }
            } row: { budget in
                BudgetTableRow(budget: budget, columns: columns, isOpen: opened == budget.id,
                               isCurrent: tableFocused && cursor == budget.id && opened != budget.id,
                               scroll: { scroller.scrollTo(budget.id, anchor: $0) },
                               onToggle: {
                                   tableFocused = true
                                   cursor = budget.id
                                   toggle(budget.id)
                               },
                               onEdit: { budgetSheet = .edit(budget.object) },
                               onDelete: { askToDelete(budget.object) })
                    .id(budget.id)
                    .contextMenu {
                        budgetMenu(budget)
                        if content.budgets.count > 1 { Divider() }
                        moveButtons(budget, in: content.budgets, list: "budgets") { $0.object as NSManagedObject }
                    }
            }
        }
        .padding(.horizontal, -DM.rowInset)
        .focusable()
        .focused($tableFocused)
        .focusEffectDisabled()
        .onKeyPress(.downArrow) { move(1, in: content.budgets, scroller) }
        .onKeyPress(.upArrow) { move(-1, in: content.budgets, scroller) }
        .onKeyPress(keys: [.return, .space]) { _ in
            guard let cursor else { return .ignored }
            toggle(cursor)
            return .handled
        }
        .onKeyPress(.escape) {
            guard opened != nil else { return .ignored }
            opened = nil
            return .handled
        }
        .onDeleteCommand {
            if let budget = content.budgets.first(where: { $0.id == cursor }) { askToDelete(budget.object) }
        }
    }

    private func toggle(_ id: NSManagedObjectID) {
        opened = opened == id ? nil : id
    }

    private func move(_ step: Int, in budgets: [PlanBudget], _ scroller: ScrollViewProxy) -> KeyPress.Result {
        guard !budgets.isEmpty else { return .ignored }
        let index = budgets.firstIndex { $0.id == cursor }.map { min(max($0 + step, 0), budgets.count - 1) } ?? 0
        cursor = budgets[index].id
        DispatchQueue.main.async { scroller.scrollTo(budgets[index].id) }
        return .handled
    }

    // MARK: Goals and debts

    private func goalTable(_ content: PlanContent, _ columns: PlanColumns) -> some View {
        VStack(spacing: 0) {
            columns.header("Goals and debts", "Paid in", "Target", "To go", "Monthly")
            goalRows(content.goals.filter { !$0.isDebt }, list: "goals", columns)
            goalRows(content.goals.filter(\.isDebt), list: "debts", columns)
        }
        .padding(.horizontal, -DM.rowInset)
    }
}

private extension PlanPage {
    /// Goals, or debts: each kind has an order of its own.
    func goalRows(_ goals: [PlanGoal], list: String, _ columns: PlanColumns) -> some View {
        ReorderableRows(items: goals, rowHeight: rowHeight) { id, index in
            move(id, to: index, in: goals, list: list) { $0.account }
        } row: { goal in
            GoalTableRow(goal: goal, columns: columns) {
                model.selectedAccountKey = goal.key
                model.page = .accounts
            }
            .contextMenu {
                Button("Show in Accounts") {
                    model.selectedAccountKey = goal.key
                    model.page = .accounts
                }
                if goals.count > 1 { Divider() }
                moveButtons(goal, in: goals, list: list) { $0.account }
            }
        }
    }
}

// MARK: - Content

/// A budget in its current period.
struct PlanBudget: Identifiable {
    let object: any RolloverBudget
    let name: String
    /// Nil for the overall budget and a group's.
    let emoji: String?
    let hex: String
    let type: Int16
    /// Its period now.
    let interval: DateInterval
    /// What can be spent: its amount plus anything carried over.
    let total: Double
    let spent: Double
    /// How much of the period has gone by the end of today, 0 to 1.
    let pace: Double
    /// Counting today.
    let daysLeft: Int
    /// What rolled over from before, in `total` already. Nil when it doesn't roll over.
    var carry: Double?
    /// For a group's budget, what each of its categories spent, largest first.
    var parts: [Part] = []

    struct Part: Identifiable {
        let id: NSManagedObjectID
        let name: String
        let emoji: String
        let hex: String
        let spent: Double
    }

    var isGroup: Bool { object is GroupBudget }

    var id: NSManagedObjectID { object.objectID }
    var left: Double { total - spent }
    var isOver: Bool { left < -0.004 }
    var share: Double { total > 0 ? spent / total : (spent > 0 ? 1 : 0) }
    var colour: Color { emoji == nil && !isGroup ? DM.ink : Color(dimeColour: hex) }
    var perDay: Double? { isOver || type == 1 ? nil : left / Double(daysLeft) }

    /// Beside the name, for the ones that don't follow the month.
    var periodNote: String? {
        switch type {
        case 1: return String(localized: "daily")
        case 2: return String(localized: "weekly")
        case 4: return String(localized: "yearly")
        default: return nil
        }
    }

    var periodName: String {
        switch type {
        case 1: return String(localized: "Every day")
        case 2: return String(localized: "Every week")
        case 4: return String(localized: "Every year")
        default: return String(localized: "Every month")
        }
    }

    var leftTitle: String {
        switch type {
        case 1: return String(localized: "Left to spend today")
        case 2: return String(localized: "Left to spend this week")
        case 4: return String(localized: "Left to spend this year")
        default: return String(localized: "Left to spend")
        }
    }

    /// "~$420 forecasted": what the period comes to if spending goes on as it has, by the iPhone's rule.
    func forecast(currency: String, now: Date = .now) -> String? {
        let elapsed = now.timeIntervalSince(interval.start) / interval.duration
        guard type != 1, spent > 0, elapsed > 0.02, elapsed < 1 else { return nil }
        let projected = spent / elapsed
        let money = MoneyText.string(projected < 10 ? projected : projected.rounded(), currencyCode: currency, showCents: projected < 10)
        return String(localized: "~\(money) forecasted")
    }

    /// "$500 budget + $20 = $520", when something rolled over.
    func carrySum(currency: String) -> String? {
        guard let carry, abs(carry) >= 0.005 else { return nil }
        func money(_ amount: Double) -> String { MoneyText.string(amount, currencyCode: currency, showCents: amount != amount.rounded()) }
        let sign = carry < 0 ? "−" : "+"
        let sum = (total < 0 ? "−" : "") + money(abs(total))
        return String(localized: "\(money(object.amount)) budget \(sign) \(money(abs(carry))) = \(sum)")
    }

    func perDayText(currency: String) -> String {
        if isOver { return String(localized: "Over budget, with \(daysLeft) days to go") }
        guard let perDay else { return "" }
        let money = MoneyText.string(perDay, currencyCode: currency)
        return daysLeft == 1 ? String(localized: "for the last day") : String(localized: "\(money) a day for \(daysLeft) days")
    }
}

extension MacModel {
    /// Opens the Log on what was spent of a budget this period, in an earlier one, or on one of its group's categories: the
    /// same days and accounts that the budget counts.
    func showInLog(_ budget: PlanBudget, category: NSManagedObjectID? = nil, during period: DateInterval? = nil) {
        let period = period ?? budget.interval
        var filters = Filters(accounts: DataController.resolvedAccounts(of: budget.object).keys ?? [])
        if let category = category ?? (budget.object as? Budget)?.category?.objectID {
            filters.categories = [.category(category)]
        } else if let group = (budget.object as? GroupBudget)?.group {
            filters.categories = [.group(group.objectID)]
        }
        let wanted: Span
        switch budget.type {
        case 1: wanted = .day
        case 2: wanted = .week
        case 4: wanted = .year
        default: wanted = .month
        }
        let back = min(offset(containing: period.start, span: wanted), 0)
        if interval(wanted, offset: back) == period {
            (span, offset) = (wanted, back)
        } else {
            // It starts on a day of its own.
            show(DayRange(period.start, period.end.addingTimeInterval(-1), calendar: calendar))
        }
        search = ""
        logFilters = filters
        select(nil)
        page = .log
    }
}

struct PlanGoal: Identifiable {
    let account: Account
    let isDebt: Bool
    let key: String
    let name: String
    let note: String?
    let symbol: String
    let currency: String
    let paid: Double
    let target: Double
    let left: Double
    let share: Double
    let monthly: Double?

    var id: String { key }
}

/// Everything Plan shows, worked out once and kept until the data changes.
@MainActor
struct PlanContent {
    let title: String
    let overall: PlanBudget?
    /// Each category's part of the overall budget, largest first.
    let overallParts: [Meter.Segment]
    let budgets: [PlanBudget]
    let goals: [PlanGoal]

    var isEmpty: Bool { overall == nil && budgets.isEmpty && goals.isEmpty }

    init(model: MacModel) {
        let data = model.data
        let calendar = model.calendar
        let today = calendar.startOfDay(for: .now)

        func make(_ budget: any RolloverBudget, end: Date, figures: MacModel.BudgetFigures, name: String, emoji: String?, hex: String) -> PlanBudget {
            let start = calendar.startOfDay(for: budget.startDate ?? .now)
            let days = max(1, calendar.dateComponents([.day], from: start, to: end).day ?? 1)
            let left = min(max(1, calendar.dateComponents([.day], from: today, to: end).day ?? 1), days)
            return PlanBudget(object: budget, name: name, emoji: emoji, hex: hex, type: budget.type,
                              interval: DateInterval(start: start, end: max(end, start.addingTimeInterval(1))), total: figures.total, spent: figures.spent,
                              pace: Double(days - left + 1) / Double(days), daysLeft: left, carry: figures.carry)
        }

        if let main = data.overallBudget {
            let overall = make(main, end: main.endDate, figures: model.figures(for: main), name: String(localized: "All spending"), emoji: nil, hex: "")
            self.overall = overall
            var parts: [String: Double] = [:]
            for transaction in data.results(for: data.fetchRequestForMainBudgetTransactions(budget: main)) {
                parts[transaction.wrappedColour + "|" + transaction.wrappedCategoryName, default: 0] += model.value(transaction)
            }
            overallParts = parts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map { key, value in
                Meter.Segment(share: overall.total > 0 ? value / overall.total : 0, colour: Color(dimeColour: String(key.prefix { $0 != "|" })))
            }
            title = PlanContent.title(from: main.startDate ?? .now, to: main.endDate, type: main.type, calendar: calendar)
        } else {
            overall = nil
            overallParts = []
            title = Date.now.formatted(.dateTime.month(.wide).year())
        }

        // In the order of the Categories list, a group's budget just before its first category's, unless they were dragged
        // into another.
        typealias Place = (order: Int64, isCategory: Int, created: Date)
        var places: [NSManagedObjectID: Place] = [:]
        let categoryBudgets = data.getAllBudgets().filter { $0.category != nil }.map { budget in
            places[budget.objectID] = (budget.category?.order ?? .max, 1, budget.dateCreated ?? .distantPast)
            return make(budget, end: budget.endDate, figures: model.figures(for: budget), name: budget.wrappedName, emoji: budget.wrappedEmoji, hex: budget.wrappedColour)
        }
        let groupBudgets = data.visibleGroupBudgets().map { entry -> PlanBudget in
            places[entry.budget.objectID] = (entry.members.first?.order ?? .max, 0, entry.budget.dateCreated ?? .distantPast)
            let result = model.figures(for: entry.budget, members: entry.members)
            var budget = make(entry.budget, end: entry.budget.endDate, figures: result.figures, name: entry.group.wrappedName, emoji: nil,
                              hex: entry.group.wrappedColour(members: entry.members))
            budget.parts = result.split.map { part in
                PlanBudget.Part(id: part.category.objectID, name: part.category.wrappedName, emoji: part.category.wrappedEmoji,
                                hex: part.category.wrappedColour, spent: part.spent)
            }
            return budget
        }
        let all = Dictionary((groupBudgets + categoryBudgets).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let inPlace = all.values.sorted { first, second in
            guard let left = places[first.id], let right = places[second.id] else { return false }
            return left < right
        }
        budgets = LocalOrder.sorted(inPlace.map { $0.object as NSManagedObject }, list: "budgets").compactMap { all[$0.objectID] }

        let converter = model.converter
        let currency = model.mainCurrency
        /// As dragged on this Mac, with the ones that are done last.
        func arranged(_ kind: AccountKind, _ list: String) -> [Account] {
            let accounts = LocalOrder.sorted(data.accounts(of: kind), list: list)
            let done = Set(accounts.filter { $0.isDone(using: converter) }.map(\.objectID))
            return accounts.filter { !done.contains($0.objectID) } + accounts.filter { done.contains($0.objectID) }
        }
        goals = arranged(.goal, "goals").map { account in
            let progress = account.goalProgress(using: converter)
            let note: String?
            if progress.repeatsMonthly {
                note = String(localized: "every month")
            } else if let deadline = progress.deadline {
                note = String(localized: "by \(deadline.formatted(.dateTime.month(.abbreviated).year(.twoDigits)))")
            } else {
                note = nil
            }
            return PlanGoal(account: account, isDebt: false, key: account.key, name: account.wrappedName, note: note, symbol: account.wrappedSymbol,
                            currency: account.currency(mainCurrency: currency), paid: progress.repeatsMonthly ? progress.savedThisMonth : progress.saved,
                            target: progress.target, left: progress.remaining, share: progress.share,
                            monthly: progress.repeatsMonthly ? progress.target : progress.perMonth)
        } + arranged(.debt, "debts").map { account in
            let status = account.debtStatus(using: converter)
            return PlanGoal(account: account, isDebt: true, key: account.key, name: account.wrappedName,
                            note: status.yearlyRate > 0 ? (status.yearlyRate / 100).formatted(.percent.precision(.fractionLength(0 ... 2))) : nil,
                            symbol: account.wrappedSymbol, currency: account.currency(mainCurrency: currency),
                            paid: max(status.borrowed - status.owed, 0), target: status.borrowed, left: max(status.owed, 0), share: status.paidShare,
                            monthly: status.payment > 0 ? status.payment : nil)
        }
    }

    /// "December 2026", or the days themselves when the budget's month doesn't start on the 1st.
    private static func title(from start: Date, to end: Date, type: Int16, calendar: Calendar) -> String {
        switch type {
        case 1: return start.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()).sentenceCased
        case 3 where calendar.component(.day, from: start) == 1: return start.formatted(.dateTime.month(.wide).year()).sentenceCased
        case 4 where calendar.ordinality(of: .day, in: .year, for: start) == 1: return start.formatted(.dateTime.year())
        default: return (start ..< max(end.addingTimeInterval(-1), start.addingTimeInterval(1))).formatted(Date.IntervalFormatStyle().month(.abbreviated).day())
        }
    }
}

/// What was spent in a budget's last six periods, oldest first.
struct BudgetHistory {
    struct Period: Identifiable {
        let id: Int
        let label: String
        let interval: DateInterval
        let spent: Double
        let isCurrent: Bool
    }

    let periods: [Period]
    /// Over the finished periods since the first transaction, or nil when there are none.
    let average: Double?
    /// How many of `counted` went over today's limit. Budgets don't remember what an earlier limit was.
    let over: Int
    let counted: Int

    /// The start of the period `back` before the one starting at `start`.
    static func start(_ back: Int, before start: Date, type: Int16, calendar: Calendar = .current) -> Date {
        switch type {
        case 1: return calendar.date(byAdding: .day, value: -back, to: start) ?? start
        case 2: return calendar.date(byAdding: .day, value: -7 * back, to: start) ?? start
        case 4: return calendar.date(byAdding: .year, value: -back, to: start) ?? start
        default: return monthlyBudgetStart(after: start, months: -back, calendar: calendar)
        }
    }

    @MainActor
    init(budget: PlanBudget, model: MacModel) {
        let current = budget.object.startDate ?? .now
        let starts = (0 ... 5).reversed().map { Self.start($0, before: current, type: budget.type) }
        // The same transactions the budget itself counts: its category and accounts, no transfers, no goal spending.
        var predicates = [
            NSPredicate(format: "%K >= %@ AND %K <= %@", #keyPath(Transaction.date), starts[0] as NSDate, #keyPath(Transaction.date), Date.now as NSDate),
            NSPredicate(format: "income = %d", false), TransferPredicate.excluded, budget.object.accountPredicate,
        ]
        if let category = (budget.object as? Budget)?.category {
            predicates.append(NSPredicate(format: "%K == %@", #keyPath(Transaction.category), category))
        } else if let budget = budget.object as? GroupBudget {
            // Its categories now: groups don't keep which ones they held before.
            predicates.append(CategoryGroups.transactionPredicate(members: budget.group?.members(in: model.context) ?? []))
        }
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        var totals = Array(repeating: 0.0, count: starts.count)
        for transaction in model.data.results(for: request) {
            if let index = starts.lastIndex(where: { $0 <= transaction.wrappedDate }) { totals[index] += model.value(transaction) }
        }
        let style: Date.FormatStyle
        switch budget.type {
        case 1: style = .dateTime.weekday(.abbreviated)
        case 2: style = .dateTime.month(.abbreviated).day()
        case 4: style = .dateTime.year()
        default: style = .dateTime.month(.abbreviated)
        }
        let ends = Array(starts.dropFirst()) + [max(budget.interval.end, current.addingTimeInterval(1))]
        periods = starts.indices.map { Period(id: $0, label: starts[$0].formatted(style), interval: DateInterval(start: starts[$0], end: max(ends[$0], starts[$0])), spent: totals[$0], isCurrent: $0 == starts.count - 1) }

        let first = model.firstTransactionDate ?? .now
        let used = starts.indices.filter { $0 == starts.count - 1 || starts[$0 + 1] > first }
        counted = used.count
        over = used.filter { totals[$0] > budget.total + 0.004 }.count
        let finished = used.dropLast()
        average = finished.isEmpty ? nil : finished.reduce(0) { $0 + totals[$1] } / Double(finished.count)
    }
}

// MARK: - Rows

/// The columns budgets, goals and debts share, so every amount on the page lines up.
struct PlanColumns {
    let showsMeter: Bool
    let showsLimit: Bool
    let showsPerDay: Bool
    private static let gap: CGFloat = 16

    init(width: CGFloat) {
        showsPerDay = width >= 700
        showsMeter = width >= 580
        showsLimit = width >= 440
    }

    func row<Name: View, Bar: View, Amount: View, Limit: View, Rest: View, PerDay: View>(
        name: Name, meter: Bar, amount: Amount, limit: Limit, rest: Rest, perDay: PerDay
    ) -> some View {
        HStack(spacing: Self.gap) {
            if showsMeter {
                name.frame(width: 180, alignment: .leading)
                meter.frame(minWidth: 40, maxWidth: .infinity, alignment: .leading)
            } else {
                name.frame(maxWidth: .infinity, alignment: .leading)
            }
            amount.frame(width: 88, alignment: .trailing)
            if showsLimit { limit.frame(width: 88, alignment: .trailing) }
            rest.frame(width: 104, alignment: .trailing)
            if showsPerDay { perDay.frame(width: 92, alignment: .trailing) }
        }
    }

    func header(_ name: LocalizedStringKey, _ amount: LocalizedStringKey, _ limit: LocalizedStringKey, _ rest: LocalizedStringKey,
                _ perDay: LocalizedStringKey) -> some View {
        row(name: Text(name), meter: Color.clear.frame(height: 1), amount: Text(amount), limit: Text(limit), rest: Text(rest), perDay: Text(perDay))
            .dmText(.detail, .medium)
            .lineLimit(1)
            .foregroundStyle(DM.secondary)
            .padding(.horizontal, DM.rowInset)
            .frame(height: 28)
            .padding(.bottom, 4)
            .accessibilityHidden(true)
    }
}

/// What the pace on a meter means, for the meter under the pointer. The page draws it, over everything: from inside a
/// row, the bars of the rows below were drawn on top of it.
private struct PaceNote {
    let meter: Anchor<CGRect>
    let pace: Double
    let verdict: String
    let detail: String

    struct Key: PreferenceKey {
        static var defaultValue: PaceNote? { nil }
        static func reduce(value: inout PaceNote?, nextValue: () -> PaceNote?) { value = value ?? nextValue() }
    }
}

private struct PaceNoteLayer: View {
    let note: PaceNote?
    @Environment(\.layoutDirection) private var direction

    private static let width: CGFloat = 244

    var body: some View {
        GeometryReader { proxy in
            if let note {
                let meter = proxy[note.meter]
                let start = direction == .rightToLeft ? proxy.size.width - meter.maxX : meter.minX
                // Centred on today, and never past the ends of the meter.
                let along = min(max(0, meter.width * CGFloat(note.pace) - Self.width / 2), max(0, meter.width - Self.width))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: note.verdict).dmText(.body, .semibold)
                    Text(verbatim: note.detail).dmText(.detail).foregroundStyle(DM.secondary)
                }
                // Longer languages take a second line rather than being cut off.
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(width: Self.width, alignment: .leading)
                .dmCard(floats: true)
                .padding(.leading, start + along)
                .offset(y: meter.maxY + 6)
                .transition(.opacity)
            }
        }
        .animation(DMMotion.hover, value: note?.verdict)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A budget's meter with today's pace on it, and what that means on hover.
private struct PaceMeter: View {
    let budget: PlanBudget
    var segments: [Meter.Segment]?
    let currencyCode: String
    var labelsToday = false
    @State private var isHovered = false

    var body: some View {
        // A daily budget is all today's: there's no pace to keep.
        let pace = budget.type == 1 ? nil : budget.pace
        Meter(segments: segments ?? [Meter.Segment(share: budget.share, colour: budget.colour)], pace: pace)
            .frame(maxWidth: .infinity, minHeight: Meter.paceHeight)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .overlay {
                GeometryReader { proxy in
                    if let pace {
                        let x = proxy.size.width * CGFloat(pace)
                        if labelsToday {
                            Text("Today").dmText(.detail).foregroundStyle(DM.secondary)
                                .frame(width: 60)
                                .padding(.leading, min(max(0, x - 30), proxy.size.width - 60))
                                .offset(y: -18)
                        }
                    }
                }
                .allowsHitTesting(false)
            }
            .anchorPreference(key: PaceNote.Key.self, value: .bounds) { meter in
                guard isHovered, let pace else { return nil }
                let even = MoneyText.string(budget.total * pace, currencyCode: currencyCode)
                return PaceNote(meter: meter, pace: pace, verdict: Self.verdict(budget, currencyCode: currencyCode),
                                detail: String(localized: "Even spending would be \(even) by today"))
            }
    }

    /// "$111.58 under pace", said on hover and by VoiceOver.
    static func verdict(_ budget: PlanBudget, currencyCode: String) -> String {
        let difference = budget.total * budget.pace - budget.spent
        let money = MoneyText.string(abs(difference), currencyCode: currencyCode)
        return difference >= 0 ? String(localized: "\(money) under pace") : String(localized: "\(money) over pace")
    }
}

private struct BudgetTableRow: View {
    let budget: PlanBudget
    let columns: PlanColumns
    let isOpen: Bool
    /// Where the keyboard is.
    let isCurrent: Bool
    let scroll: (UnitPoint?) -> Void
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @EnvironmentObject private var model: MacModel
    @State private var isHovered = false
    @DMMetric private var height = DM.row

    var body: some View {
        let currency = model.mainCurrency
        OpeningRow(isOpen: isOpen, item: budget, scroll: scroll) {
            Button(action: onToggle) {
                columns.row(name: nameCell, meter: PaceMeter(budget: budget, currencyCode: currency),
                            amount: MoneyText(amount: budget.spent, currencyCode: currency, style: .body),
                            limit: limitCell, rest: leftCell, perDay: perDayCell)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, DM.rowInset)
                    .frame(height: height)
                    .background(isCurrent ? DM.selection : (isHovered && !isOpen ? DM.hover : .clear),
                                in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                    .animation(DMMotion.hover, value: isCurrent)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .clickProbe("planRow")
            .focusable(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityHint(isOpen ? "Closes it" : "Shows its history and settings")
        } detail: { budget in
            VStack(spacing: 0) {
                ForEach(budget.parts) { part in BudgetPartLine(part: part, budget: budget, columns: columns) }
                BudgetOpenDetail(budget: budget, isNarrow: !columns.showsMeter, onEdit: onEdit, onDelete: onDelete)
                    .clickProbe("planOpen")
                    .padding(.leading, DM.rowInset + DM.tile + 12)
                    .padding(.trailing, DM.rowInset)
                    .padding(.top, 8)
                    .padding(.bottom, DM.rowInset + 4)
            }
        }
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .zIndex(isOpen ? 1 : 0)
    }

    private var nameCell: some View {
        HStack(spacing: 12) {
            if budget.isGroup { GroupTile(colour: budget.hex) } else { EmojiTile(emoji: budget.emoji ?? "", colour: budget.hex) }
            NameAndNote(name: budget.name, note: budget.periodNote)
        }
        // A long name is cut off. Only amounts shrink to fit.
        .minimumScaleFactor(1)
    }

    private var limitCell: some View {
        MoneyText(amount: budget.total, currencyCode: model.mainCurrency, colour: DM.secondary,
                  allowsCents: budget.total != budget.total.rounded(), style: .body)
    }

    private var leftCell: some View {
        MoneyText(amount: budget.left, currencyCode: model.mainCurrency, sign: budget.isOver ? .expense : .none, weight: .medium,
                  colour: budget.isOver ? DM.over : DM.ink, style: .body)
    }

    private var perDayCell: some View {
        let text = budget.perDay.map { MoneyText.string($0, currencyCode: model.mainCurrency) } ?? "—"
        return Text(verbatim: text).dmText(.body).foregroundStyle(DM.secondary)
    }

    private var spoken: String {
        let currency = model.mainCurrency
        let spent = MoneyText.string(budget.spent, currencyCode: currency)
        let total = MoneyText.string(budget.total, currencyCode: currency)
        let left = MoneyText.string(abs(budget.left), currencyCode: currency)
        let rest = budget.isOver ? String(localized: "\(left) over") : String(localized: "\(left) left")
        let name = budget.isGroup ? String(localized: "\(budget.name), group") : budget.name
        return "\(name), " + String(localized: "\(spent) of \(total)") + ", \(rest), " + PaceMeter.verdict(budget, currencyCode: currency)
    }
}

/// What one category spent of its group's budget, in the budget's own columns. Clicking shows it in the Log.
private struct BudgetPartLine: View {
    let part: PlanBudget.Part
    /// The group's budget: the bar is this category's share of it.
    let budget: PlanBudget
    let columns: PlanColumns
    @EnvironmentObject private var model: MacModel
    @State private var isHovered = false
    @DMMetric private var height: CGFloat = 32

    var body: some View {
        Button { model.showInLog(budget, category: part.id) } label: {
            columns.row(name: nameCell, meter: Meter(share: budget.total > 0 ? part.spent / budget.total : 0, colour: Color(dimeColour: part.hex)),
                        amount: MoneyText(amount: part.spent, currencyCode: model.mainCurrency, style: .body),
                        limit: Color.clear.frame(height: 1), rest: Color.clear.frame(height: 1), perDay: Color.clear.frame(height: 1))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, DM.rowInset - 2)
                .frame(height: height)
                .background(isHovered ? DM.hoverOnCard : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                .padding(.horizontal, 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .help("Show in Log")
        .accessibilityElement(children: .combine)
        .accessibilityHint("Show in Log")
    }

    private var nameCell: some View {
        HStack(spacing: 8) {
            EmojiTile(emoji: part.emoji, colour: part.hex, size: 20)
            Text(verbatim: part.name).dmText(.body).help(part.name)
        }
        // Under the group's name.
        .padding(.leading, DM.tile + 12)
    }
}

/// An open budget: its last six periods against today's limit, and its settings.
private struct BudgetOpenDetail: View {
    let budget: PlanBudget
    let isNarrow: Bool
    let onEdit: () -> Void
    let onDelete: () -> Void
    @EnvironmentObject private var model: MacModel
    @State private var memo = Memo<Int, BudgetHistory>()

    var body: some View {
        let history = memo(model.revision) { BudgetHistory(budget: budget, model: model) }
        let layout = isNarrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 32))
        layout {
            chart(history).frame(maxWidth: 420)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    chip(MoneyText.string(budget.object.amount, currencyCode: model.mainCurrency, showCents: budget.object.amount != budget.object.amount.rounded()), id: "editBudget")
                    chip(budget.periodName)
                    if budget.object.rolloverEnabled { chip(String(localized: "Carries over")) }
                    let accounts = DataController.resolvedAccounts(of: budget.object)
                    if !accounts.isAll { chip(BudgetAccountsField.title(accounts, choices: model.data.budgetAccountChoices)) }
                    Spacer(minLength: 8)
                    IconButton(symbol: MacPage.log.symbol, help: String(localized: "Show in Log")) { model.showInLog(budget) }
                        .clickProbe("budgetLog")
                    IconButton(symbol: "trash", help: String(localized: "Delete Budget"), action: onDelete)
                }
                Text(verbatim: summary(history)).dmText(.body).foregroundStyle(DM.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Every chip opens the budget's settings, where a change that affects what carries over is explained first.
    private func chip(_ title: String, id: String = "") -> some View {
        Button(action: onEdit) { ChipFace(title: title) { EmptyView() } }
            .buttonStyle(.plain)
            .help("Edit Budget")
            .accessibilityHint("Edits the budget")
            .accessibilityIdentifier(id)
    }

    private func chart(_ history: BudgetHistory) -> some View {
        let height: CGFloat = 96
        let highest = max(history.periods.map(\.spent).max() ?? 0, budget.total) * 1.08
        return HStack(alignment: .top, spacing: 12) {
            ForEach(history.periods) { period in
                HistoryBar(period: period, colour: budget.colour, height: height, highest: highest) { model.showInLog(budget, during: period.interval) }
            }
        }
        .overlay(alignment: .top) {
            if !history.periods.contains(where: { $0.spent > 0 }) {
                EmptyChartLabel(text: String(localized: "Nothing spent yet")).frame(height: height)
                    .allowsHitTesting(false)
            } else if highest > 0 {
                LimitLine().stroke(DM.ink, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])).frame(height: 1.5)
                    .padding(.top, height * CGFloat(1 - budget.total / highest))
                    .allowsHitTesting(false)
            }
        }
    }

    private struct LimitLine: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }

    /// Compares with today's limit and says so: budgets don't keep the limits they had before.
    private func summary(_ history: BudgetHistory) -> String {
        let limit = MoneyText.string(budget.total, currencyCode: model.mainCurrency, showCents: budget.total != budget.total.rounded())
        var lines = [budget.carrySum(currency: model.mainCurrency)].compactMap { $0 }
        // The overall budget has it on the page already.
        if !(budget.object is MainBudget), let forecast = budget.forecast(currency: model.mainCurrency) { lines.append(forecast) }
        if history.counted > 1 {
            lines.append(history.over == 0 ? String(localized: "Under \(limit) in all of the last \(history.counted) periods.")
                : String(localized: "Over \(limit) in \(history.over) of the last \(history.counted) periods."))
        }
        if let average = history.average {
            lines.append(String(localized: "Average \(MoneyText.string(average, currencyCode: model.mainCurrency)) before this one."))
        }
        return lines.isEmpty ? String(localized: "Its history shows here after the first period.") : lines.joined(separator: "\n")
    }
}

/// What was spent in one period. Clicking it shows that in the Log.
private struct HistoryBar: View {
    let period: BudgetHistory.Period
    let colour: Color
    let height: CGFloat
    let highest: Double
    let action: () -> Void
    @EnvironmentObject private var model: MacModel
    @State private var isHovered = false

    var body: some View {
        let amount = MoneyText.string(period.spent, currencyCode: model.mainCurrency)
        Button(action: action) {
            VStack(spacing: 6) {
                let shape = RoundedRectangle(cornerRadius: DM.barRadius, style: .continuous)
                ZStack(alignment: .bottom) {
                    shape.fill(isHovered ? DM.fillHoverOnCard : DM.trackOnCard)
                    if period.spent > 0, highest > 0 {
                        shape.fill(colour.opacity(period.isCurrent ? 1 : (isHovered ? 0.75 : 0.55)))
                            .frame(height: max(DM.barRadius * 2, height * CGFloat(period.spent / highest)))
                    }
                }
                .frame(height: height)
                Text(verbatim: period.label).dmText(.axis, period.isCurrent ? .bold : .medium)
                    .foregroundStyle(period.isCurrent || isHovered ? DM.ink : DM.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .help("\(period.label): \(amount)")
        .accessibilityLabel(period.label)
        .accessibilityValue(amount)
        .accessibilityHint("Show in Log")
        .clickProbe(period.isCurrent ? "budgetPeriodNow" : "budgetPeriod")
    }
}

private struct GoalTableRow: View {
    let goal: PlanGoal
    let columns: PlanColumns
    let onOpen: () -> Void
    @DMMetric private var height = DM.row

    var body: some View {
        Button(action: onOpen) {
            columns.row(name: nameCell, meter: Meter(share: goal.share), amount: money(goal.paid),
                        limit: targetCell.foregroundStyle(DM.secondary), rest: leftCell.fontWeight(.medium),
                        perDay: monthlyCell.foregroundStyle(DM.secondary))
                .dmText(.body)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, DM.rowInset)
                .frame(height: height)
                .rowBackground()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help("Show in Accounts")
        .accessibilityElement(children: .combine)
    }

    private var nameCell: some View {
        HStack(spacing: 12) {
            SymbolTile(symbol: goal.symbol)
            NameAndNote(name: goal.name, note: goal.note)
        }
        .minimumScaleFactor(1)
    }

    private static let nothing = Text(verbatim: "—")

    private var targetCell: Text { goal.target > 0 ? money(goal.target) : Self.nothing }

    private var leftCell: Text {
        guard goal.target > 0 else { return Self.nothing }
        return goal.left < 0.005 ? Text("Done") : money(goal.left)
    }

    private var monthlyCell: Text { goal.monthly.map { money($0) } ?? Self.nothing }

    private func money(_ amount: Double) -> Text {
        Text(verbatim: MoneyText.string(max(amount, 0), currencyCode: goal.currency, showCents: false))
    }
}

/// Quiet text that can be clicked, darkening under the pointer.
struct LinkText: View {
    let text: String
    let label: String
    let action: () -> Void
    @State private var isHovered = false

    init(_ text: String, label: String, action: @escaping () -> Void) {
        self.text = text
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(verbatim: text).foregroundStyle(isHovered ? DM.ink : DM.secondary).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(text)
    }
}

struct NewGoalRequest: Identifiable {
    let id = UUID()
    let isDebt: Bool
}

/// A row's name with its quieter note. When there isn't room for both, the name keeps the space and the note moves to the tooltip.
private struct NameAndNote: View {
    let name: String
    let note: String?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                title.fixedSize()
                if let note { Text(verbatim: note).dmText(.detail).foregroundStyle(DM.secondary).fixedSize() }
            }
            title
        }
        .help([name, note].compactMap { $0 }.joined(separator: ", "))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [name, note].compactMap { $0 }.joined(separator: ", ")))
    }

    private var title: some View { Text(verbatim: name).dmText(.body, .medium).lineLimit(1) }
}
