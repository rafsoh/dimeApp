//
//  BudgetSheet.swift
//  DimeMac
//
//  New Budget and Edit Budget: the overall budget, a category's or a group's, how much, how often it resets and on which day,
//  and whether what's left carries over. Saved with the iPhone's rules through `BudgetDraft`.
//

import CoreData
import SwiftUI

/// Which budget the sheet is for.
struct BudgetSheetRequest: Identifiable {
    /// Nil for a new budget.
    let editing: NSManagedObjectID?
    /// A new budget's preselected target.
    var target: BudgetDraft.Target?

    var id: String { editing?.uriRepresentation().absoluteString ?? "new" }

    static func new(_ target: BudgetDraft.Target? = nil) -> BudgetSheetRequest { BudgetSheetRequest(editing: nil, target: target) }
    static func edit(_ budget: NSManagedObject) -> BudgetSheetRequest { BudgetSheetRequest(editing: budget.objectID) }
}

struct BudgetSheet: View {
    let request: BudgetSheetRequest

    @EnvironmentObject private var data: DataController
    @EnvironmentObject private var model: MacModel
    @Environment(\.dismiss) private var dismiss

    @State private var draft = BudgetDraft.new(firstWeekday: 1)
    @State private var amountText = ""
    @State private var loaded = false
    @State private var notice: Notice?
    @State private var confirmsDelete = false
    @State private var problem: String?
    @State private var addsAccount = false

    private struct Notice: Identifiable {
        let id = UUID()
        let change: RolloverChange
        let title: String
        let message: String
        let confirm: String
        let isDestructive: Bool
    }

    private var editing: RolloverBudget? {
        guard let id = request.editing else { return nil }
        guard let object = try? data.container.viewContext.existingObject(with: id), !object.isDeleted else { return nil }
        return object as? RolloverBudget
    }

    var body: some View {
        let _ = model.revision
        VStack(alignment: .leading, spacing: 0) {
            Text(request.editing == nil ? "New Budget" : "Edit Budget")
                .dmText(.heading)
                .padding(.bottom, 16)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                row("For") { targetField }
                row("Amount") { AmountField(text: $amountText, currencyCode: model.mainCurrency, placeholder: "400").accessibilityIdentifier("budgetAmount") }
                row("Resets") {
                    MenuField(options: [(Int16(1), String(localized: "Every day")), (Int16(2), String(localized: "Every week")),
                                        (Int16(3), String(localized: "Every month")), (Int16(4), String(localized: "Every year"))],
                              selection: $draft.type)
                        .accessibilityIdentifier("budgetPeriod")
                }
                // Always there, so the sheet doesn't change height as the period changes.
                row("Starts") { startField }
                row("Counts") { BudgetAccountsField(scope: $draft.accounts) { addsAccount = true } }
                row("Rollover") {
                    HStack(spacing: 8) {
                        Text("Carry what’s left into the next \(periodNoun)")
                            .dmText(.body)
                            .foregroundStyle(DM.ink)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Toggle("Rollover", isOn: $draft.rollover).toggleStyle(DimeSwitchStyle())
                    }
                    .frame(height: 28)
                }
            }

            Text(problem ?? " ")
                .dmText(.detail)
                .foregroundStyle(DM.over)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .padding(.leading, 76)
                .opacity(problem == nil ? 0 : 1)

            HStack(spacing: 8) {
                if request.editing != nil {
                    Button("Delete Budget…") { confirmsDelete = true }
                        .buttonStyle(SecondaryButtonStyle(destructive: true))
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(request.editing == nil ? "Add Budget" : "Save", action: submit)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .dmSheet(width: 460)
        .onAppear(perform: load)
        .onChange(of: amountText) { _, text in
            draft.amount = AmountInput.parse(text) ?? 0
            problem = nil
        }
        .onChange(of: draft.target) { _, _ in problem = nil }
        .alert(notice?.title ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } }), presenting: notice) { notice in
            Button(notice.confirm, role: notice.isDestructive ? .destructive : nil) { save() }
            Button("Cancel", role: .cancel) {}
        } message: { notice in
            Text(notice.message)
        }
        .sheet(isPresented: $addsAccount) {
            NewAccountSheet(onAdd: { account in
                // Every account counts the new one already.
                if let keys = draft.accounts.keys { draft.accounts = AccountScope(keys: keys.union([account.key])) }
            })
            .environmentObject(data)
            .environmentObject(model)
        }
        .confirmationDialog(deleteTitle, isPresented: $confirmsDelete) {
            Button("Delete Budget", role: .destructive, action: delete)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your transactions stay as they are. This can’t be undone.")
        }
    }

    // MARK: Fields

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        GridRow {
            Text(label).dmText(.detail).foregroundStyle(DM.secondary)
                .frame(width: 64, alignment: .trailing)
                .gridColumnAlignment(.trailing)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The overall budget, groups, and expense categories without a budget of their own. Editing the overall budget keeps it overall.
    @ViewBuilder private var targetField: some View {
        if editing is MainBudget {
            FieldBox { Text("All spending").foregroundStyle(DM.ink); Spacer() }
        } else {
            MenuField(options: targetOptions, selection: $draft.target, headers: targetHeaders, emojis: targetEmojis,
                      symbols: Dictionary(uniqueKeysWithValues: targetGroups.map { (Optional(BudgetDraft.Target.group($0.objectID)), "folder.fill") }))
        }
    }

    private var targetOptions: [(BudgetDraft.Target?, String)] {
        var options: [(BudgetDraft.Target?, String)] = []
        if draft.target == nil { options.append((nil, String(localized: "Choose…"))) }
        if request.editing == nil, data.overallBudget == nil { options.append((.overall, String(localized: "All spending"))) }
        options += targetGroups.map { (Optional(BudgetDraft.Target.group($0.objectID)), $0.wrappedName) }
        options += targetCategories.map { (Optional(BudgetDraft.Target.category($0.objectID)), $0.wrappedName) }
        return options
    }

    /// Without a budget of their own, or the one being edited. A group's budget stays a group's.
    private var targetGroups: [CategoryGroup] {
        guard editing == nil || editing is GroupBudget else { return [] }
        let edited = (editing as? GroupBudget)?.group
        return CategoryGroups.resolve(in: data.container.viewContext, income: false).groups.filter { $0.budget == nil || $0 == edited }
    }

    private var targetCategories: [Category] {
        guard editing == nil || editing is Budget else { return [] }
        let edited = (editing as? Budget)?.category
        return data.getAllCategories(income: false).filter { $0.budget == nil || $0 == edited }
    }

    private var targetHeaders: [BudgetDraft.Target?: String] {
        guard let group = targetGroups.first else { return [:] }
        var headers: [BudgetDraft.Target?: String] = [.group(group.objectID): String(localized: "Groups")]
        if let category = targetCategories.first { headers[.category(category.objectID)] = String(localized: "Categories") }
        return headers
    }

    private var targetEmojis: [BudgetDraft.Target?: String] {
        var emojis: [BudgetDraft.Target?: String] = [:]
        for category in data.getAllCategories(income: false) { emojis[.category(category.objectID)] = category.wrappedEmoji }
        return emojis
    }

    @ViewBuilder private var startField: some View {
        switch draft.type {
        case 1:
            FieldBox { Text("Every day at midnight").foregroundStyle(DM.secondary); Spacer() }
        case 2:
            let calendar = model.calendar
            let weekdays = (0 ..< 7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
            MenuField(options: weekdays.map { ($0, String(localized: "Every \(calendar.weekdaySymbols[$0 - 1])")) }, selection: $draft.weekday)
        case 4:
            YearStartField(date: $draft.yearStart)
        default:
            MenuField(options: (Array(1 ... 28) + [lastDayOfMonthStartDay]).map { ($0, Self.monthDayTitle($0)) }, selection: $draft.monthDay)
        }
    }

    static func monthDayTitle(_ day: Int) -> String {
        if day == lastDayOfMonthStartDay { return String(localized: "The last day of the month") }
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        let ordinal = formatter.string(from: NSNumber(value: day)) ?? "\(day)"
        return String(localized: "The \(ordinal) of the month")
    }

    private var periodNoun: String {
        switch draft.type {
        case 1: return String(localized: "day")
        case 2: return String(localized: "week")
        case 4: return String(localized: "year")
        default: return String(localized: "month")
        }
    }

    private var deleteTitle: String {
        if let budget = editing as? Budget { return String(localized: "Delete the ‘\(budget.wrappedName)’ budget?") }
        if let budget = editing as? GroupBudget { return String(localized: "Delete the ‘\(budget.group?.wrappedName ?? "")’ budget?") }
        return String(localized: "Delete your overall budget?")
    }

    private var canSave: Bool { draft.amount > 0 && draft.target != nil }

    // MARK: Load and save

    private func load() {
        guard !loaded else { return }
        loaded = true
        let firstWeekday = model.calendar.firstWeekday
        if let editing {
            draft = BudgetDraft(editing: editing, firstWeekday: firstWeekday)
            amountText = AmountInput.text(for: editing.amount)
        } else {
            var target = request.target
            if target == .overall && data.overallBudget != nil { target = nil }
            draft = .new(target: target, firstWeekday: firstWeekday)
        }
    }

    private func submit() {
        if request.editing != nil, editing == nil {
            problem = String(localized: "This budget was deleted on another device.")
            return
        }
        let change = data.rolloverChange(saving: draft, over: editing)
        if let notice = notice(for: change) {
            self.notice = notice
        } else {
            save()
        }
    }

    private func save() {
        switch data.saveBudget(draft, editing: editing) {
        case .success:
            dismiss()
        case .failure(let failure):
            switch failure {
            case .missingAmount: problem = String(localized: "Enter an amount above zero.")
            case .missingTarget: problem = String(localized: "Choose what this budget is for.")
            case .overallExists: problem = String(localized: "You already have an overall budget. Edit that one instead.")
            case .categoryUnavailable: problem = String(localized: "That category already has a budget, or was deleted.")
            case .groupUnavailable: problem = String(localized: "That group already has a budget, or is gone.")
            case .deletedMeanwhile: problem = String(localized: "This budget was deleted on another device.")
            }
        }
    }

    private func delete() {
        if let editing { data.delete(editing) }
        dismiss()
    }

    /// The iPhone's rollover alerts: only for edits that keep, move or lose a carry.
    private func notice(for change: RolloverChange) -> Notice? {
        guard let budget = editing else { return nil }
        let carry = data.currentCarry(of: budget)
        let hasCarry = abs(carry) >= 0.005
        let originalStart = data.currentStart(of: budget)
        let startedThisPeriod = (budget.rolloverAnchor ?? .distantPast) >= originalStart
        let money = MoneyText.string(abs(carry), currencyCode: model.mainCurrency)
        let carryPhrase = carry < 0 ? String(localized: "\(money) overspend") : String(localized: "\(money) left over")

        switch change {
        case .unchanged:
            return nil
        case .start:
            return Notice(change: change, title: String(localized: "Rollover starts this period"),
                          message: String(localized: "What's left at the end of this period, or overspent, carries into the next one. Earlier periods aren't counted."),
                          confirm: String(localized: "Turn On Rollover"), isDestructive: false)
        case .stop:
            return Notice(change: change, title: String(localized: "Turn off rollover?"),
                          message: hasCarry
                              ? String(localized: "The \(carryPhrase) from earlier periods will be cleared. Turning rollover back on starts fresh.")
                              : String(localized: "Leftovers will stop carrying over. Turning rollover back on starts fresh."),
                          confirm: String(localized: "Turn Off"), isDestructive: true)
        case .reset:
            guard hasCarry || !startedThisPeriod else { return nil }
            let typeChanged = budget.type != draft.type
            let isGroup = budget is GroupBudget
            let categoryChanged: Bool
            if let budget = budget as? GroupBudget {
                categoryChanged = draft.target != budget.group.map { BudgetDraft.Target.group($0.objectID) }
            } else if let budget = budget as? Budget {
                categoryChanged = draft.target != budget.category.map { BudgetDraft.Target.category($0.objectID) }
            } else {
                categoryChanged = false
            }
            let message: String
            switch (hasCarry, typeChanged, categoryChanged) {
            case (true, true, _): message = String(localized: "Changing how often this budget repeats clears the \(carryPhrase) from earlier periods. Rollover starts again from this period.")
            case (true, false, true) where isGroup: message = String(localized: "Changing the group clears the \(carryPhrase) from earlier periods. Rollover starts again from this period.")
            case (true, false, true): message = String(localized: "Changing the category clears the \(carryPhrase) from earlier periods. Rollover starts again from this period.")
            case (true, false, false): message = String(localized: "Changing which accounts count clears the \(carryPhrase) from earlier periods. Rollover starts again from this period.")
            case (false, true, _): message = String(localized: "Changing how often this budget repeats restarts rollover from this period.")
            case (false, false, true) where isGroup: message = String(localized: "Changing the group restarts rollover from this period.")
            case (false, false, true): message = String(localized: "Changing the category restarts rollover from this period.")
            case (false, false, false): message = String(localized: "Changing which accounts count restarts rollover from this period.")
            }
            return Notice(change: change, title: String(localized: "Reset rollover?"), message: message,
                          confirm: String(localized: "Save"), isDestructive: true)
        case .lockIn:
            guard hasCarry || !startedThisPeriod else { return nil }
            let amountChanged = budget.amount != draft.amount
            let startChanged = originalStart != draft.currentStart()
            let first: String
            if amountChanged && startChanged {
                first = String(localized: "Your changes apply from this period on, and earlier periods keep their old settings.")
            } else if amountChanged {
                first = String(localized: "The new amount applies from this period on, and earlier periods keep the old one.")
            } else {
                first = String(localized: "The new reset day applies from this period on, and earlier periods keep the old one.")
            }
            let second = hasCarry ? " " + String(localized: "The \(carryPhrase) from earlier periods is kept.") : ""
            return Notice(change: change, title: String(localized: "Apply from this period?"), message: first + second,
                          confirm: String(localized: "Save"), isDestructive: false)
        }
    }
}

/// Which accounts a budget counts. The list stays open while accounts are picked; at least one always is.
struct BudgetAccountsField: View {
    @Binding var scope: AccountScope
    let onCreate: () -> Void
    @EnvironmentObject private var data: DataController
    @State private var showsList = false

    var body: some View {
        let title = Self.title(scope, choices: data.budgetAccountChoices)
        Button { showsList.toggle() } label: {
            FieldBox(isFocused: showsList) {
                Text(verbatim: title).foregroundStyle(DM.ink).lineLimit(1)
                Spacer(minLength: 4)
                DimeIcon("chevron.down", size: 12).foregroundStyle(DM.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Accounts")
        .accessibilityValue(title)
        .accessibilityIdentifier("budgetAccounts")
        .floatingPanel(isPresented: $showsList) {
            BudgetAccountsList(scope: $scope, choices: data.budgetAccountChoices) {
                showsList = false
                onCreate()
            }
        }
    }

    /// "All Accounts", "Card", "Card + Cash" or "3 accounts", as on the iPhone.
    static func title(_ scope: AccountScope, choices: [AccountChoice]) -> String {
        let names = scope.isAll ? [] : choices.filter(scope.includes).map(\.name)
        switch names.count {
        case 0: return String(localized: "All Accounts")
        case 1: return names[0]
        case 2: return names[0] + " + " + names[1]
        default: return String(localized: "\(names.count) accounts")
        }
    }
}

private struct BudgetAccountsList: View {
    @Binding var scope: AccountScope
    let choices: [AccountChoice]
    let onCreate: () -> Void

    /// The panel keeps the view it opened with, so what's picked while it's open is tracked here too.
    @State private var picked: AccountScope?
    private var current: AccountScope { picked ?? scope }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                BudgetAccountRow(title: String(localized: "All Accounts"), symbol: nil, isOn: current.isAll) { pick(.all) }
                Rectangle().fill(DM.line).frame(height: 1).padding(.vertical, 5)
                ForEach(choices) { choice in
                    BudgetAccountRow(title: choice.name, symbol: choice.symbol, isOn: !current.isAll && current.includes(choice)) { toggle(choice) }
                }
                Rectangle().fill(DM.line).frame(height: 1).padding(.vertical, 5)
                BudgetAccountRow(title: String(localized: "New Account…"), symbol: nil, isOn: false, action: onCreate)
            }
            .padding(DMFloating.inset)
        }
        .frame(width: 260)
        .frame(maxHeight: DMFloating.maximumHeight)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func toggle(_ choice: AccountChoice) {
        var keys = current.keys ?? []
        if keys.contains(choice.key) {
            guard keys.count > 1 else { return }
            keys.remove(choice.key)
        } else {
            keys.insert(choice.key)
        }
        pick(AccountScope(keys: keys))
    }

    private func pick(_ new: AccountScope) {
        picked = new
        scope = new
    }
}

private struct BudgetAccountRow: View {
    let title: String
    let symbol: String?
    let isOn: Bool
    let action: () -> Void
    @State private var isHovered = false
    @DMMetric private var height = DMFloating.rowHeight

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                DimeIcon("checkmark", size: 12).opacity(isOn ? 1 : 0).frame(width: 12).accessibilityHidden(true)
                if let symbol { AccountSymbol(symbol: symbol) }
                Text(verbatim: title).dmText(.body).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(DM.ink)
            .padding(.horizontal, 6)
            .frame(height: height)
            .background(isHovered ? DMFloating.highlight : .clear, in: RoundedRectangle(cornerRadius: DMFloating.rowRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A yearly budget's first day, within the last year, as a FieldBox that opens a calendar.
private struct YearStartField: View {
    @Binding var date: Date

    var body: some View {
        DateField(date: $date, earliest: Calendar.current.date(byAdding: .year, value: -1, to: .now), latest: .now, showsTime: false,
                  title: String(localized: "From \(date.formatted(.dateTime.day().month(.wide).year()))"))
    }
}
