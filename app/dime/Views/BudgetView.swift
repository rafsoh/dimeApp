//
//  BudgetView.swift
//  xpenz
//
//  Created by Rafael Soh on 20/5/22.
//

import CoreData
import Foundation
import SwiftUI

// MARK: - Tab

struct BudgetView: View {
    @FetchRequest(sortDescriptors: [
        SortDescriptor(\.dateCreated)
    ]) private var budgets: FetchedResults<Budget>
    @FetchRequest(sortDescriptors: []) private var mainBudget: FetchedResults<MainBudget>
    @FetchRequest(sortDescriptors: [SortDescriptor(\.dateCreated)]) private var groupBudgets: FetchedResults<GroupBudget>
    @FetchRequest(sortDescriptors: [], predicate: NSPredicate(format: "income = %d", false)) private var groups: FetchedResults<CategoryGroup>
    @FetchRequest(sortDescriptors: []) private var memberships: FetchedResults<GroupMembership>
    @FetchRequest(sortDescriptors: [SortDescriptor(\.order)], predicate: NSPredicate(format: "income = %d", false)) private var expenseCategories: FetchedResults<Category>

    @Environment(\.managedObjectContext) var moc
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.largeScreen) private var largeScreen
    @ObservedObject var dataController = DataController.shared


    @State private var newBudget = false
    @State private var toEdit: Budget?
    @State private var toDelete: Budget?
    @State private var toEditMain: MainBudget?
    @State private var toDeleteMain: MainBudget?
    @State private var detail: BudgetDetailRoute?
    @State private var refreshID = UUID()
    @StateObject private var reorder = ReorderState()

    /// Budgets, goals or debts. Remembered, so the tab opens where it was left.
    @AppStorage("planSection", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var section: PlanSection = .budgets
    @State private var newSavings: SavingsEditorView.Target?
    @State private var conversion: AccountConversion?
    @State private var savingsDetail: Account?

    private let didSave = NSManagedObjectContext.recordsDidSave

    private var resolvedGroups: CategoryGroups.Resolved {
        groups.isEmpty ? .empty : CategoryGroups.resolve(groups: Array(groups), categories: Array(expenseCategories), memberships: Array(memberships), income: false)
    }

    /// Category budgets and the budgets of groups that can be seen, in the order they were dragged into, if they
    /// were, else the order of the Categories list: a group's budget sits where the group does.
    private var orderedBudgets: [NSManagedObject] {
        LocalOrder.sorted(categoryOrderedBudgets, list: "budgets")
    }

    private var visibleGroupBudgets: [GroupBudget] {
        let resolved = resolvedGroups
        return groupBudgets.filter { budget in
            guard !budget.isGone, let group = budget.group, !group.isGone else { return false }
            return resolved.isVisible(group)
        }
    }

    private var categoryOrderedBudgets: [NSManagedObject] {
        let resolved = resolvedGroups
        func position(_ object: NSManagedObject) -> (Int64, Date) {
            switch object {
            case let budget as Budget:
                return (budget.category?.order ?? Int64.max, budget.dateCreated ?? .distantPast)
            case let budget as GroupBudget:
                let first = budget.group.map { resolved.members(of: $0) }?.first
                return (first?.order ?? Int64.max, budget.dateCreated ?? .distantPast)
            default:
                return (Int64.max, .distantPast)
            }
        }
        // A group budget goes just before a category budget at the same order: the group's row comes first.
        return (Array(budgets) as [NSManagedObject] + visibleGroupBudgets as [NSManagedObject]).sorted { lhs, rhs in
            let left = position(lhs), right = position(rhs)
            if left.0 != right.0 { return left.0 < right.0 }
            let leftGroup = lhs is GroupBudget, rightGroup = rhs is GroupBudget
            if leftGroup != rightGroup { return leftGroup }
            return left.1 < right.1
        }
    }

    var columns: [GridItem] {
        let count = PlanGrid.columnCount(dynamicTypeSize: dynamicTypeSize, largeScreen: largeScreen)
        return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
    }

    var body: some View {
        Group {
            switch section {
            case .budgets:
                budgetsPage
            case .goals:
                SavingsList(kind: .goal, detail: $savingsDetail)
            case .debts:
                SavingsList(kind: .debt, detail: $savingsDetail)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .tabHeader {
            PlanHeader(section: $section) {
                switch section {
                case .budgets:
                    newBudget = true
                case .goals:
                    newSavings = .new(.goal)
                case .debts:
                    newSavings = .new(.debt)
                }
            } onConvert: { picked in
                conversion = picked
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(Color.PrimaryBackground)
        .diagnosedSheet("savingsEditor", item: $newSavings) { target in
            SavingsEditorView(target: target)
        }
        #if DEBUG
        .onAppear {
            switch PlanScreenshot.value(after: "-planSection") {
            case "goals":
                section = .goals
            case "debts":
                section = .debts
            case "budgets":
                section = .budgets
            default:
                break
            }

            let kind: AccountKind = section == .debts ? .debt : .goal
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                if let editor = PlanScreenshot.value(after: "-planEditor") {
                    if editor == "new" {
                        newSavings = .new(kind)
                    } else if let account = PlanScreenshot.account(named: editor) {
                        newSavings = .edit(account)
                    }
                }
                if let account = PlanScreenshot.account(named: PlanScreenshot.value(after: "-planConvert")) {
                    conversion = AccountConversion(account: account, kind: kind)
                }
            }
        }
        #endif
        .sheet(item: $conversion) { conversion in
            AccountConversionSheet(conversion: conversion) {
                // Then straight on to its target, or its rate and payment.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    newSavings = .edit(conversion.account)
                }
            }
        }
        // The sheets go here, outside the header, as the budgets' always did: a sheet presented from under the
        // header's bar takes on the bar's setup, and the editors' bottom bars lose their frosted edge.
        .diagnosedSheet("newBudget", isPresented: $newBudget) {
            BrandNewBudgetView(overallBudgetCreated: !mainBudget.isEmpty)
        }
        .diagnosedSheet("editCategoryBudget", item: $toEdit) { budget in
            BrandNewBudgetView(overallBudgetCreated: !mainBudget.isEmpty, toEditBudget: budget)
        }
        .diagnosedSheet("editMainBudget", item: $toEditMain) { budget in
            BrandNewBudgetView(overallBudgetCreated: true, toEditMainBudget: budget)
        }
        .diagnosedSheet("deleteCategoryBudget", item: $toDelete) { budget in
            DeleteBudgetAlert(title: "Delete the '\(budget.wrappedName)' budget?") {
                delete(budget)
            }
        }
        .diagnosedSheet("deleteMainBudget", item: $toDeleteMain) { budget in
            DeleteBudgetAlert(title: "Delete your overall budget?") {
                delete(budget)
            }
        }
        .diagnosedSheet("budgetDetail", item: $detail) { route in
            BudgetDetailSheet(route: route)
                .environmentObject(dataController)
        }
        .sheet(item: $savingsDetail) { account in
            SavingsDetailSheet(account: account)
                .environmentObject(dataController)
        }
    }

    /// The budgets. Their sheets are on the page, outside its header.

    private var budgetsPage: some View {
        Group {
            if budgets.isEmpty && mainBudget.isEmpty && visibleGroupBudgets.isEmpty {
                EmptyStateView(systemImage: PlanSection.budgets.systemImage, title: "No budgets yet")
                    .tabBarClearance()
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        if let overall = mainBudget.first {
                            Button {
                                detail = .overall(overall)
                            } label: {
                                BudgetOverallCard(budget: overall)
                            }
                            .buttonStyle(InsightsCardButtonStyle())
                            // It stays at the top, so holding it opens its menu rather than dragging it.
                            .contextMenu {
                                editDeleteMenu {
                                    toEditMain = overall
                                } onDelete: {
                                    toDeleteMain = overall
                                }
                            }
                        }

                        if !budgets.isEmpty || !visibleGroupBudgets.isEmpty {
                            let resolved = resolvedGroups
                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(arrangedBudgets, id: \.objectID) { object in
                                    if let budget = object as? Budget {
                                        Button {
                                            detail = .category(budget)
                                        } label: {
                                            BudgetCategoryTile(budget: budget)
                                        }
                                        .buttonStyle(InsightsCardButtonStyle())
                                        .reorderCell(budget.objectID, group: "budgets", cornerRadius: 22, state: reorder)
                                    } else if let budget = object as? GroupBudget, let group = budget.group {
                                        Button {
                                            detail = .group(budget)
                                        } label: {
                                            BudgetGroupTile(budget: budget, group: group, members: resolved.members(of: group))
                                        }
                                        .buttonStyle(InsightsCardButtonStyle())
                                        .reorderCell(budget.objectID, group: "budgets", cornerRadius: 22, state: reorder)
                                    }
                                }
                            }
                            .padding(.top, mainBudget.isEmpty ? 0 : 12)
                        }
                    }
                    .id(refreshID)
                    .reorderContainer(reorder) { id in
                        budgetPreview(id)
                    } commit: { _, ids in
                        LocalOrder.save(ids.compactMap { id -> NSManagedObject? in
                            let object = moc.object(with: id)
                            return object is Budget || object is GroupBudget ? object : nil
                        }, list: "budgets")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                }
                .tabBarClearance()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            dataController.updateBudgetDates()
        }
        .onReceive(NotificationCenter.default.publisher(for: .tabOpened)) { opened in
            if opened.object as? String == "Budget" { dataController.updateBudgetDates() }
        }
        #if DEBUG
        .onAppear {
            // Accounts screenshots, removed before merging: `-accountsBudget detail` opens the budget limited
            // to an account, `edit` and `picker` the overall budget's editor, `new` and `categories` a new budget.
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "-accountsBudget"), index + 1 < arguments.count else { return }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                switch arguments[index + 1] {
                case "detail":
                    if let scoped = budgets.first(where: { $0.accountScope != nil }) {
                        detail = .category(scoped)
                    }
                case "edit", "picker":
                    toEditMain = mainBudget.first
                case "new", "categories", "amount":
                    newBudget = true
                default:
                    break
                }
            }
        }
        #endif
        .onReceive(didSave) { _ in
            refreshID = UUID()
        }
    }

    /// The budgets in their order, or as a drag has them.
    private var arrangedBudgets: [NSManagedObject] {
        reorder.arranged(orderedBudgets, in: "budgets")
    }

    /// A budget's card as it's lifted to drag it.
    private func budgetPreview(_ id: NSManagedObjectID) -> AnyView? {
        switch moc.object(with: id) {
        case let budget as Budget where !budget.isDeleted:
            return AnyView(BudgetCategoryTile(budget: budget))
        case let budget as GroupBudget where !budget.isDeleted:
            guard let group = budget.group else { return nil }
            return AnyView(BudgetGroupTile(budget: budget, group: group, members: resolvedGroups.members(of: group)))
        default:
            return nil
        }
    }

    func editDeleteMenu(onEdit: @escaping () -> Void, onDelete: @escaping () -> Void) -> some View {
        Group {
            Button(action: onEdit) {
                Label("Edit", systemImage: "pencil")
            }
            Button(role: .destructive, action: onDelete) {
                Label("Delete", systemImage: "trash")
            }
            .tint(.red)
        }
    }

    func delete(_ object: NSManagedObject) {
        withAnimation {
            dataController.delete(object)
        }
    }
}

// MARK: - Tab cells

struct BudgetOverallCard: View {
    @ObservedObject var budget: MainBudget
    @FetchRequest private var transactions: FetchedResults<Transaction>
    @FetchRequest private var rolloverTransactions: FetchedResults<Transaction>

    let period: BudgetPeriod
    let rollover: BudgetRollover?
    let formatter = BudgetFormatter.current

    init(budget: MainBudget) {
        self.budget = budget
        period = BudgetPeriod(type: Int(budget.type), start: budget.wrappedDate)
        rollover = BudgetRollover(budget)
        let accounts = budget.accountPredicate
        _transactions = FetchRequest(sortDescriptors: [], predicate: budgetPredicate(from: period.start, to: period.end, category: nil, accounts: accounts))
        _rolloverTransactions = FetchRequest(sortDescriptors: [], predicate: BudgetRollover.spendingPredicate(rollover, before: period.start, category: nil, accounts: accounts))
    }

    var body: some View {
        if budget.isGone {
            EmptyView()
        } else {
            let spending = transactions.total(using: .current())
            let carry = rollover?.carryIn(at: period.start, spentSinceAnchor: rolloverTransactions.total(using: .current()).value)
            let snapshot = BudgetSnapshot(amount: budget.amount, spent: spending.value, period: period, carryIn: carry)

            InsightsCard {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        // Styled like the category tiles' names, so the rollover icon sits the same way beside it.
                        Text("Overall")
                            .font(.app(.body, weight: .semibold))
                            .foregroundColor(Color.PrimaryText)
                            .lineLimit(1)
                            .accessibilityAddTraits(.isHeader)
                        if rollover != nil {
                            BudgetRolloverIcon()
                        }
                        Spacer(minLength: 8)
                        Text(snapshot.overallTrailing)
                            .font(.app(.subheadline, weight: .medium))
                            .foregroundColor(Color.SubtitleText)
                            .lineLimit(1)
                        if snapshot.isOver {
                            BudgetOverIcon()
                        }
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        BudgetAmountText(amount: snapshot.difference, font: .app(.largeTitle, weight: .semibold), formatter: formatter)
                            .layoutPriority(1)

                        Text(snapshot.overallAmountWord(formatter))
                            .font(.app(.body, weight: .medium))
                            .foregroundColor(Color.SubtitleText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .padding(.top, 6)

                    BudgetMeter(segments: budgetStripSegments(Array(transactions), denominator: max(snapshot.amount, snapshot.spent)), tick: snapshot.showsTick ? period.elapsed : nil, height: 14)
                        .padding(.top, 14)

                    snapshot.overallLine(formatter)
                        .font(.app(.subheadline, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .padding(.top, 12)

                    ConversionNote(report: spending.report)
                        .padding(.top, 4)
                }
                .padding(16)
            }
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the overall budget")
        }
    }
}

struct BudgetCategoryTile: View {
    @ObservedObject var budget: Budget
    @FetchRequest private var transactions: FetchedResults<Transaction>
    @FetchRequest private var rolloverTransactions: FetchedResults<Transaction>

    let period: BudgetPeriod
    let rollover: BudgetRollover?
    let formatter = BudgetFormatter.current

    init(budget: Budget) {
        self.budget = budget
        period = BudgetPeriod(type: Int(budget.type), start: budget.wrappedDate)
        rollover = BudgetRollover(budget)
        let accounts = budget.accountPredicate
        // A category still syncing, or deleted, counts nothing rather than everything.
        let scope = budget.category.map(BudgetScope.category) ?? .members([])
        _transactions = FetchRequest(sortDescriptors: [], predicate: budgetPredicate(from: period.start, to: period.end, scope: scope, accounts: accounts))
        _rolloverTransactions = FetchRequest(sortDescriptors: [], predicate: BudgetRollover.spendingPredicate(rollover, before: period.start, scope: scope, accounts: accounts))
    }

    var body: some View {
        if budget.isGone {
            EmptyView()
        } else {
            let spending = transactions.total(using: .current())
            let carry = rollover?.carryIn(at: period.start, spentSinceAnchor: rolloverTransactions.total(using: .current()).value)
            let snapshot = BudgetSnapshot(amount: budget.amount, spent: spending.value, period: period, carryIn: carry)

            InsightsCard {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Text(budget.wrappedEmoji)
                            .font(.app(.body))
                        Text(budget.wrappedName)
                            .font(.app(.body, weight: .semibold))
                            .foregroundColor(Color.PrimaryText)
                            .lineLimit(1)
                        if rollover != nil {
                            BudgetRolloverIcon()
                        }

                        if snapshot.isOver {
                            Spacer(minLength: 4)
                            BudgetOverIcon()
                        }
                    }

                    BudgetAmountText(amount: snapshot.difference, font: .app(.title, weight: .semibold), formatter: formatter)
                        .padding(.top, 10)

                    ConversionNote(report: spending.report)

                    snapshot.tileSubtitle()
                        .font(.app(.subheadline, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    BudgetMeter(share: snapshot.share, colour: Color(hex: budget.wrappedColour), tick: snapshot.showsTick ? period.elapsed : nil, height: 14)
                        .padding(.top, 12)
                }
                .padding(EdgeInsets(top: 14, leading: 14, bottom: 16, trailing: 14))
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// A group's budget: the folder and the group's name, what's left, and the meter split by its categories' colours.
/// Tapping opens the group's detail, where each category's spending is listed.
struct BudgetGroupTile: View {
    @ObservedObject var budget: GroupBudget
    @ObservedObject var group: CategoryGroup
    let members: [Category]
    @FetchRequest private var transactions: FetchedResults<Transaction>
    @FetchRequest private var rolloverTransactions: FetchedResults<Transaction>

    let period: BudgetPeriod
    let rollover: BudgetRollover?
    let formatter = BudgetFormatter.current

    init(budget: GroupBudget, group: CategoryGroup, members: [Category]) {
        self.budget = budget
        self.group = group
        self.members = members
        period = BudgetPeriod(type: Int(budget.type), start: budget.wrappedDate)
        rollover = BudgetRollover(budget)
        let accounts = budget.accountPredicate
        _transactions = FetchRequest(sortDescriptors: [], predicate: budgetPredicate(from: period.start, to: period.end, scope: .members(members), accounts: accounts))
        _rolloverTransactions = FetchRequest(sortDescriptors: [], predicate: BudgetRollover.spendingPredicate(rollover, before: period.start, scope: .members(members), accounts: accounts))
    }

    var body: some View {
        if budget.isGone || group.isGone {
            EmptyView()
        } else {
            let spending = transactions.total(using: .current())
            let carry = rollover?.carryIn(at: period.start, spentSinceAnchor: rolloverTransactions.total(using: .current()).value)
            let snapshot = BudgetSnapshot(amount: budget.amount, spent: spending.value, period: period, carryIn: carry)
            let segments = groupBudgetSegments(Array(transactions), members: members, denominator: max(snapshot.amount, snapshot.spent))

            InsightsCard {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        GroupFolderIcon(tint: group.tint(members: members))
                        Text(group.wrappedName)
                            .font(.app(.body, weight: .semibold))
                            .foregroundColor(Color.PrimaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .accessibilityLabel(Text("\(group.wrappedName), group"))
                        if rollover != nil {
                            BudgetRolloverIcon()
                        }

                        if snapshot.isOver {
                            Spacer(minLength: 4)
                            BudgetOverIcon()
                        }
                    }

                    BudgetAmountText(amount: snapshot.difference, font: .app(.title, weight: .semibold), formatter: formatter)
                        .padding(.top, 10)

                    ConversionNote(report: spending.report)

                    snapshot.tileSubtitle()
                        .font(.app(.subheadline, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    BudgetMeter(segments: segments, tick: snapshot.showsTick ? period.elapsed : nil, height: 14)
                        .padding(.top, 12)
                }
                .padding(EdgeInsets(top: 14, leading: 14, bottom: 16, trailing: 14))
            }
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Detail sheet

enum BudgetDetailRoute: Identifiable {
    case overall(MainBudget)
    case category(Budget)
    case group(GroupBudget)

    /// The group's categories now, in list order.
    var members: [Category] {
        guard case let .group(budget) = self, let group = budget.group, let context = budget.managedObjectContext else { return [] }
        return group.members(in: context)
    }

    /// The spending the budget counts.
    var scope: BudgetScope {
        switch self {
        case .overall: return .overall
        case let .category(budget): return budget.category.map(BudgetScope.category) ?? .members([])
        case .group: return .members(members)
        }
    }

    var id: NSManagedObjectID {
        switch self {
        case let .overall(budget):
            return budget.objectID
        case let .category(budget):
            return budget.objectID
        case let .group(budget):
            return budget.objectID
        }
    }

    var object: NSManagedObject {
        switch self {
        case let .overall(budget):
            return budget
        case let .category(budget):
            return budget
        case let .group(budget):
            return budget
        }
    }

    var category: Category? {
        switch self {
        case .overall, .group:
            return nil
        case let .category(budget):
            return budget.category
        }
    }

    var isOverall: Bool {
        if case .overall = self { return true }
        return false
    }

    var isGroup: Bool {
        if case .group = self { return true }
        return false
    }

    /// Whether the detail lists spending by category: the overall budget and a group's.
    var showsBreakdown: Bool {
        if case .category = self { return false }
        return true
    }

    var amount: Double {
        switch self {
        case let .overall(budget):
            return budget.amount
        case let .category(budget):
            return budget.amount
        case let .group(budget):
            return budget.amount
        }
    }

    var budget: RolloverBudget {
        switch self {
        case let .overall(budget):
            return budget
        case let .category(budget):
            return budget
        case let .group(budget):
            return budget
        }
    }

    var accountPredicate: NSPredicate? {
        budget.accountPredicate
    }

    var rollover: BudgetRollover? {
        switch self {
        case let .overall(budget):
            return BudgetRollover(budget)
        case let .category(budget):
            return BudgetRollover(budget)
        case let .group(budget):
            return BudgetRollover(budget)
        }
    }

    var currentPeriod: BudgetPeriod {
        switch self {
        case let .overall(budget):
            return BudgetPeriod(type: Int(budget.type), start: budget.wrappedDate)
        case let .category(budget):
            return BudgetPeriod(type: Int(budget.type), start: budget.wrappedDate)
        case let .group(budget):
            return BudgetPeriod(type: Int(budget.type), start: budget.wrappedDate)
        }
    }
}

struct BudgetDetailSheet: View {
    let route: BudgetDetailRoute

    @FetchRequest private var earliest: FetchedResults<Transaction>
    @FetchRequest(sortDescriptors: []) private var mainBudget: FetchedResults<MainBudget>

    @Environment(\.managedObjectContext) var moc
    @Environment(\.dismiss) var dismiss
    @ObservedObject var dataController = DataController.shared
    @StateObject private var sheetManager = OverallTransactionManager()

    /// How many periods back from the current one the sheet shows.
    @State private var offset = 0
    @State private var refreshID = UUID()
    @State private var showEdit = false
    @State private var showDelete = false
    @State private var confirmedDelete = false
    private let didSave = NSManagedObjectContext.recordsDidSave

    init(route: BudgetDetailRoute) {
        self.route = route
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(keyPath: \Transaction.day, ascending: true)]
        request.fetchLimit = 1
        request.predicate = route.scope.predicate
        _earliest = FetchRequest(fetchRequest: request)
    }

    var period: BudgetPeriod {
        route.currentPeriod.shifted(by: -offset)
    }

    /// Whether the period `target` periods back can be shown; a past period counts once the one after it starts after the first transaction.
    func canReach(_ target: Int) -> Bool {
        guard target != offset else { return true }
        guard target >= 0 else { return false }
        guard target > 0 else { return true }
        let first = earliest.first?.day ?? Date.now
        return route.currentPeriod.shifted(by: 1 - target).start > first
    }

    var body: some View {
        if #available(iOS 16.0, *) {
            content
                .presentationDetents(SheetDetents.halfThenFull)
                .fullHeightSheetOnPad()
                .presentationDragIndicator(.hidden)
        } else {
            content
        }
    }

    var content: some View {
        ScrollView(showsIndicators: false) {
            if !route.object.isGone {
                BudgetDetailContent(route: route, period: period)
                    .id("\(period.start.timeIntervalSince1970)-\(refreshID)")
                    .padding(.top, 16)
                    .padding(.bottom, 24)
            }
        }
        .tabHeader {
            header
        }
        .bottomBar {
            if !route.object.isGone {
                GlassStepperCapsule(
                    previousLabel: stepLabels.previous,
                    nextLabel: stepLabels.next
                ) { step in
                    canReach(offset - step) ? route.currentPeriod.shifted(by: step - offset).rangeTitle : nil
                } onStep: { step in
                    guard canReach(offset - step) else { return }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        offset -= step
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 12)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sheetBackground()
        .background {
            DeleteTransactionAlert()
        }
        .diagnosedSheet("budgetEditTransaction", item: $sheetManager.toEdit.unlessDeleted, onDismiss: {
            sheetManager.toEdit = nil
        }) { transaction in
            EntryEditor(transaction: transaction)
        }
        .diagnosedSheet("budgetDetailEdit", isPresented: $showEdit) {
            switch route {
            case let .overall(budget):
                BrandNewBudgetView(overallBudgetCreated: true, toEditMainBudget: budget)
            case let .category(budget):
                BrandNewBudgetView(overallBudgetCreated: !mainBudget.isEmpty, toEditBudget: budget)
            case let .group(budget):
                BrandNewBudgetView(overallBudgetCreated: !mainBudget.isEmpty, toEditGroupBudget: budget)
            }
        }
        .diagnosedSheet("budgetDetailDelete", isPresented: $showDelete, onDismiss: deleteIfConfirmed) {
            DeleteBudgetAlert(title: deleteTitle) {
                confirmedDelete = true
            }
        }
        .environmentObject(sheetManager)
        .onReceive(didSave) { _ in
            refreshID = UUID()
        }
        .sideBarSheet {
            SideBarCloseItem { dismiss() }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    menuItems
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            }
        }
    }

    var header: some View {
        HStack(spacing: 8) {
            GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                dismiss()
            }
            .hiddenInSideBar()

            Spacer()

            Menu {
                menuItems
            } label: {
                Image(systemName: "ellipsis")
                    .font(.app(.body, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .glassBackground(in: Circle(), tint: .glassTint)
            .accessibilityLabel("More")
            .hiddenInSideBar()
        }
        .frame(height: 44)
        .overlay {
            title
                .font(.app(.title3, weight: .semibold))
                .foregroundColor(Color.PrimaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 56)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    @ViewBuilder var menuItems: some View {
        Button {
            showEdit = true
        } label: {
            Label("Edit Budget", systemImage: "pencil")
        }
        Button(role: .destructive) {
            showDelete = true
        } label: {
            Label("Delete Budget", systemImage: "trash")
        }
        .tint(.red)
    }

    var title: Text {
        switch route {
        case .overall:
            return Text("Overall budget")
        case let .category(budget):
            return Text("\(budget.wrappedEmoji) \(budget.wrappedName)")
        case let .group(budget):
            return Text(budget.group?.wrappedName ?? "")
        }
    }

    var deleteTitle: LocalizedStringKey {
        switch route {
        case .overall:
            return "Delete your overall budget?"
        case let .category(budget):
            return "Delete the '\(budget.wrappedName)' budget?"
        case let .group(budget):
            return "Delete the '\(budget.group?.wrappedName ?? "")' budget?"
        }
    }

    var stepLabels: (previous: LocalizedStringKey, next: LocalizedStringKey) {
        switch period.type {
        case 1:
            return ("Previous day", "Next day")
        case 2:
            return ("Previous week", "Next week")
        case 4:
            return ("Previous year", "Next year")
        default:
            return ("Previous month", "Next month")
        }
    }

    func deleteIfConfirmed() {
        guard confirmedDelete else { return }
        let object = route.object
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            withAnimation {
                dataController.delete(object)
            }
        }
    }
}

struct BudgetDetailContent: View {
    let route: BudgetDetailRoute
    let period: BudgetPeriod
    let formatter = BudgetFormatter.current

    @FetchRequest private var periodTransactions: FetchedResults<Transaction>
    @FetchRequest private var rolloverTransactions: FetchedResults<Transaction>
    @FetchRequest<Transaction> private var list: FetchedResults<Transaction>

    let rollover: BudgetRollover?
    /// A group budget's categories, read once.
    let members: [Category]

    init(route: BudgetDetailRoute, period: BudgetPeriod) {
        self.route = route
        self.period = period
        rollover = route.rollover
        let accounts = route.accountPredicate
        let members = route.members
        self.members = members
        let scope = route.isGroup ? BudgetScope.members(members) : route.scope
        _rolloverTransactions = FetchRequest(sortDescriptors: [], predicate: BudgetRollover.spendingPredicate(rollover, before: period.start, scope: scope, accounts: accounts))
        _periodTransactions = FetchRequest(sortDescriptors: [SortDescriptor(\.date)], predicate: budgetPredicate(from: period.start, to: period.end, scope: scope, accounts: accounts))
        _list = FetchRequest(sortDescriptors: [
            SortDescriptor(\.day, order: .reverse),
            SortDescriptor(\.date, order: .reverse)
        ], predicate: budgetPredicate(from: period.start, to: period.end, scope: scope, accounts: accounts))
    }

    var body: some View {
        let transactions = Array(periodTransactions)
        let spending = transactions.total(using: .current())
        let carry = rollover?.carryIn(at: period.start, spentSinceAnchor: rolloverTransactions.total(using: .current()).value)
        let snapshot = BudgetSnapshot(amount: route.amount, spent: spending.value, period: period, carryIn: carry)

        VStack(alignment: .leading, spacing: 32) {
            VStack(alignment: .leading, spacing: 4) {
                hero(snapshot, transactions: transactions)

                if let summary = rolloverSummary(snapshot) {
                    summary
                        .frame(maxWidth: .infinity)
                        .padding(.top, 10)
                }

                ConversionNote(report: spending.report)

                if let accounts = budgetAccountsSummary(route.budget) {
                    Text(accounts)
                        .font(.app(.footnote, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 6)
                }
            }
            .padding(.horizontal, 24)

            if route.showsBreakdown && !transactions.isEmpty {
                breakdown(transactions)
                    .padding(.horizontal, 8)
            }

            if period.type != 1 && snapshot.spent > 0 {
                spendingChart(snapshot, transactions: transactions)
                    .padding(.horizontal, 24)
            }

            if list.isEmpty {
                EmptyStateView(systemImage: "tray", title: "No transactions")
            } else {
                ListView(transactions: _list)
                    .environment(\.showsAccountNames, DataController.shared.accountCount() > 0)
                    .padding(.horizontal, 14)
            }
        }
    }

    func hero(_ snapshot: BudgetSnapshot, transactions: [Transaction]) -> some View {
        ArcRing(segments: ringSegments(snapshot, transactions: transactions), showsTrack: true, tick: snapshot.showsTick ? period.elapsed : nil) {
            BudgetAmountText(amount: snapshot.difference, font: .app(.title, weight: .semibold), formatter: formatter)

            Text(snapshot.overallAmountWord(formatter))
                .font(.app(.subheadline, weight: .medium))
                .foregroundColor(Color.SubtitleText)

            // Inside the ring, so it stays in view when the sheet is at half height.
            BudgetRolloverChip(snapshot: snapshot, formatter: formatter)
                .padding(.top, 6)
        }
        .accessibilityElement(children: .combine)
    }

    /// How the budget and what rolled in add up to what can be spent this period, under the ring.
    func rolloverSummary(_ snapshot: BudgetSnapshot) -> Text? {
        guard let carry = snapshot.carryIn, abs(carry) >= 0.005 else { return nil }
        let sign = carry < 0 ? "−" : "+"
        let total = (snapshot.amount < 0 ? "−" : "") + formatter.money(snapshot.amount)
        return Text(String(localized: "\(formatter.whole(snapshot.base)) budget \(sign) \(formatter.money(carry)) = \(total)"))
            .font(.app(.footnote, weight: .medium))
            .foregroundColor(Color.SubtitleText)
            .monospacedDigit()
    }

    /// The category budget's own colour, or the overall budget's budgeted categories then everything else.
    func ringSegments(_ snapshot: BudgetSnapshot, transactions: [Transaction]) -> [ArcRingSegment] {
        let shares: [BudgetMeterSegment]
        if let budget = categoryBudget {
            shares = [BudgetMeterSegment(id: "fill", share: snapshot.share, colour: Color(hex: budget.wrappedColour))]
        } else if case .group = route {
            shares = groupBudgetSegments(transactions, members: members, denominator: max(snapshot.amount, snapshot.spent))
        } else {
            shares = budgetStripSegments(transactions, denominator: max(snapshot.amount, snapshot.spent))
        }

        var cursor = 0.0
        return shares.filter { $0.share >= 0.005 }.map { segment in
            let start = cursor
            cursor = min(1, cursor + segment.share)
            return ArcRingSegment(id: segment.id, start: start, end: cursor, colour: segment.colour, label: "")
        }
    }

    var categoryBudget: Budget? {
        if case let .category(budget) = route {
            return budget
        }
        return nil
    }

    /// Spending per day (per month for a yearly budget), drawn like the category sheet in Insights,
    /// with the daily allowance and forecast underneath.
    func spendingChart(_ snapshot: BudgetSnapshot, transactions: [Transaction]) -> some View {
        let ends = period.bucketEnds
        let starts = [period.start] + ends.dropLast()
        let converter = CurrencyConverter.current()
        var values = [Date: Double]()
        var index = 0
        for (start, end) in zip(starts, ends) {
            var total = 0.0
            while index < transactions.count && transactions[index].wrappedDate < end {
                total += converter.amountInBreakdown(of: transactions[index].money)
                index += 1
            }
            values[start] = total
        }

        let elapsed = max(1, starts.filter { $0 <= Date.now }.count)
        let insightsFormatter = InsightsFormatter(layout: formatter.layout, showCents: formatter.showCents)
        let buckets = InsightsBucket.make(dates: starts, values: values, type: period.type - 1)
        let colour: Color
        if case let .group(budget) = route, let group = budget.group {
            colour = group.tint(members: members)
        } else {
            colour = categoryBudget?.category?.tokenColour ?? Color.PrimaryText
        }
        let forecast = period.isCurrent && snapshot.projected > snapshot.spent ? snapshot.projected : nil

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let chartLabel = snapshot.chartLabel(formatter) {
                    Text(chartLabel)
                }

                Spacer(minLength: 0)

                if let forecast {
                    Text(String(localized: "~\(formatter.approx(forecast)) forecasted"))
                }
            }
            .font(.app(.subheadline, weight: .medium))
            .foregroundColor(Color.SubtitleText)
            .lineLimit(1)
            .minimumScaleFactor(0.8)

            InsightsBarChart(buckets: buckets, average: snapshot.spent / Double(period.isCurrent ? elapsed : starts.count), colour: colour, formatter: insightsFormatter)
        }
    }

    func breakdown(_ transactions: [Transaction]) -> some View {
        let insightsFormatter = InsightsFormatter(layout: formatter.layout, showCents: formatter.showCents)

        return VStack(spacing: 0) {
            ForEach(InsightsCategoryTotal.make(from: transactions)) { total in
                InsightsCategoryRow(total: total, formatter: insightsFormatter)
            }
        }
    }
}

// MARK: - Delete

struct DeleteBudgetAlert: View {
    let title: LocalizedStringKey
    let onConfirm: () -> Void

    @Environment(\.dismiss) var dismiss

    var body: some View {
        ConfirmationSheet(title: title, message: "This action cannot be undone.") {
            ConfirmationDestructiveButton {
                dismiss()
                onConfirm()
            }

            ConfirmationCancelButton {
                dismiss()
            }
        }
    }
}
