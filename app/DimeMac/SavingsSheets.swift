//
//  SavingsSheets.swift
//  DimeMac
//
//  Everything done to a goal or debt: making and editing one, moving money in and out, and deleting it. Also deleting
//  an everyday account. All of it saves through the same shared code as the iPhone.
//

import CoreData
import SwiftUI

// MARK: - Goal and debt editor

struct SavingsSheet: View {
    /// The goal or debt being edited, or nil for a new one.
    var editing: Account?

    private enum Timing: Hashable { case anyTime, byDate, everyMonth }

    @EnvironmentObject private var data: DataController
    @EnvironmentObject private var model: MacModel
    @Environment(\.dismiss) private var dismiss

    @State private var newIsDebt: Bool
    @State private var name = ""
    /// Picked here. Until one is, the icon suits the name, as on the iPhone.
    @State private var pickedSymbol: String?
    @State private var amountText = ""
    @State private var savedText = ""
    @State private var rateText = ""
    @State private var paymentText = ""
    @State private var timing = Timing.anyTime
    @State private var deadline = Calendar.current.date(byAdding: .year, value: 1, to: .now) ?? .now
    /// What was owed when the sheet opened, as text. Left as it was, what's owed isn't written, so a payment that
    /// syncs meanwhile isn't undone.
    @State private var originalAmountText: String?
    @State private var problem: String?
    @State private var loaded = false

    init(editing: Account? = nil, isDebt: Bool = false) {
        self.editing = editing
        _newIsDebt = State(initialValue: isDebt)
    }

    private static let goalSymbols = ["target", "airplane", "house", "car", "gift", "graduationcap", "heart", "umbrella"]
    private static let debtSymbols = ["creditcard", "car", "house", "graduationcap", "building.columns", "banknote"]

    private var isDebt: Bool { editing?.isDebt ?? newIsDebt }
    private var currency: String { editing?.currency(mainCurrency: model.mainCurrency) ?? model.mainCurrency }
    private var nameError: DataController.AccountNameError { data.accountNameCheck(name, editing: editing.map(AccountChoice.account)) }

    private var symbol: String {
        if let pickedSymbol { return pickedSymbol }
        let guessed = AccountIcons.guess(for: name)
        return guessed == AccountIcons.defaultSymbol ? (isDebt ? "creditcard" : "target") : guessed
    }

    private var symbols: [String] {
        let usual = isDebt ? Self.debtSymbols : Self.goalSymbols
        // One picked on the iPhone, or guessed from the name, is shown too.
        return usual.contains(symbol) ? usual : [symbol] + usual.dropLast()
    }

    /// A debt that's been paid off can be saved owing nothing.
    private var canSave: Bool {
        nameError == .none && (number(amountText) > 0 || (isDebt && editing != nil))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 15, weight: .semibold)).padding(.bottom, 16)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                if editing == nil {
                    row("Kind") { Segmented(options: [(false, String(localized: "Goal")), (true, String(localized: "Debt"))], selection: $newIsDebt, fills: true) }
                }
                row("Name") {
                    BoxedTextField(placeholder: isDebt ? String(localized: "Car loan") : String(localized: "Japan trip"), text: $name)
                        .accessibilityIdentifier("savingsName")
                }
                row("Icon") { icons }
                if isDebt {
                    row("Owed now") { AmountField(text: $amountText, currencyCode: currency).accessibilityIdentifier("savingsAmount") }
                    row("Interest") {
                        FieldBox {
                            TextField("0", text: $rateText).textFieldStyle(.plain).multilineTextAlignment(.trailing).monospacedDigit()
                                .sanitizingAmount($rateText)
                            Text("% a year").foregroundStyle(DM.secondary)
                        }
                    }
                    row("Payment") {
                        HStack(spacing: 8) {
                            AmountField(text: $paymentText, currencyCode: currency)
                            Text("a month").font(.system(size: 13)).foregroundStyle(DM.secondary).fixedSize()
                        }
                    }
                } else {
                    row("Save") { AmountField(text: $amountText, currencyCode: currency).accessibilityIdentifier("savingsAmount") }
                    row("When") {
                        HStack(spacing: 8) {
                            MenuField(options: [(Timing.anyTime, String(localized: "No deadline")), (.byDate, String(localized: "By a date")),
                                                (.everyMonth, String(localized: "Every month"))], selection: $timing)
                                .accessibilityIdentifier("savingsTiming")
                            if timing == .byDate { DeadlineField(date: $deadline) }
                        }
                    }
                    row("Already in it") { AmountField(text: $savedText, currencyCode: currency) }
                }
            }
            Text(note.text)
                .font(.system(size: 12))
                .foregroundStyle(note.isProblem ? DM.over : DM.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .padding(.leading, 96)
                .padding(.vertical, 4)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button(saveTitle, action: save).buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction).disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(DM.background)
        .onAppear(perform: load)
        .onChange(of: newIsDebt) { pickedSymbol = nil }
        .onChange(of: name) { problem = nil }
    }

    private var title: String {
        if editing == nil { return isDebt ? String(localized: "New Debt") : String(localized: "New Goal") }
        return isDebt ? String(localized: "Edit Debt") : String(localized: "Edit Goal")
    }

    private var saveTitle: String {
        if editing != nil { return String(localized: "Save") }
        return isDebt ? String(localized: "Add Debt") : String(localized: "Add Goal")
    }

    private var icons: some View {
        HStack(spacing: 6) {
            ForEach(symbols, id: \.self) { item in
                let isOn = symbol == item
                Button { pickedSymbol = item } label: {
                    AccountSymbol(symbol: item, size: 12)
                        .foregroundStyle(isOn ? DM.inkReversed : DM.secondary)
                        .frame(width: 30, height: 28)
                        .background(isOn ? DM.ink : DM.track, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private func row<Content: View>(_ label: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        GridRow {
            Text(label).font(.system(size: 12)).foregroundStyle(DM.secondary)
                .frame(width: 84, alignment: .trailing)
                .gridColumnAlignment(.trailing)
            content().frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        }
    }

    /// A problem, or the iPhone's hint: what a deadline takes each month, or when a debt ends.
    private var note: (text: String, isProblem: Bool) {
        if let problem { return (problem, true) }
        if nameError == .duplicateName { return (String(localized: "You already have an account, goal or debt with this name."), true) }
        let amount = number(amountText)
        if isDebt {
            let payment = number(paymentText)
            guard amount > 0, payment > 0 else { return (" ", false) }
            guard let projection = DebtProjection.make(owed: amount, yearlyRate: number(rateText), payment: payment) else {
                return (String(localized: "That payment doesn't cover the interest, so this debt won't go down."), true)
            }
            let date = projection.payoffDate().formatted(.dateTime.month(.wide).year())
            guard projection.interest >= 1 else { return (String(localized: "Paid off around \(date)."), false) }
            let interest = MoneyText.string(projection.interest, currencyCode: currency, showCents: false)
            return (String(localized: "Paid off around \(date), with about \(interest) in interest."), false)
        }
        guard timing == .byDate, amount > 0 else { return (" ", false) }
        var saved = number(savedText)
        if let editing { saved += editing.balance(using: model.converter).value - editing.startingBalance }
        let progress = GoalProgress(saved: saved, target: amount, deadline: deadline, repeatsMonthly: false, savedThisMonth: 0, now: .now)
        if progress.isReached { return (String(localized: "Already saved."), false) }
        guard let perMonth = progress.perMonth else { return (" ", false) }
        return (String(localized: "≈ \(MoneyText.string(perMonth, currencyCode: currency, showCents: false)) a month"), false)
    }

    private func number(_ text: String) -> Double { AmountInput.parse(text) ?? 0 }

    private func text(_ value: Double) -> String { value == 0 ? "" : AmountInput.text(for: value) }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let editing else { return }
        name = editing.wrappedName
        pickedSymbol = editing.wrappedSymbol
        if editing.isDebt {
            // Rounded to the currency's cents: a balance adds up many transactions.
            let scale = pow(10, Double(CurrencyDigits.fractionDigits(for: currency)))
            let owed = max(-editing.balance(using: model.converter).value, 0)
            amountText = text((owed * scale).rounded() / scale)
            originalAmountText = amountText
            rateText = text(editing.interestRate)
            paymentText = text(editing.paymentAmount)
        } else {
            amountText = text(editing.targetAmount)
            savedText = text(editing.startingBalance)
            timing = editing.repeatsMonthly ? .everyMonth : (editing.targetDate == nil ? .anyTime : .byDate)
            if let date = editing.targetDate { deadline = date }
        }
    }

    private func save() {
        guard canSave else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let date = timing == .byDate ? deadline : nil
        if let editing {
            guard !editing.isGone else {
                problem = String(localized: "This was deleted on another device.")
                return
            }
            if editing.isDebt {
                data.updateDebt(editing, name: trimmed, symbol: symbol, owed: amountText == originalAmountText ? nil : number(amountText),
                                yearlyRate: number(rateText), payment: number(paymentText))
            } else {
                data.updateGoal(editing, name: trimmed, symbol: symbol, target: number(amountText), repeatsMonthly: timing == .everyMonth,
                                deadline: date, alreadySaved: number(savedText))
            }
        } else {
            let account = isDebt
                ? data.addDebt(named: trimmed, symbol: symbol, owed: number(amountText), yearlyRate: number(rateText), payment: number(paymentText))
                : data.addGoal(named: trimmed, symbol: symbol, target: number(amountText), repeatsMonthly: timing == .everyMonth,
                               deadline: date, alreadySaved: number(savedText))
            MacCurrency.stamp(account, with: model.mainCurrency)
            data.save()
        }
        dismiss()
    }
}

/// A goal's deadline: today or later, or the date it already has.
private struct DeadlineField: View {
    @Binding var date: Date
    @State private var showsPicker = false

    var body: some View {
        Button { showsPicker = true } label: {
            FieldBox(isFocused: showsPicker) {
                Text(date.formatted(.dateTime.day().month(.abbreviated).year())).foregroundStyle(DM.ink).lineLimit(1)
                Spacer(minLength: 4)
                DimeIcon("updown", size: 12).foregroundStyle(DM.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showsPicker, arrowEdge: .bottom) {
            DatePicker("Deadline", selection: $date, in: min(date, Calendar.current.startOfDay(for: .now))..., displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .padding(12)
        }
    }
}

// MARK: - Moving money

/// What a goal's or debt's buttons do. Goals take money in and out; debts take payments and new charges.
enum SavingsAction: String, Identifiable {
    case addMoney, takeOut, pay, charge
    var id: String { rawValue }

    var title: String {
        switch self {
        case .addMoney: return String(localized: "Add Money")
        case .takeOut: return String(localized: "Take Out")
        case .pay: return String(localized: "Record Payment")
        case .charge: return String(localized: "Add Charge")
        }
    }
}

struct SavingsMoneySheet: View {
    @ObservedObject var account: Account
    let action: SavingsAction

    @EnvironmentObject private var data: DataController
    @EnvironmentObject private var model: MacModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager

    @State private var amountText = ""
    @State private var otherKey = AccountChoice.main.key
    @State private var note = ""
    @State private var date = Date()
    @State private var problem: String?
    @State private var loaded = false

    private var here: AccountChoice { .account(account) }
    private var other: AccountChoice { model.choice(forKey: otherKey) }
    /// The account the money leaves.
    private var source: AccountChoice { action == .addMoney || action == .pay ? other : here }
    /// As in the transaction editor: the amount is in the currency of the account it leaves.
    private var currency: String { model.currency(of: source) }
    private var amount: Double { AmountInput.parse(amountText) ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(action.title).font(.system(size: 15, weight: .semibold))
            Text(account.isGone ? "" : account.wrappedName).font(.system(size: 13)).foregroundStyle(DM.secondary).padding(.bottom, 16)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                row("Amount") { AmountField(text: $amountText, currencyCode: currency).accessibilityIdentifier("moneyAmount") }
                if action != .charge {
                    row(action == .takeOut ? "To" : "From") {
                        MenuField(options: model.everydayChoices.map { ($0.key, $0.name) }, selection: $otherKey)
                    }
                }
                row("Date") { DateField(date: $date) }
                row("Note") { BoxedTextField(placeholder: String(localized: "Optional"), text: $note) }
            }
            Text(problem ?? hint)
                .font(.system(size: 12))
                .foregroundStyle(problem == nil ? DM.secondary : DM.over)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .padding(.leading, 76)
                .padding(.vertical, 4)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button(action.title, action: save).buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction).disabled(amount <= 0)
            }
        }
        .padding(20)
        .frame(width: 400)
        .background(DM.background)
        .onAppear(perform: load)
        .onChange(of: amountText) { problem = nil }
        .onChange(of: date) { problem = nil }
        .onChange(of: otherKey) { problem = nil }
    }

    private var hint: String {
        action == .pay && !account.isGone && account.interestRate > 0
            ? String(localized: "The first payment of a month covers that month’s interest, which counts as spending.") : " "
    }

    private func row<Content: View>(_ label: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        GridRow {
            Text(label).font(.system(size: 12)).foregroundStyle(DM.secondary)
                .frame(width: 64, alignment: .trailing)
                .gridColumnAlignment(.trailing)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        otherKey = AccountPreferences.lastUsed(among: data.accounts(of: .everyday)).key
        // A payment starts as the debt's monthly one, when it's paid from an account in the same currency.
        if action == .pay, account.paymentAmount > 0, currency == model.currency(of: here) {
            amountText = AmountInput.text(for: account.paymentAmount)
        }
    }

    private func save() {
        guard amount > 0 else { return }
        guard !account.isGone else {
            problem = String(localized: "This was deleted on another device.")
            return
        }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if action == .charge {
            let transaction = data.newTransaction(note: trimmed, category: nil, income: false, amount: amount, currencyCode: currency,
                                                  account: account, date: date, repeatType: 0, repeatCoefficient: 1, delay: false)
            model.added([transaction], undoManager: undoManager, actionName: action.title)
        } else {
            // As on the iPhone: interest can't be worked out without a rate for the payment's day.
            if action == .pay, account.interestRate > 0, !data.canPricePayment(to: account, currency: currency, on: date) {
                data.refreshExchangeRates(force: true, including: [date])
                problem = String(localized: "There’s no exchange rate for this payment yet. Try again in a moment.")
                return
            }
            let legs = data.saveTransfer(from: source, to: action == .takeOut ? other : here, amount: amount,
                                         currencyCode: currency, date: date, note: trimmed)
            model.added([legs.outgoing], undoManager: undoManager, actionName: action.title)
        }
        dismiss()
    }
}

// MARK: - Deleting

/// Deletes a goal, a debt or an everyday account, saying first what happens to what's in it.
struct DeleteAccountSheet: View {
    @ObservedObject var account: Account

    @EnvironmentObject private var data: DataController
    @EnvironmentObject private var model: MacModel
    @Environment(\.dismiss) private var dismiss
    @State private var deletesContents = false
    @State private var destinationKey = AccountChoice.main.key

    private var isGone: Bool { account.isGone }
    private var isSavings: Bool { !isGone && (account.isGoal || account.isDebt) }
    private var destinations: [AccountChoice] { model.everydayChoices.filter { $0 != .account(account) } }
    private var destination: AccountChoice { destinations.first { $0.key == destinationKey } ?? .main }

    private var transactions: [Transaction] {
        isGone ? [] : (account.transactions as? Set<Transaction> ?? []).filter { !$0.isGone }
    }

    private var hasTemplates: Bool {
        !isGone && (account.templates as? Set<TemplateTransaction> ?? []).contains { !$0.isGone }
    }

    var body: some View {
        let transactions = transactions
        let asks = !isSavings && (!transactions.isEmpty || hasTemplates)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(isGone ? "" : String(localized: "Delete ‘\(account.wrappedName)’?")).font(.system(size: 15, weight: .semibold))
                Text(message(count: transactions.count)).font(.system(size: 13)).foregroundStyle(DM.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if asks {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        RadioButton(title: String(localized: "Move to"), isOn: !deletesContents) { deletesContents = false }
                        MenuField(options: destinations.map { ($0.key, $0.name) },
                                  selection: Binding(get: { destination.key }, set: { destinationKey = $0; deletesContents = false }))
                    }
                    RadioButton(title: String(localized: "Delete everything in it"), isOn: deletesContents) { deletesContents = true }
                    Text(transferNote(transactions)).font(.system(size: 12)).foregroundStyle(DM.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading)
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button(deleteTitle) {
                    // Off the page first, so nothing is drawn for an account that's gone.
                    if model.selectedAccountKey == account.key { model.selectedAccountKey = AccountChoice.main.key }
                    if model.accountFilter == account.key { model.accountFilter = nil }
                    dismiss()
                    data.deleteAccount(account, fate: asks && deletesContents ? .delete : .move(to: isSavings ? .main : destination))
                }
                .buttonStyle(SecondaryButtonStyle(destructive: true))
            }
        }
        .padding(20)
        .frame(width: 400)
        .background(DM.background)
    }

    private var deleteTitle: String {
        guard isSavings else { return String(localized: "Delete Account") }
        return account.isGoal ? String(localized: "Delete Goal") : String(localized: "Delete Debt")
    }

    private func message(count: Int) -> String {
        guard !isGone else { return "" }
        if account.isGoal {
            return String(localized: "Money you put in goes back to where it came from, and spending from it moves to \(MainAccount.name).")
        }
        if account.isDebt {
            return String(localized: "Both sides of all transfers and their linked interest are deleted. Other charges move to \(MainAccount.name).")
        }
        if count == 0 {
            return hasTemplates ? String(localized: "What should happen to this account’s Quick Add templates?") : String(localized: "This can’t be undone.")
        }
        if hasTemplates { return String(localized: "What should happen to this account’s transactions and Quick Add templates?") }
        if count == 1 { return String(localized: "This account has 1 transaction. What should happen to it?") }
        return String(localized: "This account has \(count) transactions. What should happen to them?")
    }

    private func transferNote(_ transactions: [Transaction]) -> String {
        if deletesContents {
            return transactions.contains(where: \.isTransferBetweenAccounts) ? String(localized: "Both sides of any transfers will be deleted.") : " "
        }
        return data.transfersCollapsing(from: account, to: destination).isEmpty
            ? " " : String(localized: "Transfers that would start and end in \(destination.name) will be deleted.")
    }
}

/// One of two choices in a delete sheet.
struct RadioButton: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle()
                    .strokeBorder(isOn ? DM.ink : DM.controlBorder, lineWidth: isOn ? 5 : 1)
                    .frame(width: 16, height: 16)
                Text(title).font(.system(size: 13)).fixedSize()
            }
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Where they open from

/// Adds a goal's or debt's actions to its card or row: a click edits it, and the context menu has the rest.
struct SavingsActions: ViewModifier {
    @ObservedObject var account: Account
    @EnvironmentObject private var data: DataController
    @EnvironmentObject private var model: MacModel
    @State private var isHovering = false
    @State private var showsEdit = false
    @State private var showsDelete = false
    @State private var action: SavingsAction?

    func body(content: Content) -> some View {
        Button { showsEdit = true } label: { content.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(isHovering ? DM.controlBorder : .clear, lineWidth: 1)
                .allowsHitTesting(false))
            .onHover { hovering in withAnimation(.easeOut(duration: 0.12)) { isHovering = hovering } }
            .accessibilityIdentifier(account.isGone ? "" : "savings-\(account.wrappedName)")
            .contextMenu {
                if !account.isGone {
                    ForEach(account.isGoal ? [SavingsAction.addMoney, .takeOut] : [.pay, .charge]) { item in
                        Button("\(item.title)…") { action = item }
                    }
                    Divider()
                    Button("Edit…") { showsEdit = true }
                    Button("Delete…", role: .destructive) { showsDelete = true }
                }
            }
            .sheet(isPresented: $showsEdit) {
                SavingsSheet(editing: account).environmentObject(data).environmentObject(model)
            }
            .sheet(isPresented: $showsDelete) {
                DeleteAccountSheet(account: account).environmentObject(data).environmentObject(model)
            }
            .sheet(item: $action) { action in
                SavingsMoneySheet(account: account, action: action).environmentObject(data).environmentObject(model)
            }
    }
}
