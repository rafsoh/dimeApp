//
//  TransactionEditor.swift
//  DimeMac
//
//  The New Transaction sheet, also used to edit one. Expense, income or a transfer between accounts.
//

import CoreData
import SwiftUI

struct TransactionEditor: View {
    let request: EditorRequest
    /// The main window's, so the edit can be undone there once the sheet is gone.
    let undoManager: UndoManager?

    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @Environment(\.dismiss) private var dismiss

    private enum Kind: Hashable { case expense, income, transfer }

    @State private var kind: Kind = .expense
    @State private var amountText = ""
    /// What the amount field started with, to tell whether an edit changed it.
    @State private var loadedAmountText = ""
    @State private var chosenCurrency: String?
    @State private var name = ""
    @State private var categoryID: NSManagedObjectID?
    @State private var accountKey = AccountChoice.main.key
    @State private var toAccountKey = AccountChoice.main.key
    @State private var date = Date()
    @State private var repeatType = 0
    @State private var loaded = false
    @FocusState private var amountFocused: Bool

    private var editing: Transaction? { model.transaction(with: request.editing) }

    private var amount: Double? {
        guard let typed = AmountInput.parse(amountText) else { return nil }
        let isUnchanged = amountText == loadedAmountText
            && CurrencyPreferences.isSameCurrency(editing?.currencyCode, as: currency, mainCurrency: model.mainCurrency)
        let value = TransactionEditRules.amount(typed: typed, stored: editing?.wrappedAmount, isUnchanged: isUnchanged, currencyCode: currency)
        return value > 0 ? value : nil
    }

    /// The amount's currency: the one picked here, otherwise what the transaction was logged in, otherwise what the
    /// iPhone would start with for this account. A transfer is in the currency of where it comes from.
    private var currency: String {
        if let chosenCurrency { return chosenCurrency }
        if let editing {
            let stored = editing.currencyCode ?? ""
            return (stored.isEmpty ? model.mainCurrency : stored).uppercased()
        }
        return data.currencyForNewEntry(in: model.choice(forKey: accountKey))
    }

    private func pickCurrency(_ code: String) {
        guard code != currency else { return }
        chosenCurrency = code
        amountFocused = true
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
                    if CurrencyLayout.of(currency).symbolLeads { currencyButton }
                    TextField("0", text: $amountText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 34, weight: .semibold))
                        .monospacedDigit()
                        .fixedSize()
                        .focused($amountFocused)
                        .sanitizingAmount($amountText, currencyCode: currency, stored: loadedAmountText)
                        // Opening a saved one isn't a change of currency.
                        .fittingAmount($amountText, to: currency) { request.editing != nil && chosenCurrency == nil }
                        .accessibilityIdentifier("amount")
                    if !CurrencyLayout.of(currency).symbolLeads { currencyButton }
                }
                Text([Locale.current.localizedString(forCurrencyCode: currency) ?? currency, preview].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(DM.secondary).monospacedDigit()
                    .accessibilityIdentifier("currencyName")
            }
            .padding(.top, 18)
            .padding(.bottom, 18)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                if kind == .transfer {
                    row("From") { accountPicker($accountKey) }
                    row("To") { accountPicker($toAccountKey) }
                    row("Note") { BoxedTextField(placeholder: "Optional", text: $name, onSubmit: save) }
                } else {
                    row("Name") { BoxedTextField(placeholder: kind == .income ? "Salary" : "Lunch with Sam", text: $name, onSubmit: save) }
                    row("Category") {
                        MenuField(options: [(NSManagedObjectID?.none, "None")]
                                      + categories.map { (Optional($0.objectID), "\($0.wrappedEmoji)  \($0.wrappedName)") },
                                  selection: $categoryID)
                    }
                    row("Account") { accountPicker($accountKey) }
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
        .onChange(of: currency) { _, code in
            if code != model.mainCurrency.uppercased() { data.ensureLatestExchangeRates() }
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

    private var currencyButton: some View {
        CurrencySymbolButton(code: Binding(get: { currency }, set: pickCurrency),
                             suggested: [model.currency(of: model.choice(forKey: accountKey)), model.mainCurrency],
                             size: 34, colour: amountText.isEmpty ? DM.tertiary : DM.ink)
    }

    private var preview: String? {
        let landing = model.choice(forKey: kind == .transfer ? toAccountKey : accountKey)
        return model.conversionPreview(amount, currencyCode: currency, landingIn: landing, on: date)
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        GridRow {
            Text(label).font(.system(size: 12)).foregroundStyle(DM.secondary).frame(width: 64, alignment: .trailing).gridColumnAlignment(.trailing)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func accountPicker(_ selection: Binding<String>) -> some View {
        // A goal or debt payment being edited keeps its own account in the list, so saving never moves it.
        var choices = model.everydayChoices
        if let editing, !choices.contains(where: { $0.key == editing.accountChoice.key }) {
            choices.append(editing.accountChoice)
        }
        return MenuField(options: choices.map { ($0.key, $0.name) }, selection: selection)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        amountFocused = true
        if let editing {
            kind = editing.income ? .income : .expense
            amountText = AmountInput.sanitized(AmountInput.text(for: editing.wrappedAmount))
            loadedAmountText = amountText
            name = editing.wrappedNote
            categoryID = editing.category?.objectID
            accountKey = editing.accountChoice.key
            date = editing.wrappedDate
            repeatType = Int(editing.recurringType)
        } else {
            kind = request.transfer ? .transfer : (request.income ? .income : .expense)
            accountKey = AccountChoice.main.key
            toAccountKey = model.everydayChoices.dropFirst().first?.key ?? AccountChoice.main.key
            if MacDemo.isStoreShots {
                // The App Store screenshot shows an expense being filled in.
                amountText = "24.60"
                name = "Dinner with Sam"
                categoryID = data.getAllCategories(income: false).first?.objectID
            }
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
        let currency = currency

        if let editing {
            let before = ObjectSnapshot(editing)
            var inserted: [Transaction] = []
            editing.amount = amount
            editing.note = name
            editing.income = kind == .income
            if editing.category?.objectID != categoryID { editing.category = category }
            let accountChanged = accountKey != editing.accountChoice.key
            if accountChanged { editing.account = choice.account }
            editing.currencyCode = TransactionEditRules.currency(stored: editing.currencyCode, chosen: chosenCurrency,
                                                                 mainCurrency: model.mainCurrency)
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
            model.refreshRatesIfForeign(editing.currencyCode)
        } else if kind == .transfer {
            var repeats: [Transaction] = []
            let legs = data.saveTransfer(from: choice, to: model.choice(forKey: toAccountKey), amount: amount,
                                         currencyCode: currency, date: date, note: name,
                                         repeatType: repeatType, repeatCoefficient: 1) { repeats.append($0) }
            data.save()
            // Deleting one leg takes the other with it. Repeats already due go too.
            model.added([legs.outgoing] + repeats.filter { !$0.income }, undoManager: undoManager, actionName: "New Transfer")
            model.didUseCurrency(currency, wasChosen: chosenCurrency != nil, account: choice)
        } else {
            var repeats: [Transaction] = []
            let transaction = data.newTransaction(note: name, category: category, income: kind == .income, amount: amount,
                                                  currencyCode: currency, account: choice.account, date: date,
                                                  repeatType: repeatType, repeatCoefficient: 1, delay: false) { repeats.append($0) }
            model.select(transaction.objectID)
            model.added([transaction] + repeats, undoManager: undoManager, actionName: kind == .income ? "New Income" : "New Expense")
            model.didUseCurrency(currency, wasChosen: chosenCurrency != nil, account: choice)
        }
        MacCurrency.publishIfUnset(data)
        dismiss()
    }
}
