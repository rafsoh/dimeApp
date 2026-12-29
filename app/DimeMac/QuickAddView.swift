//
//  QuickAddView.swift
//  DimeMac
//
//  The menu bar quick add: type an amount, pick a category, press Return. The menu bar shows today's spending.
//

import AppKit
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
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @State private var amountText = ""
    @State private var note = ""
    @State private var categoryID: NSManagedObjectID?
    @State private var accountKey = AccountChoice.main.key
    @State private var income = false
    @State private var added: String?
    @FocusState private var amountFocused: Bool
    /// New Category or New Account, shown in place of the form: a sheet can't open over the menu bar's panel. The
    /// form's values live here, so they're still there when it comes back.
    @State private var creating: Creation?

    private enum Creation { case category, account }

    private var amount: Double? {
        guard let value = AmountInput.parse(amountText), value > 0 else { return nil }
        return value
    }

    var body: some View {
        Group {
            switch creating {
            case .category:
                CategorySheet(fixedIncome: income, close: { creating = nil }, onSave: { categoryID = $0.objectID })
            case .account:
                NewAccountSheet(close: { creating = nil }, onAdd: { accountKey = $0.key })
            case nil:
                form
            }
        }
    }

    /// The first six categories, with the chosen one always among them.
    private func chips(_ all: [Category]) -> [Category] {
        var chips = Array(all.prefix(6))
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
        let currency = model.currency(of: model.choice(forKey: accountKey))

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(income ? "New income" : "New expense").font(.system(size: 13, weight: .semibold))
                Spacer()
                let spentToday = model.spent(today)
                Text(spentToday > 0 ? "Today −\(MoneyText.string(spentToday, currencyCode: model.mainCurrency))" : "Nothing spent today")
                    .font(.system(size: 12)).foregroundStyle(DM.secondary).monospacedDigit()
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(symbol(currency)).font(.system(size: 30, weight: .semibold)).foregroundStyle(amountText.isEmpty ? DM.tertiary : DM.ink)
                TextField("0", text: $amountText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 30, weight: .semibold))
                    .monospacedDigit()
                    .focused($amountFocused)
                    .sanitizingAmount($amountText)
                    .onSubmit(add)
            }
            FlowChips(categories: categories, selection: $categoryID)
            // Every category, not just the chips.
            MenuField(options: PickOrCreate.options(all, none: String(localized: "No Category")),
                      selection: PickOrCreate.binding($categoryID) { creating = .category })
            HStack(spacing: 8) {
                MenuField(options: PickOrCreate.options(model.everydayChoices), selection: PickOrCreate.binding($accountKey) { creating = .account })
                    .frame(width: 110)
                BoxedTextField(placeholder: "Note", text: $note, onSubmit: add)
            }
            Button(action: add) {
                HStack(spacing: 6) {
                    Text(added ?? (income ? "Add Income" : "Add Expense"))
                    if added == nil { DimeIcon("return", size: 12).opacity(0.6) }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(amount == nil)
            HStack {
                Button("Open Dime") {
                    NSApp.activate(ignoringOtherApps: true)
                    if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") ?? false }) {
                        window.makeKeyAndOrderFront(nil)
                    } else {
                        openWindow(id: "main")
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .underline()
                .foregroundStyle(DM.secondary)
                Spacer()
                Button(income ? "Expense ⌘E" : "Income ⌘I") { income.toggle(); categoryID = nil }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(DM.secondary)
                    .keyboardShortcut(KeyEquivalent(income ? "e" : "i"), modifiers: .command)
            }
        }
        .padding(16)
        .frame(width: 340)
        .background(DM.background)
        .onAppear { amountFocused = true }
    }

    private func symbol(_ currency: String) -> String {
        MoneyText.symbol(for: currency)
    }

    private func add() {
        guard let amount else { return }
        let category = categoryID.flatMap { try? data.container.viewContext.existingObject(with: $0) as? Category }
        let choice = model.choice(forKey: accountKey)
        _ = data.newTransaction(note: note, category: category, income: income, amount: amount,
                                currencyCode: model.currency(of: choice), account: choice.account, date: .now,
                                repeatType: 0, repeatCoefficient: 1, delay: false)
        MacCurrency.publishIfUnset(data)
        added = "Added \(MoneyText.string(amount, currencyCode: model.currency(of: choice)))"
        amountText = ""
        note = ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { added = nil }
    }
}

/// Category chips that wrap onto a second line.
private struct FlowChips: View {
    let categories: [Category]
    @Binding var selection: NSManagedObjectID?

    var body: some View {
        let rows = stride(from: 0, to: categories.count, by: 3).map { Array(categories[$0..<min($0 + 3, categories.count)]) }
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(spacing: 6) {
                    ForEach(rows[index], id: \.objectID) { category in
                        let isOn = selection == category.objectID
                        Button {
                            selection = isOn ? nil : category.objectID
                        } label: {
                            HStack(spacing: 6) {
                                EmojiTile(emoji: category.wrappedEmoji, colour: category.wrappedColour, size: 18)
                                Text(category.wrappedName).font(.system(size: 12.5)).lineLimit(1)
                            }
                            .padding(.leading, 5)
                            .padding(.trailing, 10)
                            .frame(height: 28)
                            .foregroundStyle(isOn ? DM.inkReversed : DM.ink)
                            .background(isOn ? DM.ink : DM.track, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
