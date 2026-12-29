//
//  TransactionEditor.swift
//  DimeMac
//
//  New Transaction: an expense, income or a transfer. The amount and name are typed, and everything else is a chip,
//  the same ones as on a transaction opened in the Log.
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
    /// The main window's, so it can be undone there once the sheet is gone.
    let undoManager: UndoManager?

    /// What New Category… or New Account… opened a sheet for. The sheet sits over this one, so what's typed stays.
    private enum Creation: String, Identifiable {
        case category, account, toAccount
        var id: String { rawValue }
    }

    private enum Field { case amount, name }

    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @Environment(\.dismiss) private var dismiss
    @StateObject private var form = TransactionForm()
    @State private var creating: Creation?
    /// "Added $4.50", after ⌘Return.
    @State private var added: String?
    @FocusState private var focus: Field?

    private var isNew: Bool { request.editing == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if isNew {
                    Segmented(options: [(TransactionForm.Kind.expense, "Expense"), (.income, "Income"), (.transfer, "Transfer")], selection: $form.draft.kind)
                } else {
                    Text("Edit Transaction").dmText(.heading)
                }
                Spacer(minLength: 0)
                CurrencySymbolButton(code: Binding(get: { form.currency }, set: { code in
                    form.pickCurrency(code)
                    focus = .amount
                }), suggested: form.suggestedCurrencies, showsCode: true)
            }

            amount.padding(.top, 20)

            TextField(form.draft.kind == .transfer ? "Note" : "Name", text: $form.draft.name)
                .textFieldStyle(.plain)
                .dmText(.body)
                .focused($focus, equals: .name)
                .accessibilityIdentifier("name")
                .padding(.top, 4)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    propertyChips
                    momentChips
                }
                // Long names: the date and repeat go on their own line.
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) { propertyChips }
                    HStack(spacing: 6) { momentChips }
                }
            }
            .padding(.top, 16)

            HStack(spacing: 8) {
                Text(verbatim: hint).dmText(.detail).foregroundStyle(DM.secondary).lineLimit(2)
                    .accessibilityIdentifier("editorHint")
                Spacer(minLength: 12)
                Button("Cancel") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(saveTitle, action: save)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!form.canSave)
            }
            .padding(.top, 20)
            .background {
                if isNew {
                    Button("Add and Start Another", action: saveAndStartAnother)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(!form.canSave)
                        .opacity(0)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(20)
        .frame(width: 520)
        .environment(\.dmOnCard, true)
        .background(DM.card)
        .onSubmit(save)
        .onAppear {
            form.load(request, model: model, data: data)
            if MacDemo.isStoreShots, isNew {
                // The App Store screenshot shows an expense being filled in.
                form.draft.amountText = "24.60"
                form.draft.name = "Dinner with Sam"
                form.draft.categoryID = form.categories.first?.objectID
            }
            focus = .amount
        }
        .onChange(of: form.draft.amountText) { _, text in if !text.isEmpty { added = nil } }
        .sheet(item: $creating) { creation in
            switch creation {
            case .category:
                CategorySheet(fixedIncome: form.draft.kind == .income, onSave: { form.draft.categoryID = $0.objectID })
                    .environmentObject(data)
            case .account:
                NewAccountSheet(onAdd: { form.draft.accountKey = $0.key }).environmentObject(data).environmentObject(model)
            case .toAccount:
                NewAccountSheet(onAdd: { form.draft.toAccountKey = $0.key }).environmentObject(data).environmentObject(model)
            }
        }
    }

    private var amount: some View {
        let leads = CurrencyLayout.of(form.currency).symbolLeads
        let symbol = Text(verbatim: MoneyText.symbol(for: form.currency)).dmText(.display)
            .foregroundStyle(form.draft.amountText.isEmpty ? DM.tertiary : DM.ink)
        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            if leads { symbol }
            TextField("0", text: $form.draft.amountText)
                .textFieldStyle(.plain)
                .dmText(.display)
                .fixedSize()
                .focused($focus, equals: .amount)
                .amountField(of: form)
                .accessibilityLabel("Amount")
                .accessibilityIdentifier("amount")
            if !leads { symbol.padding(.leading, 4) }
            Spacer(minLength: 12)
            if let preview = form.conversionPreview {
                Text(verbatim: preview).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1)
            }
        }
        // Anywhere on the line starts typing the amount.
        .contentShape(Rectangle())
        .onTapGesture { focus = .amount }
    }

    @ViewBuilder private var propertyChips: some View {
        if form.draft.kind == .transfer {
            AccountChip(label: String(localized: "From"), accounts: form.accounts, key: $form.draft.accountKey) { creating = .account }
                .accessibilityIdentifier("editorAccount")
            Image(systemName: "arrow.forward").font(.system(size: 11, weight: .semibold)).foregroundStyle(DM.secondary).accessibilityHidden(true)
            AccountChip(label: String(localized: "To"), accounts: form.accounts, key: $form.draft.toAccountKey) { creating = .toAccount }
                .accessibilityIdentifier("editorToAccount")
        } else {
            CategoryChip(form: form) { creating = .category }
                .accessibilityIdentifier("editorCategory")
            AccountChip(label: String(localized: "Account"), accounts: form.accounts, key: $form.draft.accountKey) { creating = .account }
                .accessibilityIdentifier("editorAccount")
        }
    }

    @ViewBuilder private var momentChips: some View {
        DateChip(date: $form.draft.date)
        RepeatChip(type: $form.draft.repeatType)
    }

    private var hint: String {
        if form.draft.kind == .transfer, form.draft.accountKey == form.draft.toAccountKey {
            return form.accounts.count < 2 ? String(localized: "A transfer needs a second account.") : String(localized: "Pick two different accounts.")
        }
        if let added { return added }
        return isNew ? String(localized: "⌘↩ adds and starts another") : ""
    }

    private var saveTitle: String {
        guard isNew else { return "Save" }
        switch form.draft.kind {
        case .expense: return "Add Expense"
        case .income: return "Add Income"
        case .transfer: return "Add Transfer"
        }
    }

    private func save() {
        if form.save(undoManager: undoManager) { dismiss() }
    }

    private func saveAndStartAnother() {
        guard let amount = form.amount else { return }
        let text = MoneyText.string(amount, currencyCode: form.currency)
        guard form.save(undoManager: undoManager) else { return }
        form.startAnother()
        added = String(localized: "Added \(text)")
        focus = .amount
    }
}
