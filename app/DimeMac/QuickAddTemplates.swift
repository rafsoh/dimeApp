//
//  QuickAddTemplates.swift
//  DimeMac
//
//  Quick Add templates, the iPhone's own up to four: Quick Add and the widgets log each with one click. Settings >
//  General adds, edits, reorders and deletes them. Changing one never changes what's been logged with it.
//

import CoreData
import SwiftUI

/// What the template sheet is open for.
struct TemplateRequest: Identifiable {
    /// Nil for a new one.
    var editing: TemplateTransaction?
    var id: String { editing?.objectID.uriRepresentation().absoluteString ?? "new" }
}

// MARK: - Settings

struct QuickAddTemplatesGroup: View {
    @EnvironmentObject private var data: DataController
    @EnvironmentObject private var model: MacModel
    @State private var request: TemplateRequest?

    var body: some View {
        let _ = model.revision
        let templates = data.quickAddTemplates()
        SettingsGroup(title: "Quick Add templates") {
            ForEach(templates, id: \.objectID) { template in
                TemplateRow(template: template) { request = TemplateRequest(editing: template) }
                    .contextMenu { menu(template, in: templates) }
            }
            SettingsRow(title: "New template", detail: String(localized: "Up to \(TemplateTransaction.quickAddLimit), logged with one click in Quick Add and the widgets.")) {
                Button("Add…") { request = TemplateRequest() }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(templates.count >= TemplateTransaction.quickAddLimit)
                    .accessibilityIdentifier("newTemplate")
            }
        }
        .sheet(item: $request) { request in
            TemplateSheet(editing: request.editing).environmentObject(data).environmentObject(model)
        }
    }

    @ViewBuilder private func menu(_ template: TemplateTransaction, in templates: [TemplateTransaction]) -> some View {
        let index = templates.firstIndex(of: template) ?? 0
        Button("Edit") { request = TemplateRequest(editing: template) }
        Divider()
        Button("Move Up") { data.moveQuickAddTemplates(fromOffsets: [index], toOffset: index - 1) }.disabled(index == 0)
        Button("Move Down") { data.moveQuickAddTemplates(fromOffsets: [index], toOffset: index + 2) }.disabled(index >= templates.count - 1)
        Divider()
        Button("Delete", role: .destructive) { data.deleteQuickAddTemplate(template) }
    }
}

private struct TemplateRow: View {
    @ObservedObject var template: TemplateTransaction
    let onOpen: () -> Void
    @EnvironmentObject private var model: MacModel
    @DMMetric private var height = DM.row

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                TemplateGlyph(template: template)
                Text(verbatim: template.displayTitle).dmText(.body).lineLimit(1)
                Spacer(minLength: 12)
                MoneyText(amount: template.wrappedAmount, currencyCode: template.currencyCode ?? model.mainCurrency,
                          sign: template.income ? .income : .none, colour: DM.secondary, style: .body)
                DimeIcon("chevron.right", size: 12).foregroundStyle(DM.secondary)
            }
            .foregroundStyle(DM.ink)
            .frame(height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Edits the template")
    }
}

private struct TemplateGlyph: View {
    @ObservedObject var template: TemplateTransaction

    var body: some View {
        if template.category == nil { DimeIcon("tag", size: 16) } else { EmojiGlyph(emoji: template.wrappedEmoji) }
    }
}

// MARK: - The sheet

struct TemplateSheet: View {
    let editing: TemplateTransaction?
    @EnvironmentObject private var data: DataController
    @EnvironmentObject private var model: MacModel
    @Environment(\.dismiss) private var dismiss
    @TracksIncome private var tracksIncome
    @State private var isLoaded = false
    @State private var income = false
    @State private var amountText = ""
    /// The text of the amount as saved, so opening one never rounds it.
    @State private var storedText = ""
    @State private var chosenCurrency: String?
    @State private var name = ""
    @State private var categoryID: NSManagedObjectID?
    @State private var accountKey = AccountChoice.main.key
    @State private var confirmsDelete = false

    private var currency: String {
        if let chosenCurrency { return chosenCurrency }
        if let editing { return (editing.currencyCode ?? model.mainCurrency).uppercased() }
        return data.currencyForNewEntry(in: model.choice(forKey: accountKey))
    }

    private var amount: Double? {
        guard let typed = AmountInput.parse(amountText) else { return nil }
        let isUnchanged = editing != nil && amountText == storedText && chosenCurrency == nil
        let value = TransactionEditRules.amount(typed: typed, stored: editing?.wrappedAmount, isUnchanged: isUnchanged, currencyCode: currency)
        return value > 0 ? value : nil
    }

    var body: some View {
        let sections = model.categorySections(income: income)
        let categories = sections.flatMap(\.categories)
        // Each group's name goes above its first category, as in the other category menus.
        let headers = sections.compactMap { section -> (NSManagedObjectID?, String)? in
            guard let group = section.group, let first = section.categories.first else { return nil }
            return (first.objectID, group.wrappedName)
        }
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(editing == nil ? "New Template" : "Edit Template").dmText(.heading)
                Spacer()
                if tracksIncome || income {
                    Segmented(options: [(false, "Expense"), (true, "Income")],
                              selection: Binding(get: { income }, set: { if $0 != income { income = $0; categoryID = nil } }))
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                row("Amount") {
                    HStack(spacing: 6) {
                        AmountField(text: $amountText, currencyCode: currency, startsFocused: true)
                            .sanitizingAmount($amountText, currencyCode: currency, stored: storedText)
                            .fittingAmount($amountText, to: currency) { editing != nil && chosenCurrency == nil }
                            .accessibilityIdentifier("templateAmount")
                        CurrencySymbolButton(code: Binding(get: { currency }, set: { chosenCurrency = $0 }),
                                             suggested: [model.currency(of: model.choice(forKey: accountKey)), model.mainCurrency], showsCode: true)
                    }
                }
                row("Name") { BoxedTextField(placeholder: String(localized: "Name"), text: $name, onSubmit: save) }
                row("Category") {
                    MenuField(options: [(NSManagedObjectID?.none, String(localized: "None"))] + categories.map { (Optional($0.objectID), $0.wrappedName) },
                              selection: $categoryID,
                              headers: Dictionary(headers, uniquingKeysWith: { first, _ in first }),
                              emojis: Dictionary(categories.map { (Optional($0.objectID), $0.wrappedEmoji) }, uniquingKeysWith: { first, _ in first }))
                }
                row("Account") { MenuField(options: accounts.map { ($0.key, $0.name) }, selection: $accountKey) }
            }
            HStack(spacing: 8) {
                if editing != nil {
                    Button("Delete Template…") { confirmsDelete = true }.buttonStyle(SecondaryButtonStyle(destructive: true))
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button(editing == nil ? "Add Template" : "Save", action: save)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(amount == nil)
            }
        }
        .dmSheet(width: 440)
        .onAppear(perform: load)
        .confirmationDialog("Delete Template?", isPresented: $confirmsDelete) {
            Button("Delete", role: .destructive) {
                if let editing { data.deleteQuickAddTemplate(editing) }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Transactions you've logged with it stay as they are.")
        }
    }

    /// Everyday accounts, and the template's own if it's another kind, so saving never moves it.
    private var accounts: [AccountChoice] {
        var choices = model.everydayChoices
        if let own = editing?.accountChoice, !choices.contains(where: { $0.key == own.key }) { choices.append(own) }
        return choices
    }

    private func row<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        GridRow {
            Text(title).dmText(.detail).foregroundStyle(DM.secondary)
                .frame(width: 64, alignment: .trailing)
                .gridColumnAlignment(.trailing)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func load() {
        guard !isLoaded else { return }
        isLoaded = true
        guard let editing else { return }
        income = editing.income
        amountText = AmountInput.sanitized(AmountInput.text(for: editing.wrappedAmount))
        storedText = amountText
        name = editing.wrappedNote
        categoryID = editing.category?.objectID
        accountKey = editing.accountChoice.key
    }

    private func save() {
        guard let amount else { return }
        let context = data.container.viewContext
        let template: TemplateTransaction
        if let editing {
            // Deleted meanwhile, say on the iPhone: saving would bring it back.
            guard !editing.isGone else { return dismiss() }
            template = editing
        } else {
            guard data.canAddQuickAddTemplate else { return dismiss() }
            // Worked out before inserting, or the new template counts itself.
            let order = data.nextQuickAddOrder
            template = TemplateTransaction(context: context)
            template.id = UUID()
            template.order = order
        }
        let account = accounts.first { $0.key == accountKey } ?? .main
        template.note = name.trimmingCharacters(in: .whitespacesAndNewlines)
        template.amount = amount
        template.income = income
        template.category = categoryID.flatMap { try? context.existingObject(with: $0) as? Category }
        template.account = account.account
        template.currencyCode = currency
        template.recurringType = 0
        template.recurringCoefficient = 0
        model.didUseCurrency(currency, wasChosen: chosenCurrency != nil, account: account)
        data.save()
        dismiss()
    }
}

// MARK: - In Quick Add

/// The templates above Quick Add's form. A click logs one now, as the widget does.
struct TemplateChips: View {
    let onLog: (TemplateTransaction) -> Void
    @EnvironmentObject private var data: DataController
    @EnvironmentObject private var model: MacModel
    @TracksIncome private var tracksIncome

    var body: some View {
        let templates = data.quickAddTemplates().filter { tracksIncome || !$0.income }
        if !templates.isEmpty {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                ForEach(templates, id: \.objectID) { template in TemplateChip(template: template) { onLog(template) } }
            }
        }
    }
}

private struct TemplateChip: View {
    @ObservedObject var template: TemplateTransaction
    let action: () -> Void
    @EnvironmentObject private var model: MacModel
    @State private var isHovered = false
    @DMMetric private var height = DM.controlHeight

    var body: some View {
        let amount = MoneyText.string(template.wrappedAmount, currencyCode: template.currencyCode ?? model.mainCurrency, sign: template.income ? .income : .none)
        Button(action: action) {
            // Two of these share Quick Add's width, so the gaps are tight enough for a name like "Taxi home".
            HStack(spacing: 0) {
                TemplateGlyph(template: template).padding(.trailing, 6)
                Text(verbatim: template.displayTitle).dmText(.body, .medium).lineLimit(1)
                Spacer(minLength: 6)
                Text(verbatim: amount).dmText(.detail).foregroundStyle(DM.secondary).lineLimit(1).layoutPriority(1)
            }
            .foregroundStyle(DM.ink)
            .padding(.horizontal, 8)
            .frame(height: height)
            .background(isHovered ? DM.fillHoverOnCard : DM.fillOnCard, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .help("Log \(template.displayTitle), \(amount)")
        .accessibilityLabel("Log \(template.displayTitle), \(amount)")
    }
}
