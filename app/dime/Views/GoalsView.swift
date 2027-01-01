//
//  GoalsView.swift
//  dime
//
//  The Goals and Debts pages of the Budget tab, laid out like budgets: tiles, and a sheet for
//  each. Goals and debts are accounts (see Goals.swift); money goes in and comes out with transfers.
//

import CoreData
import Popovers
import SwiftUI

#if DEBUG
/// Launch arguments for screenshots of goals and debts. Remove before merging, with the other screenshot arguments.
/// `-planSection goals|debts` opens that page of the Budget tab; `-planDetail <name>` its sheet;
/// `-detailAction add|takeOut|pay|charge|everyday` a button or menu item on that sheet; `-planEditor new|<name>`
/// the editor, with `-editorFill` to fill in a new one and `-editorField amount|saved|deadline|rate|payment|reminder|timing`
/// to open one of its parts; `-planConvert <name>` the sheet that makes an everyday account a goal or debt.
enum PlanScreenshot {
    static func value(after flag: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    static func account(named name: String?) -> Account? {
        guard let name else { return nil }
        return DataController.shared.accounts().first { $0.wrappedName == name }
    }
}
#endif

// MARK: - Sections

/// What the Budget tab shows.
enum PlanSection: String, CaseIterable {
    case budgets, goals, debts

    var title: LocalizedStringKey {
        switch self {
        case .budgets:
            return "Budgets"
        case .goals:
            return "Goals"
        case .debts:
            return "Debts"
        }
    }

    var systemImage: String {
        switch self {
        case .budgets:
            return "chart.pie"
        case .goals:
            return "target"
        case .debts:
            return "creditcard"
        }
    }
}

/// The Budget tab's three pages, from the header's capsule. Picks like Insights' account menu: the tick moves, then
/// the menu closes.
struct PlanSectionMenu: View {
    let selected: PlanSection
    @Binding var showMenu: Bool
    let onSelect: (PlanSection) -> Void

    @State private var picked: PlanSection?

    var body: some View {
        GlassPopoverMenu {
            ForEach(PlanSection.allCases, id: \.self) { section in
                GlassPopoverRow(section.title, systemImage: section.systemImage, isSelected: (picked ?? selected) == section) {
                    pick(section)
                }
            }
        }
    }

    func pick(_ section: PlanSection) {
        guard section != (picked ?? selected) else {
            showMenu = false
            return
        }

        withAnimation(.easeIn(duration: 0.15)) {
            picked = section
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            showMenu = false
            withAnimation(.easeInOut(duration: 0.2)) {
                onSelect(section)
            }
        }
    }
}

/// The Plan tab's header: its title like Insights' and Settings', then a capsule that switches between the three
/// pages, like Insights' account menu, and New for the one showing.
struct PlanHeader: View {
    @Binding var section: PlanSection
    let onNew: () -> Void
    /// An everyday account to make a goal or debt.
    let onConvert: (AccountConversion) -> Void

    /// Everyday accounts, which New offers to make goals or debts.
    @FetchRequest(sortDescriptors: [SortDescriptor(\.order), SortDescriptor(\.dateCreated)], predicate: AccountKind.everyday.predicate) private var accounts: FetchedResults<Account>

    @State private var showSectionMenu = false

    /// Beside the iPad sidebar, a round + floats over the page for a new transaction, so this one says what it makes.
    @Environment(\.largeScreen) private var largeScreen

    private var labelsNew: Bool {
        largeScreen.sidebar != nil
    }

    var body: some View {
        TabHeader("Plan") {
            HStack(spacing: 8) {
                sectionMenu

                if section == .budgets || accounts.isEmpty {
                    if labelsNew {
                        Button(action: onNew) {
                            newPill
                        }
                        .buttonStyle(.plain)
                        .glassBackground(in: Capsule(), tint: .glassTint)
                    } else {
                        GlassIconButton(systemName: "plus", accessibilityLabel: newLabel, action: onNew)
                    }
                } else {
                    newMenu
                }
            }
        }
    }

    /// Budgets, Goals or Debts, and a menu of the three.
    var sectionMenu: some View {
        GlassCapsuleButton(section.title, trailingSystemImage: "chevron.up.chevron.down") {
            showSectionMenu = true
        }
        .fixedSize()
        .popover(present: $showSectionMenu, attributes: {
            $0.position = .absolute(
                originAnchor: .bottomRight,
                popoverAnchor: .topRight
            )
            $0.rubberBandingMode = .none
            $0.sourceFrameInset = UIEdgeInsets(top: 0, left: 0, bottom: -10, right: 0)
            $0.presentation.animation = .easeInOut(duration: 0.2)
            $0.dismissal.animation = .easeInOut(duration: 0.3)
            $0.dismissesOnTapOutside($showSectionMenu)
        }) {
            PlanSectionMenu(selected: section, showMenu: $showSectionMenu) { picked in
                section = picked
            }
        }
    }

    /// New, or an account the user already has, made a goal or debt.
    var newMenu: some View {
        let kind: AccountKind = section == .goals ? .goal : .debt

        return Menu {
            Button(action: onNew) {
                Label(newLabel, systemImage: "plus")
            }

            Section {
                ForEach(accounts, id: \.objectID) { account in
                    Button {
                        onConvert(AccountConversion(account: account, kind: kind))
                    } label: {
                        Label(account.wrappedName, systemImage: AccountIcons.displayable(account.wrappedSymbol))
                    }
                }
            } header: {
                kind == .goal ? Text("Make an Account a Goal") : Text("Make an Account a Debt")
            }
        } label: {
            if labelsNew {
                newPill
                    .glassBackground(in: Capsule(), tint: .glassTint)
            } else {
                Image(systemName: "plus")
                    .font(.app(.body, weight: .semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundColor(Color.PrimaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .glassBackground(in: Circle(), tint: .glassTint)
            }
        }
        .accessibilityLabel(newLabel)
    }

    /// "+ New Budget", "+ New Goal" or "+ New Debt", as a glass pill like the section menu beside it.
    private var newPill: some View {
        HStack(spacing: 6) {
            Image(systemName: "plus")
                .font(.app(.subheadline, weight: .semibold))
            Text(newLabel)
                .font(.app(.body, weight: .medium))
                .lineLimit(1)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .foregroundColor(Color.PrimaryText)
        .padding(.horizontal, 16)
        .frame(height: 44)
        .fixedSize()
        .contentShape(Capsule())
    }

    var newLabel: LocalizedStringKey {
        switch section {
        case .budgets:
            return "New Budget"
        case .goals:
            return "New Goal"
        case .debts:
            return "New Debt"
        }
    }
}

// MARK: - Lists

/// Every goal or every debt: a tile for each, then those put away.
struct SavingsList: View {
    let kind: AccountKind

    @ObservedObject var dataController = DataController.shared
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.largeScreen) private var largeScreen

    @FetchRequest private var accounts: FetchedResults<Account>

    /// Shown by the Plan page, which presents its sheets outside its header: one presented from under the header's bar
    /// takes on the bar's setup, and the sheet's own bottom bar then loses its frosted edge.
    @Binding var detail: Account?
    @State private var refreshID = UUID()
    @StateObject private var reorder = ReorderState()
    @Environment(\.managedObjectContext) private var moc
    private let didSave = NSManagedObjectContext.recordsDidSave

    init(kind: AccountKind, detail: Binding<Account?>) {
        self.kind = kind
        _detail = detail
        _accounts = FetchRequest(sortDescriptors: [SortDescriptor(\.order), SortDescriptor(\.dateCreated)], predicate: kind.predicate)
    }

    var columns: [GridItem] {
        let count = PlanGrid.columnCount(dynamicTypeSize: dynamicTypeSize, largeScreen: largeScreen)
        return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
    }

    /// Goals still saving up and debts still owed; once one is reached or paid off it moves under Done or Paid Off
    /// by itself, and back if money comes out of it or it's charged again.
    var split: (open: [Account], done: [Account]) {
        let converter = CurrencyConverter.current()
        // In the order they were dragged into on this device, if they were.
        let shown = LocalOrder.sorted(accounts.filter { !$0.isGone }, list: kind == .goal ? "goals" : "debts")
        var open: [Account] = []
        var done: [Account] = []
        for account in shown {
            if account.isDone(using: converter) {
                done.append(account)
            } else {
                open.append(account)
            }
        }
        return (open, done)
    }

    var body: some View {
        Group {
            if accounts.isEmpty {
                EmptyStateView(systemImage: kind == .goal ? PlanSection.goals.systemImage : PlanSection.debts.systemImage, title: kind == .goal ? "No goals yet" : "No debts yet")
                    .tabBarClearance()
            } else {
                let lists = split
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        if !lists.open.isEmpty {
                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(reorder.arranged(lists.open, in: "open"), id: \.objectID) { account in
                                    tile(account, group: "open")
                                }
                            }
                        }

                        if !lists.done.isEmpty {
                            (kind == .goal ? Text("goals-done-section") : Text("debts-paid-off-section"))
                                .font(.app(.subheadline, weight: .semibold))
                                .foregroundColor(Color.SubtitleText)
                                .textCase(.uppercase)
                                // In line with the page's title, which sits 30 from the edge.
                                .padding(.horizontal, 14)
                                .padding(.top, lists.open.isEmpty ? 4 : 28)
                                .padding(.bottom, 10)
                                .accessibilityAddTraits(.isHeader)

                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(reorder.arranged(lists.done, in: "done"), id: \.objectID) { account in
                                    tile(account, group: "done")
                                }
                            }
                        }
                    }
                    .id(refreshID)
                    // Goals still going and those reached each keep their own order, as do debts.
                    .reorderContainer(reorder) { id in
                        (moc.object(with: id) as? Account).map { AnyView(SavingsTile(account: $0)) }
                    } commit: { _, ids in
                        LocalOrder.save(ids.compactMap { moc.object(with: $0) as? Account }, list: kind == .goal ? "goals" : "debts")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                }
                .tabBarClearance()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onReceive(didSave) { _ in
            refreshID = UUID()
        }
        #if DEBUG
        .onAppear {
            guard let account = PlanScreenshot.account(named: PlanScreenshot.value(after: "-planDetail")), account.accountKind == kind else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                detail = account
            }
        }
        #endif
    }

    func tile(_ account: Account, group: String) -> some View {
        Button {
            detail = account
        } label: {
            SavingsTile(account: account)
        }
        .buttonStyle(InsightsCardButtonStyle())
        .reorderCell(account.objectID, group: group, cornerRadius: 22, state: reorder)
    }
}

/// A goal or debt, laid out like a budget's tile. Goals fill towards their target; debts fill as they're paid off.
struct SavingsTile: View {
    @ObservedObject var account: Account

    /// In the goal's or debt's own currency.
    var formatter: BudgetFormatter {
        BudgetFormatter.current.inCurrency(of: account)
    }

    var body: some View {
        if account.isGone {
            EmptyView()
        } else {
            let summary = SavingsSummary(account: account, formatter: formatter)

            InsightsCard {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        AccountIconView(symbol: account.wrappedSymbol)
                            .font(.app(.body, weight: .semibold))
                            .foregroundColor(Color.SubtitleText)

                        Text(account.wrappedName)
                            .font(.app(.body, weight: .semibold))
                            .foregroundColor(Color.PrimaryText)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)

                        if summary.isDone {
                            Spacer(minLength: 4)
                            Image(systemName: "checkmark.circle.fill")
                                .font(.app(.subheadline, weight: .semibold))
                                .foregroundColor(Color.IncomeGreen)
                                .accessibilityLabel(account.isGoal ? Text("Reached") : Text("Paid off"))
                        }
                    }

                    BudgetAmountText(amount: summary.amount, font: .app(.title, weight: .semibold), formatter: formatter)
                        .padding(.top, 10)

                    Text(summary.status)
                        .font(.app(.subheadline, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    BudgetMeter(share: summary.share, colour: summary.colour, tick: nil, height: 14)
                        .padding(.top, 12)
                }
                .padding(EdgeInsets(top: 14, leading: 14, bottom: 16, trailing: 14))
            }
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Detail sheet

/// One goal or debt: its ring, where it's heading, a way to put money in or take it out, and what's in it.
struct SavingsDetailSheet: View {
    @ObservedObject var account: Account

    @Environment(\.dismiss) var dismiss
    @ObservedObject var dataController = DataController.shared
    @StateObject private var sheetManager = OverallTransactionManager()

    @State private var refreshID = UUID()
    @State private var showEdit = false
    @State private var showDelete = false
    @State private var confirmedDelete = false
    @State private var entry: SavingsEntry?
    @State private var conversion: AccountConversion?
    private let didSave = NSManagedObjectContext.recordsDidSave

    /// In the goal's or debt's own currency.
    var formatter: BudgetFormatter {
        BudgetFormatter.current.inCurrency(of: account)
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
            if !account.isGone {
                VStack(spacing: 32) {
                    hero

                    actions
                        .padding(.horizontal, 24)

                    FilteredAccountView(account: .account(account))
                        .padding(.horizontal, 14)
                }
                .id(refreshID)
                .padding(.top, 16)
                .padding(.bottom, 24)
            }
        }
        .tabHeader {
            header
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sheetBackground()
        .background {
            DeleteTransactionAlert()
        }
        .sheet(item: $sheetManager.toEdit.unlessDeleted, onDismiss: {
            sheetManager.toEdit = nil
        }) { transaction in
            EntryEditor(transaction: transaction)
        }
        .sheet(item: $entry) { entry in
            switch entry {
            case let .transfer(from, to):
                TransactionView(transferFrom: from, to: to)
            case let .expense(choice):
                TransactionView(expenseIn: choice)
            }
        }
        .diagnosedSheet("editSavings", isPresented: $showEdit) {
            SavingsEditorView(target: .edit(account))
        }
        .sheet(item: $conversion) { conversion in
            AccountConversionSheet(conversion: conversion) {
                // It's not a goal or debt any more, so it leaves this page.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    dismiss()
                }
            }
        }
        .confirmationSheet(isPresented: $showDelete, title: deleteTitle, message: deleteMessage, onDismiss: deleteIfConfirmed) {
            confirmedDelete = true
        }
        .environmentObject(sheetManager)
        .onReceive(didSave) { _ in
            refreshID = UUID()
        }
        #if DEBUG
        .onAppear {
            let everyday = AccountPreferences.lastUsed(among: dataController.accounts(of: .everyday))
            let here = AccountChoice.account(account)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                switch PlanScreenshot.value(after: "-detailAction") {
                case "add", "pay":
                    entry = .transfer(from: everyday, to: here)
                case "takeOut":
                    entry = .transfer(from: here, to: everyday)
                case "charge":
                    entry = .expense(here)
                case "everyday":
                    conversion = AccountConversion(account: account, kind: .everyday)
                case "delete":
                    showDelete = true
                default:
                    break
                }
            }
        }
        #endif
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

    var hero: some View {
        let summary = SavingsSummary(account: account, formatter: formatter)
        let segments = summary.share >= 0.005 ? [ArcRingSegment(id: "fill", start: 0, end: summary.share, colour: summary.colour, label: "")] : []

        return VStack(spacing: 4) {
            ArcRing(segments: segments, showsTrack: true) {
                BudgetAmountText(amount: summary.amount, font: .app(.title, weight: .semibold), formatter: formatter)

                Text(summary.status)
                    .font(.app(.subheadline, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 24)
            }
            .accessibilityElement(children: .combine)

            if !summary.detail.isEmpty {
                Text(summary.detail)
                    .font(.app(.footnote, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
        }
        .padding(.horizontal, 24)
    }

    /// Goals take money in and out; debts take payments and new charges.
    var actions: some View {
        let everyday = AccountPreferences.lastUsed(among: dataController.accounts(of: .everyday))
        let here = AccountChoice.account(account)

        return HStack(spacing: 12) {
            if account.isGoal {
                actionButton("Add Money", systemImage: "plus", isPrimary: true) {
                    entry = .transfer(from: everyday, to: here)
                }
                actionButton("Take Out", systemImage: "minus", isPrimary: false) {
                    entry = .transfer(from: here, to: everyday)
                }
            } else {
                actionButton("Pay", systemImage: "arrow.down", isPrimary: true) {
                    entry = .transfer(from: everyday, to: here)
                }
                actionButton("Charge", systemImage: "plus", isPrimary: false) {
                    entry = .expense(here)
                }
            }
        }
    }

    func actionButton(_ title: LocalizedStringKey, systemImage: String, isPrimary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.app(.body, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundColor(isPrimary ? Color.LightIcon : Color.PrimaryText)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassBackground(in: Capsule(), tint: isPrimary ? Color.DarkBackground : Color.glassTint, fallback: isPrimary ? Color.DarkBackground : Color.SecondaryBackground)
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
            HStack(spacing: 6) {
                AccountIconView(symbol: account.wrappedSymbol)
                Text(account.wrappedName)
                    .lineLimit(1)
            }
            .font(.app(.title3, weight: .semibold))
            .foregroundColor(Color.PrimaryText)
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
            if account.isGoal {
                Label("Edit Goal", systemImage: "pencil")
            } else {
                Label("Edit Debt", systemImage: "pencil")
            }
        }

        Button {
            conversion = AccountConversion(account: account, kind: .everyday)
        } label: {
            Label("Make It an Everyday Account", systemImage: "wallet.bifold")
        }

        Button(role: .destructive) {
            showDelete = true
        } label: {
            if account.isGoal {
                Label("Delete Goal", systemImage: "trash")
            } else {
                Label("Delete Debt", systemImage: "trash")
            }
        }
        .tint(.red)
    }

    var deleteTitle: LocalizedStringKey {
        "Delete '\(account.wrappedName)'?"
    }

    var deleteMessage: LocalizedStringKey {
        LocalizedStringKey(SavingsDeletion.message(for: account))
    }

    func deleteIfConfirmed() {
        guard confirmedDelete else { return }
        let deleted = account
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            withAnimation {
                dataController.deleteAccount(deleted)
            }
        }
    }
}

/// What the detail sheet's buttons open the entry page with.
enum SavingsEntry: Identifiable {
    case transfer(from: AccountChoice, to: AccountChoice)
    case expense(AccountChoice)

    var id: String {
        switch self {
        case let .transfer(from, to):
            return "transfer-\(from.key)-\(to.key)"
        case let .expense(choice):
            return "expense-\(choice.key)"
        }
    }
}

// MARK: - Editor

/// Creates or edits a goal or debt, written as a sentence like the budget editor: "Save $3,000 by 1 Jun 2027,
/// starting with $500." or "I owe $6,900 at 6.9% a year, paying $310 a month."
struct SavingsEditorView: View {
    enum Target: Identifiable {
        case new(AccountKind)
        case edit(Account)

        var id: String {
            switch self {
            case let .new(kind):
                return "new-\(kind.rawValue)"
            case let .edit(account):
                return account.key
            }
        }
    }

    /// The parts of the sentence that open an editor at the bottom.
    private enum Field: Hashable {
        case amount, saved, deadline, rate, payment, reminder
    }

    /// The editor's two pages: first the name and icon, then the sentence.
    private enum Step: Hashable {
        case name, details
    }

    /// When a goal is for.
    private enum Timing: Hashable {
        case anyTime, byDate, everyMonth
    }

    /// A number typed on the keypad, with the keypad's own decimal state.
    private struct Entry {
        var value: Double = 0
        var isEditingDecimal = false
        var decimals: AssignedDecimal = .none
    }

    let target: Target

    @ObservedObject var dataController = DataController.shared
    @Environment(\.dismiss) var dismiss

    /// The goal's or debt's currency: every amount in the sentence is in it.
    @State private var currency: String
    @State private var showingCurrencies = false
    /// A currency picked while the sentence has amounts, waiting on whether to convert them to it.
    @State private var pendingCurrency: String?
    @State private var askingToConvert = false
    /// Whether the amounts were converted to the new currency, so the ones Dime keeps outside the sentence are too.
    @State private var convertedAmounts = false
    @AppStorage("numberEntryType", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var numberEntryType: Int = 1
    @AppStorage("keyboard", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var savedKeyboardHeight: Double = .init(UIScreen.main.bounds.height / 2.5)

    @State private var name: String
    @State private var pickedSymbol: String?
    @State private var originalDebtAmount: Double?
    @State private var amount: Entry
    @State private var saved: Entry
    @State private var rate: Entry
    @State private var payment: Entry
    @State private var timing: Timing
    @State private var deadline: Date
    /// The day of the month to be reminded on, or 0 for never.
    @State private var reminderDay: Int

    @State private var step: Step
    @State private var showingIcons = false
    @State private var nameFocusRequest = 0
    @State private var activeField: Field?
    @State private var showTimingMenu = false
    /// Small phones pick the deadline in a sheet, as the budget editor does its start date: the calendar doesn't fit under the sentence.
    @State private var showDeadlineSheet = false
    @State private var errorFields: Set<Field> = []
    @State private var shake = false

    @ScaledMetric(relativeTo: .title) private var sentenceSize: CGFloat = 27

    private let editorAnimation = Animation.spring(response: 0.38, dampingFraction: 0.86)
    private let bottomBarTopPadding: CGFloat = 20

    init(target: Target) {
        self.target = target

        let nextYear = Calendar.current.date(byAdding: .year, value: 1, to: Date.now) ?? Date.now
        let mainCurrency = CurrencyConverter.currentMainCurrency()

        switch target {
        case .new:
            _currency = State(initialValue: mainCurrency.uppercased())
            #if DEBUG
            // Screenshots of the sentence skip the name page.
            _step = State(initialValue: ProcessInfo.processInfo.arguments.contains("-editorFill") ? .details : .name)
            #else
            _step = State(initialValue: .name)
            #endif
            _name = State(initialValue: "")
            _amount = State(initialValue: Entry())
            _saved = State(initialValue: Entry())
            _rate = State(initialValue: Entry())
            _payment = State(initialValue: Entry())
            _timing = State(initialValue: .anyTime)
            _deadline = State(initialValue: nextYear)
            _reminderDay = State(initialValue: 0)
        case let .edit(account):
            _currency = State(initialValue: account.currency(mainCurrency: mainCurrency))
            _step = State(initialValue: .details)
            _reminderDay = State(initialValue: SavingsReminders.day(for: account) ?? 0)
            _name = State(initialValue: account.wrappedName)
            _pickedSymbol = State(initialValue: account.wrappedSymbol)
            _rate = State(initialValue: Self.entry(account.interestRate))
            _payment = State(initialValue: Self.entry(account.paymentAmount))
            _deadline = State(initialValue: account.targetDate ?? nextYear)

            if account.isDebt {
                let owed = -account.balance(using: DataController.shared.currencyConverter).value
                _originalDebtAmount = State(initialValue: max(owed, 0))
                _amount = State(initialValue: Self.entry(max(owed, 0)))
                _saved = State(initialValue: Entry())
                _timing = State(initialValue: .anyTime)
            } else {
                _amount = State(initialValue: Self.entry(account.targetAmount))
                _saved = State(initialValue: Self.entry(account.startingBalance))
                _timing = State(initialValue: account.repeatsMonthly ? .everyMonth : (account.targetDate == nil ? .anyTime : .byDate))
            }
        }
    }

    private static func entry(_ value: Double) -> Entry {
        let hasCents = value.truncatingRemainder(dividingBy: 1) != 0
        return Entry(value: value, isEditingDecimal: hasCents, decimals: hasCents ? .second : .none)
    }

    var kind: AccountKind {
        switch target {
        case let .new(kind):
            return kind
        case let .edit(account):
            return account.accountKind
        }
    }

    var editing: Account? {
        if case let .edit(account) = target {
            return account
        }
        return nil
    }

    var isDebt: Bool {
        kind == .debt
    }

    /// The icon picked here, or until one is, one that suits the name.
    var symbol: String {
        if let pickedSymbol {
            return pickedSymbol
        }
        let guessed = AccountIcons.guess(for: name)
        if guessed == AccountIcons.defaultSymbol {
            return isDebt ? "creditcard" : "star"
        }
        return guessed
    }

    var sentenceFont: Font {
        .app(size: min(sentenceSize, 33), weight: .semibold)
    }

    /// The keypad's box: the height the pad gives itself, so it fills the box and sits 20 under the bar's top and 15 over
    /// its bottom like the other pickers. The last keyboard's height, used before, could be taller than the pad and left
    /// it floating with extra space above and below.
    var editorHeight: CGFloat {
        KeyboardHeightCache.editorPadHeight(fallback: savedKeyboardHeight)
    }

    /// Small phones open the deadline's calendar in a sheet instead of inline, like the budget editor's start date.
    var calendarFitsInline: Bool {
        UIScreen.main.bounds.height >= 750
    }

    var deadlineRange: ClosedRange<Date> {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date.now)) ?? Date.now
        let later = calendar.date(byAdding: .year, value: 30, to: tomorrow) ?? tomorrow
        // An existing goal's deadline can have passed; it stays pickable.
        return min(tomorrow, deadline) ... later
    }

    // MARK: Body

    /// Laid out like the budget editor, with the header and the bottom bar on the page itself rather than on each step,
    /// so the bar keeps its glass and the sentence scrolls under it the same way. Only what's inside them changes
    /// between the two steps.
    var body: some View {
        ZStack(alignment: .top) {
            if step == .name {
                // Not in a scroll view: its spacers keep the name just above the keyboard, which a scroll view's own
                // keyboard avoidance would fight.
                namePage
                    .transition(.asymmetric(insertion: .move(edge: .leading), removal: .move(edge: .leading)).combined(with: .opacity))
            } else {
                GeometryReader { proxy in
                    ScrollView(showsIndicators: false) {
                        detailsPage
                            .frame(minHeight: proxy.size.height, alignment: .top)
                    }
                    .budgetScrollBounceBasedOnSize()
                    .bottomEditorGlass(activeField != nil)
                }
                .transition(.asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .trailing)).combined(with: .opacity))
            }
        }
        .tabHeader {
            header
                .padding(.top, 20)
                .padding(.horizontal, 20)
        }
        .bottomBar {
            Group {
                if step == .details {
                    if let activeField {
                        editor(activeField)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else {
                        primaryButton
                            .padding(.top, bottomBarTopPadding)
                            .padding(.bottom, 8)
                            .transition(.opacity)
                    }
                }
            }
            .padding(.horizontal, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(Color.PrimaryBackground)
        .modifier(TransactionSheetPresentation())
        .animation(editorAnimation, value: activeField)
        .animation(.easeInOut(duration: 0.2), value: timing)
        .diagnosedSheet("savingsDeadline", isPresented: $showDeadlineSheet) {
            BudgetStartDateSheet(date: $deadline, range: deadlineRange, title: "Deadline")
        }
        #if DEBUG
        .onAppear(perform: applyScreenshotArguments)
        #endif
        .sideBarSheet {
            SideBarCloseItem { dismiss() }
            // Beside close, as the page's own back button is beside the title.
            SideBarCloseItem(isBack: true, isShown: backAction != nil) {
                backAction?()
            }
        }
    }

    /// Back from the sentence to the name for a new one, or from the name to the sentence for one being edited.
    var backAction: (() -> Void)? {
        switch (step, editing == nil) {
        case (.details, true):
            return goToName
        case (.name, false):
            return goToDetails
        default:
            return nil
        }
    }

    /// Back where there's a step to go back to, otherwise close. On the Duo both are in the side bar instead.
    /// Only the name step has a title; the sentence goes back to it to change the name and icon.
    var header: some View {
        HStack {
            if let backAction {
                GlassIconButton(systemName: "chevron.left", accessibilityLabel: "Back", action: backAction)
                    .hiddenInSideBar()
            } else {
                GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                    dismiss()
                }
                .hiddenInSideBar()
            }

            Spacer()

            currencyToken
        }
        .frame(height: 44)
        .overlay {
            if step == .name {
                CategoryEditorTitle(title: title)
            }
        }
        .sheet(isPresented: $showingCurrencies, onDismiss: {
            if pendingCurrency != nil {
                askingToConvert = true
            }
        }) {
            CurrencyPickerSheet(currencyCode: pickedCurrency, mainCurrency: CurrencyConverter.currentMainCurrency())
        }
        .confirmationDialog(Text("Currency"), isPresented: $askingToConvert, titleVisibility: .hidden, presenting: pendingCurrency) { code in
            Button("Convert to \(code)") {
                convertAmounts(to: code)
            }
            Button("Keep the Same Amounts") {
                currency = code
                pendingCurrency = nil
            }
            Button("Cancel", role: .cancel) {
                pendingCurrency = nil
            }
        }
    }

    /// The picker's selection. A new currency while there are amounts asks whether to convert them, once the
    /// picker has closed; without a rate to convert with, they keep their numbers.
    private var pickedCurrency: Binding<String> {
        Binding(get: { currency }, set: { code in
            let code = code.uppercased()
            let hasAmounts = amount.value != 0 || saved.value != 0 || payment.value != 0
            if code != currency.uppercased(), hasAmounts,
               dataController.currencyConverter.rate(from: currency.uppercased(), to: code, on: .now) != nil {
                pendingCurrency = code
            } else {
                currency = code
            }
        })
    }

    /// Converts every amount in the sentence to `code` at the latest rate, rounded to its minor units.
    private func convertAmounts(to code: String) {
        defer { pendingCurrency = nil }
        guard let rate = dataController.currencyConverter.rate(from: currency.uppercased(), to: code, on: .now) else {
            currency = code
            return
        }
        let scale = pow(10, Double(CurrencyDigits.fractionDigits(for: code)))
        func converted(_ value: Double) -> Double { (value * rate * scale).rounded() / scale }

        amount = Entry(value: converted(amount.value))
        saved = Entry(value: converted(saved.value))
        payment = Entry(value: converted(payment.value))
        // What's owed comes from the debt's own transactions, so it stays "unchanged" unless it's edited.
        originalDebtAmount = originalDebtAmount.map(converted)
        currency = code
        convertedAmounts = true
    }

    /// The currency every amount is in. Tapping it lists every currency.
    private var currencyToken: some View {
        Button {
            showingCurrencies = true
        } label: {
            HStack(spacing: 4) {
                Text(currency)
                    .font(.app(.body, weight: .semibold))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.app(.caption, weight: .semibold))
            }
            .foregroundColor(Color.SubtitleText)
            .padding(.vertical, 11)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Currency") + Text(", ") + Text(currency))
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Name page

    /// The first step: an icon and a name, laid out like the account editor.
    var namePage: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 16)

            iconTile

            Text(isDebt ? "What are you paying off?" : "What are you saving for?")
                .font(.app(.body, weight: .medium))
                .foregroundColor(Color.SubtitleText)
                .multilineTextAlignment(.center)
                .padding(.top, 16)

            Spacer(minLength: 16)

            HStack(spacing: 10) {
                NormalTextField(text: $name, placeholder: isDebt ? String(localized: "Debt Name") : String(localized: "Goal Name"), autofocus: true, focusRequest: nameFocusRequest, action: next)
                    .foregroundColor(Color.PrimaryText)
                    .padding(.horizontal, 18)
                    .frame(height: 50)
                    .glassField(in: Capsule(), isFocused: !showingIcons)

                CategoryConfirmButton(systemImage: editing == nil ? "arrow.right" : "checkmark", accessibilityLabel: editing == nil ? "Next" : "Done", action: next)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
    }

    /// The icon, where a category has its emoji. Tapping it swaps the keyboard for every icon.
    private var iconTile: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)

        return Button {
            showingIcons = true
        } label: {
            AccountIconView(symbol: symbol)
                .font(.system(size: 38, weight: .medium))
                .foregroundColor(Color.PrimaryText)
                .frame(width: 96, height: 96)
                .glassField(in: shape, isFocused: showingIcons)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Icon"))
        .background {
            // Takes focus from the name, which swaps the keyboard for the icons; tapping the name swaps back.
            PickerKeyboard(isActive: $showingIcons, selection: symbol, onPick: { picked in
                pickedSymbol = picked
                // One icon to pick, so once it shows the icons give way to the name's keyboard.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    if showingIcons {
                        nameFocusRequest += 1
                    }
                }
            }) { selection, pick in
                AccountIconGrid(selection: selection, onPick: pick)
            }
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
    }

    /// Checks the name, then moves on to the sentence. A new one opens straight on its amount.
    func next() {
        switch dataController.accountNameCheck(name, editing: editing.map(AccountChoice.account)) {
        case .missingName:
            flagError(title: "Missing Name", image: "character.cursor.ibeam", fields: [])
            return
        case .duplicateName:
            flagError(title: "Duplicate Name", image: "character.cursor.ibeam", fields: [])
            return
        case .none:
            break
        }

        goToDetails()

        if editing == nil, amount.value == 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                withAnimation(editorAnimation) {
                    activeField = .amount
                }
            }
        }
    }

    private func goToDetails() {
        UIApplication.shared.endEditing()
        showingIcons = false
        withAnimation(editorAnimation) {
            step = .details
        }
    }

    private func goToName() {
        UIApplication.shared.endEditing()
        withAnimation(editorAnimation) {
            activeField = nil
            step = .name
        }
    }

    // MARK: Details page

    /// The second step: the sentence, after the name and icon picked first.
    var detailsPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            sentence

            if let hint {
                Text(hint)
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 20)
        .padding(.horizontal, 20)
    }

    #if DEBUG
    /// `-editorFill` fills in an example and opens on the sentence, `-editorField` opens one of its parts, and
    /// `-editorIcons` shows the icons on the name page.
    private func applyScreenshotArguments() {
        if editing == nil, ProcessInfo.processInfo.arguments.contains("-editorFill") {
            if isDebt {
                name = "Student loan"
                amount = Self.entry(DemoLocale.amount(8_400))
                rate = Entry(value: 4.5, isEditingDecimal: true, decimals: .first)
                payment = Self.entry(DemoLocale.amount(250))
                reminderDay = 20
            } else {
                name = "Wedding"
                amount = Self.entry(DemoLocale.amount(12_000))
                saved = Self.entry(DemoLocale.amount(1_500))
                timing = .byDate
                deadline = Calendar.current.date(byAdding: .month, value: 18, to: Date.now) ?? deadline
                reminderDay = 1
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if step == .details {
                UIApplication.shared.endEditing()
            }
            switch PlanScreenshot.value(after: "-editorField") {
            case "amount":
                activeField = .amount
            case "saved":
                activeField = .saved
            case "deadline":
                activeField = .deadline
            case "rate":
                activeField = .rate
            case "payment":
                activeField = .payment
            case "reminder":
                activeField = .reminder
            case "timing":
                showTimingMenu = true
            default:
                break
            }

            if ProcessInfo.processInfo.arguments.contains("-editorIcons") {
                showingIcons = true
            }
        }
    }
    #endif

    var title: LocalizedStringKey {
        switch (kind, editing == nil) {
        case (.debt, true):
            return "New Debt"
        case (.debt, false):
            return "Edit Debt"
        case (_, true):
            return "New Goal"
        default:
            return "Edit Goal"
        }
    }

    var primaryButton: some View {
        Button {
            submit()
        } label: {
            Text(primaryTitle)
                .font(.app(.headline))
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .contentShape(Capsule())
        }
        .whiteGlassButtonStyle()
    }

    var primaryTitle: LocalizedStringKey {
        if editing != nil {
            return "Save"
        }
        return isDebt ? "Add Debt" : "Add Goal"
    }

    // MARK: Sentence

    @ViewBuilder var sentence: some View {
        Group {
            if #available(iOS 16.0, *) {
                SentenceFlowLayout(spacing: 10, lineSpacing: 6) {
                    if isDebt {
                        lead("I owe").layoutValue(key: KeepWithNext.self, value: true)
                        token(.amount)
                        lead("at").layoutValue(key: KeepWithNext.self, value: true)
                        HStack(spacing: 0) {
                            token(.rate)
                            comma
                        }
                        lead("paying").layoutValue(key: KeepWithNext.self, value: true)
                        token(.payment).layoutValue(key: KeepWithNext.self, value: true)
                        lead("a month.")
                        lead("Remind me").layoutValue(key: KeepWithNext.self, value: true)
                        HStack(spacing: 0) {
                            reminderToken
                            fullStop
                        }
                    } else {
                        lead("goal-sentence-save").layoutValue(key: KeepWithNext.self, value: true)
                        token(.amount)
                        HStack(spacing: 0) {
                            timingToken
                            comma
                        }
                        lead("starting with").layoutValue(key: KeepWithNext.self, value: true)
                        HStack(spacing: 0) {
                            token(.saved)
                            fullStop
                        }
                        lead("Remind me").layoutValue(key: KeepWithNext.self, value: true)
                        HStack(spacing: 0) {
                            reminderToken
                            fullStop
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if isDebt {
                        clause("I owe") { token(.amount) }
                        clause("at") { token(.rate) }
                        clause("paying") { token(.payment) }
                        lead("a month.")
                    } else {
                        clause("goal-sentence-save") { token(.amount) }
                        timingToken
                        clause("starting with") { token(.saved) }
                    }
                    clause("Remind me") { reminderToken }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    func lead(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(sentenceFont)
            .foregroundColor(Color.PrimaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    func clause<Token: View>(_ text: LocalizedStringKey, @ViewBuilder token: () -> Token) -> some View {
        HStack(spacing: 10) {
            lead(text)
            token()
        }
    }

    var comma: some View {
        Text(",")
            .font(sentenceFont)
            .foregroundColor(Color.PrimaryText)
            .accessibilityHidden(true)
    }

    var fullStop: some View {
        Text(".")
            .font(sentenceFont)
            .foregroundColor(Color.PrimaryText)
            .accessibilityHidden(true)
    }

    private func token(_ field: Field) -> some View {
        let isFocused = activeField == field
        let value = entry(field).value
        let text = tokenText(field)

        return SentenceTokenButton(
            text: text,
            font: sentenceFont,
            foreground: value == 0 && !isFocused ? Color.SubtitleText : Color.PrimaryText,
            tint: nil,
            isFocused: isFocused,
            isError: errorFields.contains(field),
            shake: shake && errorFields.contains(field),
            accessibilityLabel: Text(accessibilityName(field)) + Text(", ") + Text(text),
            clear: isFocused && (value != 0 || entry(field).isEditingDecimal) ? { clear(field) } : nil
        ) {
            toggle(field)
        }
    }

    var reminderToken: some View {
        let isFocused = activeField == .reminder

        return SentenceTokenButton(
            text: reminderText,
            font: sentenceFont,
            foreground: reminderDay == 0 && !isFocused ? Color.SubtitleText : Color.PrimaryText,
            tint: nil,
            isFocused: isFocused,
            isError: false,
            shake: false,
            accessibilityLabel: Text("Remind me") + Text(", ") + Text(reminderText),
            clear: isFocused && reminderDay != 0 ? {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                reminderDay = 0
            } : nil
        ) {
            toggle(.reminder)
        }
        .accessibilityHint("A notification on this day every month")
    }

    var reminderText: String {
        guard reminderDay > 0 else {
            return String(localized: "never")
        }

        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        let day = formatter.string(from: NSNumber(value: reminderDay)) ?? "\(reminderDay)"
        return String(localized: "on the \(day)")
    }

    var timingToken: some View {
        SentenceTokenButton(
            text: timingText,
            font: sentenceFont,
            foreground: Color.PrimaryText,
            tint: nil,
            isFocused: activeField == .deadline,
            isError: false,
            shake: false,
            accessibilityLabel: Text("When") + Text(", ") + Text(timingText)
        ) {
            closeField {
                showTimingMenu = true
            }
        }
        .popover(present: $showTimingMenu, attributes: { popoverAttributes(&$0, present: $showTimingMenu) }) {
            GlassPopoverMenu {
                GlassPopoverRow("with no deadline", isSelected: timing == .anyTime) {
                    select(.anyTime)
                }
                GlassPopoverRow("by a date", isSelected: timing == .byDate) {
                    select(.byDate)
                }
                GlassPopoverRow("every month", isSelected: timing == .everyMonth) {
                    select(.everyMonth)
                }
            }
        }
    }

    var timingText: String {
        switch timing {
        case .anyTime:
            return String(localized: "with no deadline")
        case .byDate:
            return String(localized: "by \(deadline.formatted(.dateTime.day().month(.abbreviated).year()))")
        case .everyMonth:
            return String(localized: "every month")
        }
    }

    /// The budget editor's menus: under the token, and closed by a tap anywhere else.
    func popoverAttributes(_ attributes: inout Popover.Attributes, present: Binding<Bool>) {
        attributes.position = .absolute(originAnchor: .bottom, popoverAnchor: .top)
        attributes.rubberBandingMode = .none
        attributes.sourceFrameInset = UIEdgeInsets(top: 0, left: 0, bottom: -8, right: 0)
        attributes.presentation.animation = .easeInOut(duration: 0.2)
        attributes.dismissal.animation = .easeInOut(duration: 0.3)
        attributes.dismissesOnTapOutside(present)
    }

    private func accessibilityName(_ field: Field) -> LocalizedStringKey {
        switch field {
        case .amount:
            return isDebt ? "Owed" : "Amount"
        case .saved:
            return "Already saved"
        case .deadline:
            return "Deadline"
        case .rate:
            return "Interest"
        case .payment:
            return "Monthly payment"
        case .reminder:
            return "Remind me"
        }
    }

    private func tokenText(_ field: Field) -> String {
        let value = entry(field)

        if field == .rate {
            if activeField != .rate && value.value == 0 {
                return String(localized: "no interest")
            }
            return String(localized: "\(typed(value, field: field))% a year")
        }

        if activeField == field || value.value == 0 {
            return CurrencyLayout.of(currency).string(typed(value, field: field))
        }

        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        let digits = value.value.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 2
        formatter.minimumFractionDigits = digits
        formatter.maximumFractionDigits = digits
        return formatter.string(from: NSNumber(value: value.value)) ?? CurrencyLayout.of(currency).string(typed(value, field: field))
    }

    /// The number as it's being typed, like the budget editor's amount: the locale's decimal separator, no grouping,
    /// and the currency symbol where the locale puts it.
    private func typed(_ entry: Entry, field: Field) -> String {
        func number(_ fractionDigits: Int) -> String {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.usesGroupingSeparator = false
            formatter.minimumFractionDigits = fractionDigits
            formatter.maximumFractionDigits = fractionDigits
            return formatter.string(from: NSNumber(value: entry.value)) ?? "0"
        }

        if numberEntryType == 1 {
            return number(fractionDigits(field))
        }
        if entry.isEditingDecimal {
            switch entry.decimals {
            case .none:
                return number(0) + (Locale.current.decimalSeparator ?? ".")
            case .first:
                return number(1)
            case .second:
                return number(2)
            case .third:
                return number(3)
            }
        }
        return number(0)
    }

    /// The monthly amount a goal with a deadline needs, or when a debt ends.
    var hint: String? {
        let formatter = BudgetFormatter.current.inCurrency(currency)

        if isDebt {
            guard amount.value > 0, payment.value > 0 else { return nil }

            guard let projection = DebtProjection.make(owed: amount.value, yearlyRate: rate.value, payment: payment.value) else {
                return String(localized: "That payment doesn't cover the interest, so this debt won't go down.")
            }

            let date = projection.payoffDate().formatted(.dateTime.month(.wide).year())
            if projection.interest >= 1 {
                return String(localized: "Paid off around \(date), with about \(formatter.approx(projection.interest)) in interest.")
            }
            return String(localized: "Paid off around \(date).")
        }

        guard timing == .byDate, amount.value > 0 else { return nil }

        let progress = GoalProgress(saved: currentSaved, target: amount.value, deadline: deadline, repeatsMonthly: false, savedThisMonth: 0, now: .now)

        if progress.isReached {
            return String(localized: "Already saved.")
        }

        guard let perMonth = progress.perMonth else { return nil }
        return String(localized: "≈ \(formatter.approx(perMonth)) a month")
    }

    /// What's in the goal: what was already saved, plus what's been put in since.
    var currentSaved: Double {
        guard let editing else { return saved.value }
        return editing.balance(using: dataController.currencyConverter).value - editing.startingBalance + saved.value
    }

    // MARK: Bottom editors

    private func editor(_ field: Field) -> some View {
        ZStack {
            switch field {
            case .deadline:
                GlassDatePicker(selection: $deadline, in: deadlineRange, visibleWeeks: 5) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        guard activeField == .deadline else { return }
                        closeField()
                    }
                }
                .padding(.top, bottomBarTopPadding - 4)
                .padding(.bottom, 15)
                .transition(.opacity)
            case .reminder:
                BudgetDayGrid(selection: $reminderDay, title: { day in
                    let formatter = NumberFormatter()
                    formatter.numberStyle = .ordinal
                    return formatter.string(from: NSNumber(value: day)) ?? "\(day)"
                }) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        guard activeField == .reminder else { return }
                        closeField()
                    }
                }
                .withoutLastDay()
                .padding(.top, bottomBarTopPadding - 4)
                .padding(.bottom, 15)
                .transition(.opacity)
            default:
                NumberPad(
                    price: binding(field).value,
                    category: .constant(nil),
                    isEditingDecimal: binding(field).isEditingDecimal,
                    decimalValuesAssigned: binding(field).decimals,
                    fractionDigits: fractionDigits(field)
                ) {
                    commit(field)
                }
                .frame(height: editorHeight)
                .padding(.top, bottomBarTopPadding)
                .transition(.opacity)
            }
        }
    }

    /// Money takes the currency's cents, so yen types whole amounts; a rate always takes two places.
    private func fractionDigits(_ field: Field) -> Int {
        field == .rate ? 2 : CurrencyDigits.fractionDigits(for: currency)
    }

    private func entry(_ field: Field) -> Entry {
        switch field {
        case .amount, .deadline, .reminder:
            return amount
        case .saved:
            return saved
        case .rate:
            return rate
        case .payment:
            return payment
        }
    }

    private func binding(_ field: Field) -> Binding<Entry> {
        switch field {
        case .amount, .deadline, .reminder:
            return $amount
        case .saved:
            return $saved
        case .rate:
            return $rate
        case .payment:
            return $payment
        }
    }

    // MARK: Actions

    private func toggle(_ field: Field) {
        UIApplication.shared.endEditing()
        withAnimation(editorAnimation) {
            activeField = activeField == field ? nil : field
        }
    }

    private func closeField(then action: (() -> Void)? = nil) {
        if activeField != nil {
            withAnimation(editorAnimation) {
                activeField = nil
            }
            if let action {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: action)
            }
        } else {
            action?()
        }
    }

    private func select(_ newTiming: Timing) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        timing = newTiming

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            showTimingMenu = false

            if newTiming == .byDate {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    if calendarFitsInline {
                        withAnimation(editorAnimation) {
                            activeField = .deadline
                        }
                    } else {
                        showDeadlineSheet = true
                    }
                }
            }
        }
    }

    private func commit(_ field: Field) {
        if field == .amount && amount.value == 0 && originalDebtAmount == nil {
            flagError(title: "Missing Amount", image: "centsign.circle", fields: [.amount])
            return
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        closeField()
    }

    private func clear(_ field: Field) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        binding(field).wrappedValue = Entry()
    }

    private func flagError(title: String, image: String, fields: Set<Field>) {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        Toasts.shared.showProblem(title, systemImage: image)

        withAnimation(.easeOut(duration: 0.2)) {
            errorFields = fields
        }
        withAnimation(.easeInOut(duration: 0.1).repeatCount(5)) {
            shake = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            withAnimation(.easeInOut(duration: 0.1)) {
                shake = false
            }
            withAnimation(.easeOut(duration: 0.6)) {
                errorFields = []
            }
        }
    }

    func submit() {
        if editing?.isGone == true {
            flagError(title: isDebt ? "Debt Was Deleted" : "Goal Was Deleted", image: "trash", fields: [])
            return
        }

        switch dataController.accountNameCheck(name, editing: editing.map(AccountChoice.account)) {
        case .missingName:
            flagError(title: "Missing Name", image: "character.cursor.ibeam", fields: [])
            return
        case .duplicateName:
            flagError(title: "Duplicate Name", image: "character.cursor.ibeam", fields: [])
            return
        case .none:
            break
        }

        if amount.value == 0 && originalDebtAmount == nil {
            flagError(title: "Missing Amount", image: "centsign.circle", fields: [.amount])
            withAnimation(editorAnimation) {
                activeField = .amount
            }
            return
        }

        UINotificationFeedbackGenerator().notificationOccurred(.success)

        let saved: Account

        // First, so what's owed is worked out in the currency it was typed in.
        if let editing {
            dataController.setCurrency(currency, of: .account(editing), convertingStoredAmounts: convertedAmounts)
        }

        if isDebt {
            if let editing {
                dataController.updateDebt(editing, name: name, symbol: symbol, owed: amount.value == originalDebtAmount ? nil : amount.value, yearlyRate: rate.value, payment: payment.value)
                saved = editing
            } else {
                saved = dataController.addDebt(named: name, symbol: symbol, owed: amount.value, yearlyRate: rate.value, payment: payment.value)
            }
        } else {
            let date = timing == .byDate ? deadline : nil
            if let editing {
                dataController.updateGoal(editing, name: name, symbol: symbol, target: amount.value, repeatsMonthly: timing == .everyMonth, deadline: date, alreadySaved: self.saved.value)
                saved = editing
            } else {
                saved = dataController.addGoal(named: name, symbol: symbol, target: amount.value, repeatsMonthly: timing == .everyMonth, deadline: date, alreadySaved: self.saved.value)
            }
        }

        if editing == nil {
            dataController.setCurrency(currency, of: .account(saved))
        }

        let previousDay = SavingsReminders.day(for: saved)
        SavingsReminders.set(reminderDay == 0 ? nil : reminderDay, for: saved)

        if reminderDay != 0 {
            NotificationScheduler.shared.requestAuthorizationAndReschedule()
        } else if previousDay != nil {
            NotificationScheduler.shared.reschedule()
        }

        dismiss()
    }
}

/// What deleting a goal or debt does, wherever it's deleted from.
enum SavingsDeletion {
    static func message(for account: Account) -> String {
        // Payments into it can repeat, and stop with it.
        let repeats = (account.transactions as? Set<Transaction> ?? []).contains { !$0.isGone && $0.isTransfer && $0.recurringType > 0 }
        let text = fate(of: account)
        return repeats ? text + " " + RepeatNote.repeatsStop : text
    }

    private static func fate(of account: Account) -> String {
        // What was in it before Dime has no transaction to move, so it leaves the net worth with the account.
        let start = account.startingBalance
        let amount = BudgetFormatter.current.inCurrency(of: account).money(abs(start))

        if account.isGoal {
            if start >= 0.005 {
                return String(localized: "Money you put in goes back to where it came from, and spending from it moves to \(MainAccount.name). The \(amount) that was already in it is no longer counted.")
            }
            return String(localized: "Money you put in goes back to where it came from, and spending from it moves to \(MainAccount.name).")
        }
        if start <= -0.005 {
            return String(localized: "Both sides of all transfers and their linked interest are deleted. Other charges move to \(MainAccount.name). The \(amount) already owed on it is no longer counted.")
        }
        return String(localized: "Both sides of all transfers and their linked interest are deleted. Other charges move to \(MainAccount.name).")
    }
}

// MARK: - Converting accounts

/// An account to make a goal, a debt or an everyday account again.
struct AccountConversion: Identifiable {
    let account: Account
    let kind: AccountKind

    var id: String {
        "\(account.key)-\(kind.rawValue)"
    }
}

/// Says what converting an account changes before it's done. Nothing is deleted either way, but what its expenses
/// and income count towards changes.
struct AccountConversionSheet: View {
    let conversion: AccountConversion
    let onConvert: () -> Void

    @ObservedObject var dataController = DataController.shared
    @Environment(\.dismiss) private var dismiss

    var formatter: BudgetFormatter {
        BudgetFormatter.current.inCurrency(of: conversion.account)
    }

    var body: some View {
        ConfirmationSheet(title: title, message: message, systemImage: systemImage) {
            Button {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dataController.convertAccount(conversion.account, to: conversion.kind)
                dismiss()
                onConvert()
            } label: {
                Text(confirmTitle)
                    .font(.app(.body, weight: .semibold))
                    .foregroundColor(Color.LightIcon)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassBackground(in: Capsule(), tint: Color.DarkBackground, fallback: Color.DarkBackground)

            ConfirmationCancelButton {
                dismiss()
            }
        }
    }

    var name: String {
        conversion.account.wrappedName
    }

    var systemImage: String {
        switch conversion.kind {
        case .goal:
            return "target"
        case .debt:
            return "creditcard"
        case .everyday:
            return "wallet.bifold"
        }
    }

    var title: LocalizedStringKey {
        switch conversion.kind {
        case .goal:
            return "Make '\(name)' a goal?"
        case .debt:
            return "Make '\(name)' a debt?"
        case .everyday:
            return "Make '\(name)' an everyday account?"
        }
    }

    var confirmTitle: LocalizedStringKey {
        switch conversion.kind {
        case .goal:
            return "Make It a Goal"
        case .debt:
            return "Make It a Debt"
        case .everyday:
            return "Make It an Everyday Account"
        }
    }

    var message: LocalizedStringKey {
        let counts = dataController.entryCounts(in: conversion.account)
        let balance = conversion.account.balance(using: dataController.currencyConverter).value

        switch conversion.kind {
        case .goal:
            let saved = formatter.money(max(balance, 0))
            if counts.expenses == 0 {
                return "It starts with the \(saved) in it now. Nothing is deleted."
            }
            return "It starts with the \(saved) in it now. Its \(counts.expenses) expenses become spending from the goal: they still count in Insights, but no longer against your budgets. Nothing is deleted."
        case .debt:
            let owed = formatter.money(max(-balance, 0))
            return "It starts out owing \(owed): its spending less what's come into it. Its expenses still count as spending and against your budgets, and new ones add to what it owes. Nothing is deleted."
        case .everyday:
            return "It moves back to Settings › Accounts with everything in it, and no longer shows a target or what's owed. Nothing is deleted."
        }
    }
}

// MARK: - Announcement

/// Introduces goals and debts, once, to people updating to 3.2. New installs skip it, like the other intros.
enum SavingsIntro {
    private static let seenKey = "savingsIntroSeen"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: "group.com.rafaelsoh.dime") ?? .standard
    }

    static var isSeen: Bool {
        defaults.bool(forKey: seenKey)
    }

    static func markSeen() {
        defaults.set(true, forKey: seenKey)
    }

    /// Posted by the sheet's Get Started button. Home switches to the Goals page of the Plan tab.
    static let showGoals = Notification.Name("SavingsIntro.showGoals")
}

/// A sheet like Auto-Categorise's: what goals and debts are, a goal and a debt that fill and go down on a
/// loop, and Get Started, which closes it on the Goals page of the Plan tab.
struct SavingsIntroSheet: View {
    @Environment(\.dismiss) private var dismiss

    /// Holds the finished frame instead of playing the loop, for screenshots.
    var isStill = false

    var body: some View {
        if #available(iOS 16.0, *) {
            content
                .presentationDetents(detents)
                .fullHeightSheetOnPad()
                .presentationDragIndicator(.visible)
        } else {
            content
        }
    }

    /// Full height on the iPhone Duo and on iPad; elsewhere two thirds of the screen, pulled up to full height.
    @available(iOS 16.0, *)
    private var detents: Set<PresentationDetent> {
        VerticalBar.isActiveInKeyWindow || SheetDetents.isPad ? [.large] : [.fraction(0.67), .large]
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: 20) {
                Text("Save up for something or pay something off, right on the Plan tab. Money goes in with a transfer, so it never counts as spending.")
                    .font(.app(.body))
                    .foregroundColor(Color.PrimaryText.opacity(0.72))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                SavingsIntroPreview(isStill: isStill)
            }
            .frame(maxWidth: 440)
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity)
        }
        .bottomBar {
            Button(action: getStarted) {
                Text("Get Started")
                    .font(.app(.body, weight: .semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .lineLimit(1)
                    .foregroundColor(Color.PrimaryBackground)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.PrimaryText, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: 440)
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity)
        }
        .tabHeader {
            HStack(spacing: 8) {
                GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                    dismiss()
                }
                .hiddenInSideBar()

                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    NewBadge()

                    CategoryEditorTitle(title: "Goals & Debts")
                        .multilineTextAlignment(.center)
                }
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 0)

                Color.clear
                    .frame(width: 44, height: 1)
                    .accessibilityHidden(true)
                    .hiddenInSideBar()
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 20)
            .padding(.top, 20)
        }
        .sheetBackground()
        .sideBarSheet {
            SideBarCloseItem { dismiss() }
        }
    }

    private func getStarted() {
        dismiss()
        NotificationCenter.default.post(name: SavingsIntro.showGoals, object: nil)
    }
}

/// A sample goal and debt, side by side like on the Plan tab. Transfers drop into the goal until it's reached, and
/// payments into the debt until it's paid off; then it starts over.
struct SavingsIntroPreview: View {
    let isStill: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var started = Date()

    private let formatter = BudgetFormatter.current

    private static let loop: TimeInterval = 15
    private static let goalTarget: Double = 3000
    private static let goalStep: Double = 500
    private static let debtBorrowed: Double = 1200
    private static let debtStep: Double = 300

    /// Where the loop is, worked out from the seconds into it, so a frame can be drawn for any moment.
    private struct Frame {
        let saved: Double
        let owed: Double
        let goalPill: Pill
        let debtPill: Pill
        let goalBump: Double
        let debtBump: Double
        /// Seconds since the goal was reached or the debt paid off; negative before then.
        let goalDone: Double
        let debtDone: Double
        let opacity: Double

        struct Pill {
            var opacity: Double = 0
            var offset: Double = 0
            var scale: Double = 0.85
        }

        /// Two rounds of a transfer and then a payment, six seconds each, then both stay done before fading out.
        init(seconds c: Double) {
            func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
            func ease(_ x: Double) -> Double {
                let x = clamp(x)
                return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
            }
            func bump(_ x: Double) -> Double { 1 + 0.025 * sin(.pi * clamp(x)) }

            let round = min(2, floor(c / 6))
            let s = c - 6 * round
            let isPlaying = round < 2

            func pill(startingAt start: Double) -> Pill {
                guard isPlaying else { return Pill() }
                let x = s - start
                let opacity: Double = x < 0.3 ? 0 : x < 0.7 ? (x - 0.3) / 0.4 : x < 1 ? 1 : 1 - clamp((x - 1) / 0.5)
                let scale: Double = x < 1 ? 0.85 + 0.15 * clamp((x - 0.3) / 0.4) : 1 - 0.3 * clamp((x - 1) / 0.5)
                return Pill(opacity: opacity, offset: 22 * clamp((x - 1) / 0.5), scale: scale)
            }

            let goalProgress = isPlaying ? ease((s - 1) / 1.2) : 0
            let debtProgress = isPlaying ? ease((s - 4) / 1.2) : 0

            saved = 2000 + SavingsIntroPreview.goalStep * (round + goalProgress)
            owed = max(0, 600 - SavingsIntroPreview.debtStep * (round + debtProgress))
            goalPill = pill(startingAt: 0)
            debtPill = pill(startingAt: 3)
            goalBump = isPlaying ? bump((s - 1.4) / 0.5) : 1
            debtBump = isPlaying ? bump((s - 4.4) / 0.5) : 1
            goalDone = c - 8.2
            debtDone = c - 11.2
            opacity = c < 0.3 ? c / 0.3 : c > 14.4 ? clamp((SavingsIntroPreview.loop - c) / 0.6) : 1
        }

        /// The finished frame, without the fade.
        static let still = Frame(seconds: 13)
    }

    var body: some View {
        Group {
            if isStill || reduceMotion {
                preview(.still, isStill: true)
            } else {
                TimelineView(.animation) { timeline in
                    let elapsed = max(0, timeline.date.timeIntervalSince(started))
                    preview(Frame(seconds: elapsed.truncatingRemainder(dividingBy: Self.loop)), isStill: false)
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A goal fills up until it's reached, and a debt goes down until it's paid off.")
    }

    private func preview(_ frame: Frame, isStill: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            column(pill: "+" + formatter.whole(Self.goalStep), frame.goalPill) {
                tile(
                    name: String(localized: "Holiday"),
                    symbol: "airplane",
                    amount: frame.saved.rounded(),
                    status: String(localized: "of \(formatter.whole(Self.goalTarget)) saved"),
                    share: frame.saved / Self.goalTarget,
                    colour: Color.IncomeGreen,
                    done: frame.saved >= Self.goalTarget - 0.5 ? (isStill ? 10 : frame.goalDone) : nil
                )
                .scaleEffect(frame.goalBump)
            }

            column(pill: "−" + formatter.whole(Self.debtStep), frame.debtPill) {
                tile(
                    name: String(localized: "Credit Card"),
                    symbol: "creditcard",
                    amount: frame.owed.rounded(),
                    status: debtStatus(owed: frame.owed),
                    share: (Self.debtBorrowed - frame.owed) / Self.debtBorrowed,
                    colour: Color.PrimaryText,
                    done: frame.owed <= 0.5 ? (isStill ? 10 : frame.debtDone) : nil
                )
                .scaleEffect(frame.debtBump)
            }
        }
        .opacity(isStill ? 1 : frame.opacity)
    }

    /// A tile with the pill that drops into it above.
    private func column<Tile: View>(pill: String, _ state: Frame.Pill, @ViewBuilder tile: () -> Tile) -> some View {
        VStack(spacing: 0) {
            Text(pill)
                .font(.app(.subheadline, weight: .bold))
                .foregroundColor(Color.PrimaryBackground)
                .lineLimit(1)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Color.PrimaryText, in: Capsule())
                .scaleEffect(state.scale)
                .offset(y: state.offset)
                .opacity(state.opacity)
                .frame(height: 34, alignment: .top)
                .zIndex(1)

            tile()
        }
        .frame(maxWidth: .infinity)
    }

    /// Laid out like `SavingsTile`.
    private func tile(name: String, symbol: String, amount: Double, status: String, share: Double, colour: Color, done: Double?) -> some View {
        InsightsCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: symbol)
                        .font(.app(.body, weight: .semibold))
                        .foregroundColor(Color.SubtitleText)

                    Text(name)
                        .font(.app(.body, weight: .semibold))
                        .foregroundColor(Color.PrimaryText)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Image(systemName: "checkmark.circle.fill")
                        .font(.app(.subheadline, weight: .semibold))
                        .foregroundColor(Color.IncomeGreen)
                        .scaleEffect(CGFloat(done.map(Self.pop) ?? 0))
                        .overlay {
                            if let done, done >= 0, done < 0.9 {
                                sparks(since: done)
                            }
                        }
                }

                BudgetAmountText(amount: amount, font: .app(.title, weight: .semibold), formatter: formatter)
                    .padding(.top, 10)

                Text(status)
                    .font(.app(.subheadline, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                BudgetMeter(share: min(max(share, 0), 1), colour: colour, tick: nil, height: 14)
                    .padding(.top, 12)
            }
            .padding(EdgeInsets(top: 14, leading: 14, bottom: 16, trailing: 14))
        }
    }

    /// A springy scale from 0 to 1 over the second after `since` reaches 0.
    private static func pop(_ since: Double) -> Double {
        guard since >= 0 else { return 0 }
        guard since < 1.2 else { return 1 }
        return 1 - exp(-7 * since) * cos(11 * since)
    }

    /// Dots that burst out of the tick as it appears.
    private func sparks(since: Double) -> some View {
        let progress = min(max(since / 0.9, 0), 1)

        return ZStack {
            ForEach(0 ..< 8, id: \.self) { index in
                let angle = Double(index) * .pi / 4 + 0.3
                let radius = 6 + 28 * progress
                Circle()
                    .fill(index.isMultiple(of: 2) ? Color.PrimaryText : Color.IncomeGreen)
                    .frame(width: 6, height: 6)
                    .offset(x: cos(angle) * radius, y: sin(angle) * radius)
            }
        }
        .opacity(1 - progress)
        .allowsHitTesting(false)
    }

    /// Paying the step each month, it's paid off a month after each payment left.
    private func debtStatus(owed: Double) -> String {
        guard owed > 0.5 else { return String(localized: "Paid off") }
        let months = owed >= Self.debtStep * 1.5 ? 2 : 1
        let payoff = Calendar.current.date(byAdding: .month, value: months, to: started) ?? started
        let date = payoff.formatted(.dateTime.month(.abbreviated).year())
        return String(localized: "left till \(date)")
    }
}
