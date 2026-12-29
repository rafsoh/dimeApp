//
//  TransactionEditor.swift
//  DimeMac
//
//  The New Transaction sheet, also used to edit one. Expense, income or a transfer between accounts.
//

import CoreData
import SwiftUI

/// A menu that picks one of several things, or makes a new one.
enum PickOrCreate<Value: Hashable>: Hashable {
    case pick(Value)
    case create

    /// The menu's selection: picking sets `value`, and the last item calls `create` and leaves the choice as it was.
    static func binding(_ value: Binding<Value>, create: @escaping () -> Void) -> Binding<PickOrCreate<Value>> {
        Binding(get: { .pick(value.wrappedValue) }, set: { choice in
            switch choice {
            case let .pick(picked): value.wrappedValue = picked
            case .create: create()
            }
        })
    }
}

extension PickOrCreate where Value == NSManagedObjectID? {
    /// None, each category, then New Category….
    static func options(_ categories: [Category], none: String) -> [(PickOrCreate, String)] {
        var options: [(PickOrCreate, String)] = [(.pick(nil), none)]
        for category in categories {
            options.append((.pick(category.objectID), "\(category.wrappedEmoji)  \(category.wrappedName)"))
        }
        options.append((.create, String(localized: "New Category…")))
        return options
    }
}

extension PickOrCreate where Value == String {
    /// Each account by its key, then New Account….
    static func options(_ accounts: [AccountChoice]) -> [(PickOrCreate, String)] {
        var options: [(PickOrCreate, String)] = accounts.map { (.pick($0.key), $0.name) }
        options.append((.create, String(localized: "New Account…")))
        return options
    }
}

struct TransactionEditor: View {
    let request: EditorRequest
    /// The main window's, so the edit can be undone there once the sheet is gone.
    let undoManager: UndoManager?

    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @Environment(\.dismiss) private var dismiss

    private enum Kind: Hashable { case expense, income, transfer }

    /// What New Category… or New Account… opened a sheet for. The sheet sits over this one, so what's typed stays.
    private enum Creation: String, Identifiable {
        case category, account, toAccount
        var id: String { rawValue }
    }

    @State private var kind: Kind = .expense
    @State private var amountText = ""
    @State private var name = ""
    @State private var categoryID: NSManagedObjectID?
    @State private var accountKey = AccountChoice.main.key
    @State private var toAccountKey = AccountChoice.main.key
    @State private var date = Date()
    @State private var repeatType = 0
    @State private var loaded = false
    @State private var creating: Creation?
    @FocusState private var amountFocused: Bool

    private var editing: Transaction? { model.transaction(with: request.editing) }

    private var amount: Double? {
        guard let value = AmountInput.parse(amountText), value > 0 else { return nil }
        return value
    }

    /// The amount's currency: what the transaction was logged in while its account stays the same, otherwise
    /// the chosen account's.
    private var currency: String {
        let choice = model.choice(forKey: accountKey)
        if let editing, accountKey == editing.accountChoice.key, let stored = editing.currencyCode, !stored.isEmpty {
            return stored
        }
        return model.currency(of: choice)
    }

    private var categories: [Category] { data.getAllCategories(income: kind == .income) }

    private var canSave: Bool {
        guard amount != nil else { return false }
        if kind == .transfer { return accountKey != toAccountKey }
        return true
    }

    var body: some View {
        VStack(spacing: 0) {
            if editing == nil {
                Segmented(options: [(Kind.expense, "Expense"), (Kind.income, "Income"), (Kind.transfer, "Transfer")], selection: $kind)
                    .padding(.top, 16)
            }

            VStack(spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(currencySymbol).font(.system(size: 34, weight: .semibold)).foregroundStyle(amountText.isEmpty ? DM.tertiary : DM.ink)
                    TextField("0", text: $amountText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 34, weight: .semibold))
                        .monospacedDigit()
                        .fixedSize()
                        .focused($amountFocused)
                        .sanitizingAmount($amountText)
                }
                Text(Locale.current.localizedString(forCurrencyCode: currency) ?? currency)
                    .font(.system(size: 12)).foregroundStyle(DM.secondary)
            }
            .padding(.top, 18)
            .padding(.bottom, 18)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                if kind == .transfer {
                    row("From") { accountPicker($accountKey, creating: .account) }
                    row("To") { accountPicker($toAccountKey, creating: .toAccount) }
                    row("Note") { BoxedTextField(placeholder: "Optional", text: $name, onSubmit: save) }
                } else {
                    row("Name") { BoxedTextField(placeholder: kind == .income ? "Salary" : "Lunch with Sam", text: $name, onSubmit: save) }
                    row("Category") {
                        MenuField(options: PickOrCreate.options(categories, none: String(localized: "None")),
                                  selection: PickOrCreate.binding($categoryID) { creating = .category })
                            .accessibilityIdentifier("editorCategory")
                    }
                    row("Account") { accountPicker($accountKey, creating: .account) }
                }
                row("Date") { DateField(date: $date) }
                row("Repeat") {
                    MenuField(options: [(0, "Never"), (1, "Daily"), (2, "Weekly"), (3, "Monthly")], selection: $repeatType)
                }
            }
            .padding(.horizontal, 28)

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(saveTitle) { save() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .padding(.top, 8)
        }
        .frame(width: 460)
        .background(DM.background)
        .onAppear(perform: load)
        .sheet(item: $creating) { creation in
            switch creation {
            case .category:
                CategorySheet(fixedIncome: kind == .income, onSave: { categoryID = $0.objectID })
                    .environmentObject(data)
            case .account:
                NewAccountSheet(onAdd: { accountKey = $0.key }).environmentObject(data).environmentObject(model)
            case .toAccount:
                NewAccountSheet(onAdd: { toAccountKey = $0.key }).environmentObject(data).environmentObject(model)
            }
        }
        .onChange(of: kind) { _, _ in
            if let id = categoryID, !categories.contains(where: { $0.objectID == id }) { categoryID = nil }
        }
    }

    private var saveTitle: String {
        if editing != nil { return "Save" }
        switch kind {
        case .expense: return "Add Expense"
        case .income: return "Add Income"
        case .transfer: return "Add Transfer"
        }
    }

    private var currencySymbol: String {
        MoneyText.symbol(for: currency)
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        GridRow {
            Text(label).font(.system(size: 12)).foregroundStyle(DM.secondary).frame(width: 64, alignment: .trailing).gridColumnAlignment(.trailing)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func accountPicker(_ selection: Binding<String>, creating creation: Creation) -> some View {
        // A goal or debt payment being edited keeps its own account in the list, so saving never moves it.
        var choices = model.everydayChoices
        if let editing, !choices.contains(where: { $0.key == editing.accountChoice.key }) {
            choices.append(editing.accountChoice)
        }
        return MenuField(options: PickOrCreate.options(choices), selection: PickOrCreate.binding(selection) { creating = creation })
            .accessibilityIdentifier(creation == .toAccount ? "editorToAccount" : "editorAccount")
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        amountFocused = true
        if let editing {
            kind = editing.income ? .income : .expense
            amountText = AmountInput.text(for: editing.wrappedAmount)
            name = editing.wrappedNote
            categoryID = editing.category?.objectID
            accountKey = editing.accountChoice.key
            date = editing.wrappedDate
            repeatType = Int(editing.recurringType)
        } else {
            kind = request.transfer ? .transfer : (request.income ? .income : .expense)
            accountKey = AccountChoice.main.key
            toAccountKey = model.everydayChoices.dropFirst().first?.key ?? AccountChoice.main.key
        }
    }

    private func save() {
        guard let amount else { return }
        // Deleted meanwhile, say on the iPhone: saving would bring it back as a new transaction.
        if request.editing != nil, editing == nil {
            dismiss()
            return
        }
        let category = categoryID.flatMap { try? data.container.viewContext.existingObject(with: $0) as? Category }
        let choice = model.choice(forKey: accountKey)

        if let editing {
            let before = ObjectSnapshot(editing)
            var inserted: [Transaction] = []
            editing.amount = amount
            editing.note = name
            editing.income = kind == .income
            if editing.category?.objectID != categoryID { editing.category = category }
            let accountChanged = accountKey != editing.accountChoice.key
            if accountChanged { editing.account = choice.account }
            editing.currencyCode = TransactionEditRules.currency(stored: editing.currencyCode, accountChanged: accountChanged,
                                                                 newAccountCurrency: model.currency(of: choice))
            data.setDate(date, on: editing)
            // As on the iPhone: a repeat set here schedules the next ones, and Never stops it.
            editing.recurringType = Int16(repeatType)
            if editing.recurringCoefficient < 1 { editing.recurringCoefficient = 1 }
            if repeatType > 0 {
                editing.onceRecurring = true
                _ = data.updateRecurringTransaction(transaction: editing) { inserted.append($0) }
            } else {
                editing.onceRecurring = false
            }
            data.save()
            model.edited(editing, before: before, inserted: inserted, undoManager: undoManager)
        } else if kind == .transfer {
            let legs = data.saveTransfer(from: choice, to: model.choice(forKey: toAccountKey), amount: amount,
                                         currencyCode: model.currency(of: choice), date: date, note: name,
                                         repeatType: repeatType, repeatCoefficient: 1)
            data.save()
            // Deleting one leg takes the other with it.
            model.added([legs.outgoing], undoManager: undoManager, actionName: "New Transfer")
        } else {
            let transaction = data.newTransaction(note: name, category: category, income: kind == .income, amount: amount,
                                                  currencyCode: model.currency(of: choice), account: choice.account, date: date,
                                                  repeatType: repeatType, repeatCoefficient: 1, delay: false)
            model.select(transaction.objectID)
            model.added([transaction], undoManager: undoManager, actionName: kind == .income ? "New Income" : "New Expense")
        }
        MacCurrency.publishIfUnset(data)
        dismiss()
    }
}
