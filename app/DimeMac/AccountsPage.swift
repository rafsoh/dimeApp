//
//  AccountsPage.swift
//  DimeMac
//
//  Everyday accounts as a table with net worth, the selected account's money in and out over six months, and its
//  details on the right.
//

import CoreData
import SwiftUI

struct AccountsPage: View {
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @State private var showsNewAccount = false
    @State private var showsAdjust = false
    @State private var showsEdit = false
    @State private var deleting: Account?
    @FocusState private var tableFocused: Bool

    var body: some View {
        let _ = model.revision
        let summary = model.balances
        let choices = model.everydayChoices
        let selected = model.choice(forKey: model.selectedAccountKey)

        VStack(spacing: 0) {
            PageHeader(title: "Accounts", subtitle: subtitle(summary, count: choices.count)) {
                Button("Adjust Balance…") { showsAdjust = true }.buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("adjustBalance")
                Button {
                    showsNewAccount = true
                } label: {
                    HStack(spacing: 5) {
                        DimeIcon("plus", size: 13)
                        Text("New Account")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("newAccount")
            }

            HStack(spacing: 0) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 20) {
                        table(choices, summary: summary)
                        flowPanel(selected)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                }
                // ↑ and ↓ pick an account and Return edits it, as in the Log; no system focus ring.
                .focusable()
                .focused($tableFocused)
                .focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    // Changed on the next run loop turn: SwiftUI calls key handlers during a view update.
                    let key: String
                    if let index = choices.firstIndex(where: { $0.key == model.selectedAccountKey }) {
                        key = choices[press.key == .upArrow ? max(index - 1, 0) : min(index + 1, choices.count - 1)].key
                    } else {
                        key = choices.first?.key ?? AccountChoice.main.key
                    }
                    DispatchQueue.main.async { model.selectedAccountKey = key }
                    return .handled
                }
                .onKeyPress(.return) {
                    DispatchQueue.main.async { showsEdit = true }
                    return .handled
                }
                .onAppear { DispatchQueue.main.async { tableFocused = true } }
                // In a narrow window the details step aside, as in the Log; the row's menu keeps their actions.
                if model.inspectorVisible {
                    Rectangle().fill(DM.line).frame(width: 1)
                    details(selected, summary: summary)
                        .frame(width: DM.inspectorWidth)
                }
            }
        }
        .sheet(isPresented: $showsNewAccount) { NewAccountSheet().environmentObject(data).environmentObject(model) }
        .sheet(isPresented: $showsEdit) {
            EditAccountSheet(choice: selected)
                .environmentObject(data).environmentObject(model)
        }
        .sheet(item: $deleting) { account in
            DeleteAccountSheet(account: account).environmentObject(data).environmentObject(model)
        }
        .sheet(isPresented: $showsAdjust) {
            AdjustBalanceSheet(choice: selected, balance: summary.balances[selected.key]?.value ?? 0)
                .environmentObject(data).environmentObject(model)
        }
    }

    private func table(_ choices: [AccountChoice], summary: AccountBalancesSummary) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Account").frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
                if showsType { Text("Type").frame(width: 104, alignment: .leading) }
                if showsCurrency { Text("Currency").frame(width: 110, alignment: .leading) }
                Text("Balance").frame(width: 130, alignment: .trailing)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(DM.secondary)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .overlay(alignment: .bottom) { Rectangle().fill(DM.line).frame(height: 1) }
            Color.clear.frame(height: 8)

            ForEach(choices) { choice in
                let isOn = choice.key == model.selectedAccountKey
                let balance = summary.balances[choice.key]?.value ?? 0
                HStack(spacing: 0) {
                    HStack(spacing: 10) {
                        SymbolTile(symbol: choice.symbol)
                        Text(choice.name).font(.system(size: 13, weight: isOn ? .semibold : .regular)).lineLimit(1)
                    }
                    .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                    if showsType {
                        Text(typeName(choice)).foregroundStyle(DM.secondary).lineLimit(1).frame(width: 104, alignment: .leading)
                    }
                    if showsCurrency {
                        Text(currencyLabel(choice, balance: balance)).foregroundStyle(DM.secondary).lineLimit(1).frame(width: 110, alignment: .leading)
                    }
                    MoneyText(amount: balance, currencyCode: model.currency(of: choice), sign: balance < 0 ? .expense : .none)
                        .frame(width: 130, alignment: .trailing)
                }
                .font(.system(size: 13))
                .padding(.horizontal, 8)
                .frame(height: 36)
                .rowBackground(selected: isOn)
                .contentShape(Rectangle())
                .onTapGesture {
                    model.selectedAccountKey = choice.key
                    tableFocused = true
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
                .accessibilityAction { model.selectedAccountKey = choice.key }
                .contextMenu {
                    Button("Edit Account…") { model.selectedAccountKey = choice.key; showsEdit = true }
                    Button("Adjust Balance…") { model.selectedAccountKey = choice.key; showsAdjust = true }
                    // Main can't be deleted.
                    if let account = choice.account {
                        Divider()
                        Button("Delete Account…", role: .destructive) { deleting = account }
                    }
                }
            }
        }
    }

    /// The table's room: the window, less the sidebar and details when they show. Type goes first, then Currency,
    /// so names and balances never squeeze.
    private var tableWidth: CGFloat {
        model.windowWidth - (model.sidebarVisible ? DM.sidebarWidth + 1 : 0) - (model.inspectorVisible ? DM.inspectorWidth + 1 : 0) - 40
    }
    private var showsType: Bool { tableWidth >= 600 }
    private var showsCurrency: Bool { tableWidth >= 480 }

    /// Net worth, and, when an account's currency has no exchange rate yet, which ones it leaves out, so the
    /// total never quietly drops an account.
    private func subtitle(_ summary: AccountBalancesSummary, count: Int) -> String {
        let total = MoneyText.string(summary.total.value, currencyCode: model.mainCurrency, sign: summary.total.value < 0 ? .expense : .none)
        let accounts = "\(count) account\(count == 1 ? "" : "s")"
        let missing = summary.total.report.excludedCurrencies.sorted()
        guard !missing.isEmpty else { return "Net worth \(total) · \(accounts)" }
        return "Net worth \(total), without \(missing.joined(separator: ", ")) (no exchange rate yet) · \(accounts)"
    }

    /// "JPY · $1,500" for a foreign account, converted at today's rate; just the code when there's no rate.
    private func currencyLabel(_ choice: AccountChoice, balance: Double) -> String {
        let code = model.currency(of: choice)
        guard code != model.mainCurrency else { return code }
        guard let converted = model.converter.convert(balance, from: code, on: .now) else { return code }
        return "\(code) · \(MoneyText.string(converted, currencyCode: model.mainCurrency, showCents: false))"
    }

    private func typeName(_ choice: AccountChoice) -> String {
        switch choice.symbol {
        case "creditcard": return "Credit card"
        case "banknote": return "Cash"
        case "building.columns": return "Bank account"
        case "wallet.bifold": return choice.isMain ? "Main account" : "Wallet"
        case "chart.line.uptrend.xyaxis", "chart.pie": return "Investments"
        case "umbrella", "lock", "archivebox": return "Savings"
        default: return choice.isMain ? "Main account" : "Account"
        }
    }

    private func monthFlow(_ choice: AccountChoice, monthOffset: Int) -> (income: Double, spent: Double, count: Int) {
        let interval = model.interval(.month, offset: monthOffset)
        let transactions = model.transactions(in: interval).filter { $0.accountChoice.key == choice.key && model.counts($0) }
        return (model.earned(transactions), model.spent(transactions), transactions.count)
    }

    private func flowPanel(_ choice: AccountChoice) -> some View {
        let buckets: [Bucket] = (0..<6).map { index in
            let flow = monthFlow(choice, monthOffset: index - 5)
            let label = model.interval(.month, offset: index - 5).start.formatted(.dateTime.month(.abbreviated))
            return Bucket(id: index, label: label, value: flow.income, second: flow.spent)
        }
        let net = buckets[5].value - buckets[5].second
        let kept = buckets.prefix(5).reduce(0.0) { $0 + $1.value - $1.second }
        let earned = buckets.prefix(5).reduce(0.0) { $0 + $1.value }
        let keptShare = earned > 0 ? Int((kept / earned * 100).rounded()) : 0

        return ChartPanel(label: "\(choice.name) · net this month",
                          value: AnyView(MoneyText(amount: net, currencyCode: model.mainCurrency, sign: net < 0 ? .expense : .income, size: 24, weight: .semibold)),
                          footLeading: earned > 0 ? "Last 6 months · kept \(keptShare)% of income on average" : "Last 6 months",
                          footTrailing: AnyView(Text("\(Date().formatted(.dateTime.month(.wide))) so far"))) {
            Legend(items: [(DM.income, "In"), (DM.ink, "Out")])
        } chart: {
            PairChart(buckets: buckets, current: 5, height: 160, barWidth: 14)
        }
        .frame(height: 300)
    }

    private func details(_ choice: AccountChoice, summary: AccountBalancesSummary) -> some View {
        let balance = summary.balances[choice.key]?.value ?? 0
        let flow = monthFlow(choice, monthOffset: 0)
        let currency = model.currency(of: choice)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                SymbolTile(symbol: choice.symbol, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(choice.name).font(.system(size: 15, weight: .semibold))
                    Text("\(typeName(choice)) · \(Locale.current.localizedString(forCurrencyCode: currency) ?? currency)")
                        .font(.system(size: 12)).foregroundStyle(DM.secondary).lineLimit(1)
                }
            }
            MoneyText(amount: balance, currencyCode: currency, sign: balance < 0 ? .expense : .none, size: 28, weight: .semibold)
                .padding(.top, 20).padding(.bottom, 12)
            PropertyRow(label: "In this month") {
                MoneyText(amount: flow.income, currencyCode: model.mainCurrency, sign: .income, colour: DM.incomeText)
            }
            PropertyRow(label: "Out this month") {
                MoneyText(amount: flow.spent, currencyCode: model.mainCurrency, sign: .expense)
            }
            PropertyRow(label: "Transactions") { Text("\(flow.count) this month") }
            HStack(spacing: 8) {
                Button("Edit Account…") { showsEdit = true }
                    .buttonStyle(SecondaryButtonStyle())
                Button("Show in Log") {
                    // The account filter, not a search for its name, which would also match transactions that
                    // merely mention it and miss transfers into it.
                    model.accountFilter = choice.key
                    model.categoryFilter = nil
                    model.search = ""
                    model.span = .month
                    model.offset = 0
                    model.page = .log
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.top, 16)
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct NewAccountSheet: View {
    /// Closes it where it isn't a sheet, as in the menu bar.
    var close: (() -> Void)?
    /// Called with the new account instead of selecting it on the Accounts page, such as by the transaction editor.
    var onAdd: ((Account) -> Void)?
    @EnvironmentObject private var data: DataController
    @EnvironmentObject private var model: MacModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Account").font(.system(size: 15, weight: .semibold))
            BoxedTextField(placeholder: "Name, such as Savings or Card", text: $name)
            // Its line is always kept, so the sheet doesn't jump when it appears.
            Text("You already have an account with this name.").font(.system(size: 12)).foregroundStyle(DM.over)
                .opacity(data.accountNameCheck(name) == .duplicateName ? 1 : 0)
                .accessibilityHidden(data.accountNameCheck(name) != .duplicateName)
            HStack {
                Spacer()
                Button("Cancel", action: finish).buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Add Account") {
                    let account = data.addAccount(named: name.trimmingCharacters(in: .whitespaces))
                    MacCurrency.stamp(account, with: model.mainCurrency)
                    data.save()
                    if let onAdd { onAdd(account) } else { model.selectedAccountKey = account.key }
                    finish()
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(data.accountNameCheck(name) != .none)
            }
        }
        .padding(20)
        .frame(width: 360)
        .background(DM.background)
    }

    private func finish() {
        if let close { close() } else { dismiss() }
    }
}

/// Renames an account and picks its icon, the same two things the iPhone's account editor changes.
struct EditAccountSheet: View {
    let choice: AccountChoice
    @EnvironmentObject private var data: DataController
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var symbol = ""

    static let symbols = ["wallet.bifold", "creditcard", "banknote", "building.columns", "airplane", "house",
                          "car", "cart", "gift", "briefcase", "graduationcap", "heart"]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit \(choice.name)").font(.system(size: 15, weight: .semibold))
            BoxedTextField(placeholder: "Name", text: $name)
            if data.accountNameCheck(name, editing: choice) == .duplicateName {
                Text("You already have an account with this name.").font(.system(size: 12)).foregroundStyle(DM.over)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 8), count: 6), alignment: .leading, spacing: 8) {
                ForEach(Self.symbols, id: \.self) { item in
                    Button {
                        symbol = item
                    } label: {
                        DimeIcon(item, size: 16)
                            .foregroundStyle(symbol == item ? DM.inkReversed : DM.secondary)
                            .frame(width: 36, height: 32)
                            .background(symbol == item ? DM.ink : DM.track, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item)
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Save") {
                    data.renameAccount(choice, to: name, symbol: symbol.isEmpty ? nil : symbol)
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(data.accountNameCheck(name, editing: choice) != .none)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear {
            name = choice.name
            symbol = choice.symbol
        }
    }
}

struct AdjustBalanceSheet: View {
    let choice: AccountChoice
    let balance: Double
    @EnvironmentObject private var data: DataController
    @EnvironmentObject private var model: MacModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        let currency = model.currency(of: choice)
        VStack(alignment: .leading, spacing: 16) {
            Text("Adjust \(choice.name)’s Balance").font(.system(size: 15, weight: .semibold))
            Text("Dime shows \(MoneyText.string(balance, currencyCode: currency, sign: balance < 0 ? .expense : .none)). Enter what it really is, and Dime logs the difference as a correction.")
                .font(.system(size: 12)).foregroundStyle(DM.secondary).fixedSize(horizontal: false, vertical: true)
            AmountField(text: $text, currencyCode: currency, allowsNegative: true, placeholder: "New balance")
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Adjust") {
                    guard let value = AmountInput.parseSigned(text) else { return }
                    // The balance it already shows logs nothing, rather than a correction of zero.
                    let smallest = pow(10, -Double(CurrencyDigits.fractionDigits(for: currency))) / 2
                    if abs(value - balance) >= smallest {
                        _ = data.saveBalanceAdjustment(in: choice, difference: value - balance, currencyCode: currency, date: .now, note: "")
                        data.save()
                    }
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(AmountInput.parseSigned(text) == nil)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}
