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

    @StateObject private var form = TransactionForm()
    @FocusState private var amountFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if request.editing == nil {
                Segmented(options: [(TransactionForm.Kind.expense, "Expense"), (.income, "Income"), (.transfer, "Transfer")], selection: $form.draft.kind)
                    .padding(.top, 16)
            }

            VStack(spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    if CurrencyLayout.of(form.currency).symbolLeads { currencyButton }
                    TextField("0", text: $form.draft.amountText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 34, weight: .semibold))
                        .monospacedDigit()
                        .fixedSize()
                        .focused($amountFocused)
                        .amountField(of: form)
                        .accessibilityIdentifier("amount")
                    if !CurrencyLayout.of(form.currency).symbolLeads { currencyButton }
                }
                Text([Locale.current.localizedString(forCurrencyCode: form.currency) ?? form.currency, form.conversionPreview].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(DM.secondary).monospacedDigit()
                    .accessibilityIdentifier("currencyName")
            }
            .padding(.top, 18)
            .padding(.bottom, 18)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                if form.draft.kind == .transfer {
                    row("From") { accountPicker($form.draft.accountKey) }
                    row("To") { accountPicker($form.draft.toAccountKey) }
                    row("Note") { BoxedTextField(placeholder: "Optional", text: $form.draft.name, onSubmit: save) }
                } else {
                    row("Name") { BoxedTextField(placeholder: form.draft.kind == .income ? "Salary" : "Lunch with Sam", text: $form.draft.name, onSubmit: save) }
                    row("Category") {
                        MenuField(options: [(NSManagedObjectID?.none, "None")]
                                      + form.categories.map { (Optional($0.objectID), "\($0.wrappedEmoji)  \($0.wrappedName)") },
                                  selection: $form.draft.categoryID)
                    }
                    row("Account") { accountPicker($form.draft.accountKey) }
                }
                row("Date") { DateField(date: $form.draft.date) }
                row("Repeat") {
                    MenuField(options: [(0, "Never"), (1, "Daily"), (2, "Weekly"), (3, "Monthly")], selection: $form.draft.repeatType)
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
                    .disabled(!form.canSave)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .padding(.top, 8)
        }
        .frame(width: 460)
        .background(DM.background)
        .onAppear {
            form.load(request, model: model, data: data)
            if MacDemo.isStoreShots, request.editing == nil {
                // The App Store screenshot shows an expense being filled in.
                form.draft.amountText = "24.60"
                form.draft.name = "Dinner with Sam"
                form.draft.categoryID = form.categories.first?.objectID
            }
            amountFocused = true
        }
    }

    private var saveTitle: String {
        if request.editing != nil { return "Save" }
        switch form.draft.kind {
        case .expense: return "Add Expense"
        case .income: return "Add Income"
        case .transfer: return "Add Transfer"
        }
    }

    private var currencyButton: some View {
        CurrencySymbolButton(code: Binding(get: { form.currency }, set: { code in
            form.pickCurrency(code)
            amountFocused = true
        }),
                             suggested: form.suggestedCurrencies,
                             size: 34, colour: form.draft.amountText.isEmpty ? DM.tertiary : DM.ink)
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        GridRow {
            Text(label).font(.system(size: 12)).foregroundStyle(DM.secondary).frame(width: 64, alignment: .trailing).gridColumnAlignment(.trailing)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func accountPicker(_ selection: Binding<String>) -> some View {
        MenuField(options: form.accounts.map { ($0.key, $0.name) }, selection: selection)
    }

    private func save() {
        if form.save(undoManager: undoManager) { dismiss() }
    }
}
