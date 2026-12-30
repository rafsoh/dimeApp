//
//  QuickAddView.swift
//  DimeMac
//
//  The menu bar quick add: type an amount, pick a category, press Return. The menu bar shows today's spending.
//

import AppKit
import Combine
import CoreData
import SwiftUI

struct MenuBarLabel: View {
    /// The bolt at menu bar size, as a template so it follows the menu bar's colour.
    static let icon = DimeIcon.nsImage("dm-bolt", size: 16)

    @EnvironmentObject private var model: MacModel
    @ObservedObject private var appLock = MacAppLock.shared
    @AppStorage("macHidesMenuBarAmount") private var hidesAmount = false

    var body: some View {
        let _ = model.revision
        if hidesAmount || appLock.isLocked {
            Image(nsImage: MenuBarLabel.icon)
        } else {
            let today = model.transactions(in: Calendar.current.dateInterval(of: .day, for: .now) ?? DateInterval())
            HStack(spacing: 4) {
                Image(nsImage: MenuBarLabel.icon)
                Text(MoneyText.string(model.spent(today), currencyCode: model.mainCurrency))
            }
        }
    }
}

struct QuickAddView: View {
    /// Says when a window that keeps this view has opened again.
    var opened: AnyPublisher<Void, Never> = Empty().eraseToAnyPublisher()
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @State private var amountText = ""
    @State private var note = ""
    @State private var categoryID: NSManagedObjectID?
    /// The one picked here, until it's used.
    @State private var pickedAccount: String?
    @State private var income = false
    @AppStorage(IncomeTracking.key, store: dimeDefaults) private var tracksIncome = true
    @State private var added: String?
    @FocusState private var amountFocused: Bool
    /// New Category or New Account, shown in place of the form: a sheet can't open over the menu bar's panel. The
    /// form's values live here, so they're still there when it comes back.
    @State private var creating: Creation?

    private enum Creation { case category, account }

    @State private var chosenCurrency: String?

    private var amount: Double? {
        guard let typed = AmountSum.value(amountText, currencyCode: currency) else { return nil }
        let value = TransactionEditRules.amount(typed: typed, currencyCode: currency)
        return value > 0 ? value : nil
    }

    /// The one picked here, otherwise the last used, as on the iPhone.
    private var accountKey: String { pickedAccount ?? AccountPreferences.lastUsed(among: data.accounts(of: .everyday)).key }

    /// The one picked here, otherwise the account's own, otherwise the last used, as on the iPhone.
    private var currency: String {
        chosenCurrency ?? data.currencyForNewEntry(in: model.choice(forKey: accountKey))
    }

    private var currencyButton: some View {
        CurrencySymbolButton(code: Binding(get: { currency }, set: { code in
            chosenCurrency = code
            amountFocused = true
        }), suggested: [model.currency(of: model.choice(forKey: accountKey)), model.mainCurrency],
        size: DMText.display.size, colour: amountText.isEmpty ? DM.tertiary : DM.ink)
    }

    var body: some View {
        Group {
            switch creating {
            case .category:
                CategorySheet(fixedIncome: income, close: { creating = nil }, onSave: { categoryID = $0.objectID })
            case .account:
                NewAccountSheet(close: { creating = nil }, onAdd: { pickedAccount = $0.key })
            case nil:
                form
            }
        }
    }

    /// The first five categories, with the chosen one always among them.
    private func chips(_ all: [Category]) -> [Category] {
        var chips = Array(all.prefix(5))
        if let chosen = all.first(where: { $0.objectID == categoryID }), !chips.contains(chosen), !chips.isEmpty {
            chips[chips.count - 1] = chosen
        }
        return chips
    }

    @ViewBuilder private var form: some View {
        let _ = model.revision
        let all = data.getAllCategories(income: income)
        let categories = chips(all)
        let today = model.transactions(in: Calendar.current.dateInterval(of: .day, for: .now) ?? DateInterval())
        let currency = currency

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if tracksIncome {
                    Segmented(options: [(false, "Expense"), (true, "Income")], selection: Binding(get: { income }, set: { income = $0; categoryID = nil }))
                }
                Spacer(minLength: 0)
                let spentToday = model.spent(today)
                Text(spentToday > 0 ? "Today \(MoneyText.string(spentToday, currencyCode: model.mainCurrency, sign: .expense))" : "Nothing spent today")
                    .dmText(.detail).foregroundStyle(DM.secondary).lineLimit(1)
            }
            TemplateChips(onLog: log)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                let leads = CurrencyLayout.of(currency).symbolLeads
                if leads { currencyButton }
                TextField("0", text: $amountText)
                    .textFieldStyle(.plain)
                    .dmText(.display)
                    // A symbol after the number sits beside it, not at the panel's far edge.
                    .fixedSize(horizontal: !leads, vertical: false)
                    .focused($amountFocused)
                    .sanitizingSum($amountText, currencyCode: currency)
                    .fittingAmount($amountText, to: currency)
                    .onSubmit(add)
                    .accessibilityLabel("Amount")
                if !leads {
                    currencyButton.padding(.leading, 2)
                    Spacer(minLength: 8)
                }
                if let sum = AmountSum.preview(amountText, currencyCode: currency) {
                    Text(verbatim: sum).dmText(.detail).foregroundStyle(DM.secondary).lineLimit(1).fixedSize().padding(.trailing, 6)
                }
                if let preview = model.conversionPreview(amount, currencyCode: currency, landingIn: model.choice(forKey: accountKey), on: .now) {
                    Text(preview).dmText(.detail).foregroundStyle(DM.secondary).lineLimit(1).fixedSize()
                }
            }
            BoxedTextField(placeholder: String(localized: "Name"), text: $note, onSubmit: add)
            VStack(alignment: .leading, spacing: 6) {
                ForEach([0, 3], id: \.self) { start in
                    HStack(spacing: 6) {
                        ForEach(categories.dropFirst(start).prefix(3), id: \.objectID) { category in
                            CategoryPick(category: category, isOn: categoryID == category.objectID) {
                                categoryID = categoryID == category.objectID ? nil : category.objectID
                            }
                        }
                        // Every category, not just these.
                        if start == 3 {
                            MenuChip(label: String(localized: "Category"), title: String(localized: "More"),
                                     value: all.first { $0.objectID == categoryID }?.wrappedName ?? String(localized: "None")) {
                                var entries = [MenuEntry(title: String(localized: "None"), isOn: categoryID == nil) { categoryID = nil }]
                                entries += model.categoryMenuEntries(income: income, isOn: { $0.objectID == categoryID }) { categoryID = $0.objectID }
                                return entries + [.separator, MenuEntry(title: String(localized: "New Category")) { creating = .category }]
                            } icon: {
                                DimeIcon("tag", size: 16)
                            }
                        }
                    }
                }
            }
            .onAppear {
                // The App Store screenshot shows an expense being filled in.
                guard MacDemo.isStoreShots, amountText.isEmpty else { return }
                amountText = "14.50"
                note = "Poke bowl"
                categoryID = categories.first?.objectID
            }
            AccountChip(label: String(localized: "Account"), accounts: model.everydayChoices, key: Binding(get: { accountKey }, set: { pickedAccount = $0 })) { creating = .account }
            Button(action: add) {
                Text(added ?? (income ? String(localized: "Add Income") : String(localized: "Add Expense"))).frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(amount == nil)
            .padding(.top, 4)
            Button("Open Dime") {
                NSApp.activate(ignoringOtherApps: true)
                if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") ?? false }) {
                    window.deminiaturize(nil)
                    window.makeKeyAndOrderFront(nil)
                } else {
                    openWindow(id: "main")
                }
            }
            .buttonStyle(.plain)
            .dmText(.detail, .medium)
            .foregroundStyle(DM.secondary)
            .frame(maxWidth: .infinity)
        }
        .dmSheet(width: 360)
        .background {
            Button("Expense or Income") { income.toggle(); categoryID = nil }
                .keyboardShortcut(KeyEquivalent(income ? "e" : "i"), modifiers: .command)
                .disabled(!tracksIncome)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .onChange(of: tracksIncome) { _, tracks in
            // Turned off in Settings with an income half typed here.
            if !tracks, income { income = false; categoryID = nil }
        }
        .onAppear { amountFocused = true }
        .onReceive(opened) {
            // Set again even if it's on already: a window that has just opened hasn't given anything the keyboard yet.
            amountFocused = false
            DispatchQueue.main.async { amountFocused = true }
        }
        .onChange(of: currency) { _, code in
            if code != model.mainCurrency.uppercased() { data.ensureLatestExchangeRates() }
        }
    }

    /// Logs a template now. What's typed in the form stays.
    private func log(_ template: TemplateTransaction) {
        guard !template.isGone else { return }
        let currency = template.currencyCode ?? model.mainCurrency
        data.logQuickAddTemplate(template)
        MacCurrency.publishIfUnset(data)
        model.refreshRatesIfForeign(currency)
        showAdded(template.wrappedAmount, currency)
    }

    private func showAdded(_ amount: Double, _ currency: String) {
        added = String(localized: "Added \(MoneyText.string(amount, currencyCode: currency))")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { added = nil }
    }

    private func add() {
        guard let amount else { return }
        let category = categoryID.flatMap { try? data.container.viewContext.existingObject(with: $0) as? Category }
        let choice = model.choice(forKey: accountKey)
        let currency = currency
        _ = data.newTransaction(note: note, category: category, income: income, amount: amount,
                                currencyCode: currency, account: choice.account, date: .now,
                                repeatType: 0, repeatCoefficient: 1, delay: false)
        MacCurrency.publishIfUnset(data)
        model.didUseCurrency(currency, wasChosen: chosenCurrency != nil, account: choice)
        AccountPreferences.record(choice)
        // The next one starts in the last used account, and in its currency or the last used one.
        pickedAccount = nil
        chosenCurrency = nil
        showAdded(amount, currency)
        amountText = ""
        note = ""
    }
}

/// One of the most used categories: a click picks it, another takes it off.
private struct CategoryPick: View {
    @ObservedObject var category: Category
    let isOn: Bool
    let action: () -> Void
    @State private var isHovered = false
    @DMMetric private var height = DM.controlHeight

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                EmojiGlyph(emoji: category.wrappedEmoji)
                Text(category.wrappedName).dmText(.body, .medium).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: height)
            .foregroundStyle(isOn ? DM.inkReversed : DM.ink)
            .background(isOn ? DM.ink : (isHovered ? DM.fillHoverOnCard : DM.fillOnCard), in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .help(category.wrappedName)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
