//
//  AccountsPage.swift
//  DimeMac
//
//  What everything is worth, then each account, goal and debt with what went in and out this month. A row opens in
//  place to six months of money in and out, and what can be done with it.
//

import CoreData
import SwiftUI

struct AccountsPage: View {
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @Environment(\.undoManager) private var undoManager
    @State private var showsNewAccount = false
    @State private var newGoal: NewGoalRequest?
    @State private var editing: AccountChoice?
    @State private var adjusting: AccountChoice?
    @State private var cursor: String?
    @State private var newAnchor: NSView?
    @State private var memo = Memo<Int, AccountsContent>()
    @State private var deleting: Account?
    @State private var moving: MoneyMove?
    @State private var converting: AccountConversion?
    /// Made a goal or debt a moment ago: its target, or its rate and payment, comes next, as on the iPhone.
    @State private var converted: Account?
    @FocusState private var tableFocused: Bool

    /// The open row. Empty for none.
    private var opened: String { model.selectedAccountKey }

    var body: some View {
        let content = memo(model.revision) { AccountsContent(model: model) }
        VStack(spacing: 0) {
            PageBar {
                PageTitle(title: "Accounts")
            } trailing: {
                Button { if let newAnchor { showNewMenu(from: newAnchor) } } label: {
                    HStack(spacing: 5) {
                        DimeIcon("plus", size: 14)
                        Text("New")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .fixedSize()
                .background(MenuAnchor(view: $newAnchor))
                .accessibilityHint(Text("Opens a menu"))
                .accessibilityIdentifier("newAccount")
                .clickProbe("newAccount")
            }

            GeometryReader { proxy in
                let margin = DM.pageMargin
                let columns = AccountColumns(width: proxy.size.width - margin * 2)
                ScrollViewReader { scroller in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 0) {
                            hero(content)
                            // Nothing to draw until something has been logged.
                            if content.netWorth.contains(where: { $0.total != 0 }) {
                                // Its tooltip goes over the table.
                                history(content.netWorth).padding(.top, 16).zIndex(1)
                            }
                            table(content.everyday, columns, scroller, header: ("Account", "In", "Out", "Balance")).padding(.top, 20)
                            if !content.goals.isEmpty { table(content.goals, columns, scroller, header: ("Goals", "In", "Out", "Saved")).padding(.top, 24) }
                            if !content.debts.isEmpty { table(content.debts, columns, scroller, header: ("Debts", "Paid", "Added", "Owed")).padding(.top, 24) }
                        }
                        .padding(.top, 4)
                        .padding(.horizontal, margin)
                        .padding(.bottom, 32)
                    }
                    // ↑ and ↓ move, and Return or Space opens a row, as on the other pages; no system focus ring.
                    .focusable()
                    .focused($tableFocused)
                    .focusEffectDisabled()
                    .onKeyPress(.downArrow) { move(1, in: content.all, scroller) }
                    .onKeyPress(.upArrow) { move(-1, in: content.all, scroller) }
                    .onKeyPress(keys: [.return, .space]) { _ in
                        guard let cursor else { return .ignored }
                        // Changed on the next run loop turn: SwiftUI calls key handlers during a view update.
                        DispatchQueue.main.async { toggle(cursor) }
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        guard !opened.isEmpty else { return .ignored }
                        DispatchQueue.main.async { model.selectedAccountKey = "" }
                        return .handled
                    }
                    .onChange(of: model.selectedAccountKey) { _, key in if !key.isEmpty { cursor = key } }
                    // One just made is open, and may be further down than the window shows.
                    .onChange(of: content.all.map(\.id)) { old, new in
                        guard new.contains(opened), !old.contains(opened) else { return }
                        DispatchQueue.main.async { withAnimation(DMMotion.open) { scroller.scrollTo(opened) } }
                    }
                    .onAppear {
                        // Coming back to the page, or from a goal on Plan, with one open.
                        guard !opened.isEmpty else { return }
                        cursor = opened
                        DispatchQueue.main.async { scroller.scrollTo(opened) }
                    }
                }
            }
        }
        .onAppear { DispatchQueue.main.async { tableFocused = true } }
        .sheet(isPresented: $showsNewAccount) { AccountSheet().environmentObject(data).environmentObject(model) }
        .sheet(item: $newGoal) { request in
            SavingsSheet(isDebt: request.isDebt).environmentObject(data).environmentObject(model)
        }
        .sheet(item: $editing) { choice in
            if case let .account(account) = choice, account.isGoal || account.isDebt {
                SavingsSheet(editing: account).environmentObject(data).environmentObject(model)
            } else {
                AccountSheet(editing: choice).environmentObject(data).environmentObject(model)
            }
        }
        .sheet(item: $deleting) { account in
            DeleteAccountSheet(account: account).environmentObject(data).environmentObject(model)
        }
        .sheet(item: $converting, onDismiss: {
            if let converted { editing = .account(converted) }
            converted = nil
        }) { conversion in
            ConvertAccountSheet(conversion: conversion) {
                if conversion.kind != .everyday { converted = conversion.account }
            }
            .environmentObject(data).environmentObject(model)
        }
        .sheet(item: $moving) { move in
            SavingsMoneySheet(account: move.account, action: move.action, undoManager: undoManager).environmentObject(data).environmentObject(model)
        }
        .sheet(item: $adjusting) { choice in
            AdjustBalanceSheet(choice: choice, balance: content.summary.balances[choice.key] ?? MoneyTotal(), undoManager: undoManager)
                .environmentObject(data).environmentObject(model)
        }
    }

    private func showNewMenu(from anchor: NSView) {
        popUpMenu([
            MenuEntry(title: String(localized: "Account")) { showsNewAccount = true },
            MenuEntry(title: String(localized: "Goal")) { newGoal = NewGoalRequest(isDebt: false) },
            MenuEntry(title: String(localized: "Debt")) { newGoal = NewGoalRequest(isDebt: true) },
        ], below: anchor)
    }

    // MARK: Net worth

    private func hero(_ content: AccountsContent) -> some View {
        let total = content.summary.total.value
        let change = content.monthChange
        // Named rather than quietly dropped: the total is wrong without them.
        let missing = content.summary.total.report.excludedCurrencies.sorted()
        return VStack(alignment: .leading, spacing: 0) {
            Text("Net worth").dmText(.body, .medium).foregroundStyle(DM.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                MoneyText(amount: total, currencyCode: model.mainCurrency, sign: total < 0 ? .expense : .none, weight: .semibold, style: .display)
                    .minimumScaleFactor(0.6)
                if abs(change) >= 0.005 {
                    Text("\(MoneyText.string(change, currencyCode: model.mainCurrency, sign: .signed)) this month").dmText(.body).foregroundStyle(DM.secondary).lineLimit(1)
                }
            }
            if !missing.isEmpty {
                Text("Without \(missing.formatted(.list(type: .and))): there’s no exchange rate yet.").dmText(.detail).foregroundStyle(DM.secondary).padding(.top, 4)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Net worth at the end of each of the last twelve months, and now. A click shows that month in the Log.
    private func history(_ months: [NetWorthMonth]) -> some View {
        PeriodChart(items: months.map { month in
            PeriodChart.Item(value: month.total, isCurrent: month.id == 0, label: month.label, spokenLabel: month.name)
        }, height: 96, currencyCode: model.mainCurrency) { index in
            model.showInLog(monthsAgo: months[index].id)
        } detail: { index in
            let month = months[index]
            return ChartDetail(title: month.shortName, value: MoneyText.string(month.total, currencyCode: model.mainCurrency, sign: month.total < 0 ? .expense : .none),
                               lines: [(String(localized: "Net"), MoneyText.string(month.change, currencyCode: model.mainCurrency, sign: .signed))])
        }
        .animation(DMMotion.chart, value: months.map(\.total))
        .clickProbe("netWorthChart")
    }

    // MARK: Tables

    private func table(_ rows: [AccountLine], _ columns: AccountColumns, _ scroller: ScrollViewProxy,
                       header: (LocalizedStringKey, LocalizedStringKey, LocalizedStringKey, LocalizedStringKey)) -> some View {
        VStack(spacing: 0) {
            columns.row(name: Text(header.0), note: Text(verbatim: ""), moneyIn: Text(header.1), moneyOut: Text(header.2), balance: Text(header.3))
                .dmText(.detail, .medium)
                .lineLimit(1)
                .foregroundStyle(DM.secondary)
                .padding(.horizontal, DM.rowInset)
                .frame(height: 28)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            ForEach(rows) { line in
                AccountTableRow(line: line, columns: columns, isOpen: opened == line.id,
                                isCurrent: tableFocused && cursor == line.id && opened != line.id,
                                scroll: { scroller.scrollTo(line.id, anchor: $0) },
                                onToggle: {
                                    tableFocused = true
                                    toggle(line.id)
                                },
                                onEdit: { editing = line.choice },
                                onAdjust: line.kind == .everyday ? { adjusting = line.choice } : nil,
                                onMove: { action in if let account = line.choice.account { moving = MoneyMove(account: account, action: action) } },
                                onConvert: { kind in if let account = line.choice.account { converting = AccountConversion(account: account, kind: kind) } },
                                onDelete: { deleting = line.choice.account })
                    .id(line.id)
                    .contextMenu {
                        ForEach(line.actions) { action in
                            Button(action.title) { if let account = line.choice.account { moving = MoneyMove(account: account, action: action) } }
                        }
                        if line.kind == .everyday { Button("Adjust Balance") { adjusting = line.choice } }
                        Button("Show in Log") { model.showInLog(account: line.id) }
                        Divider()
                        Button("Edit") { editing = line.choice }
                        // Main is always an everyday account, and can't be deleted.
                        if let account = line.choice.account {
                            ForEach(line.conversions, id: \.self) { kind in
                                Button(AccountConversion.title(kind)) { converting = AccountConversion(account: account, kind: kind) }
                            }
                            Divider()
                            Button("Delete", role: .destructive) { deleting = account }
                        }
                    }
            }
        }
        .padding(.horizontal, -DM.rowInset)
    }

    private func toggle(_ key: String) {
        cursor = key
        model.selectedAccountKey = opened == key ? "" : key
    }

    private func move(_ step: Int, in rows: [AccountLine], _ scroller: ScrollViewProxy) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        let index = rows.firstIndex { $0.id == cursor }.map { min(max($0 + step, 0), rows.count - 1) } ?? 0
        let key = rows[index].id
        cursor = key
        DispatchQueue.main.async { scroller.scrollTo(key) }
        return .handled
    }
}

extension MacModel {
    /// This month's transactions in one account.
    func showInLog(account key: String) {
        // The account filter, not a search for its name, which would also match transactions that
        // merely mention it and miss transfers into it.
        logFilters = Filters(accounts: [key])
        search = ""
        span = .month
        offset = 0
        page = .log
    }

    /// Everything in one month.
    func showInLog(monthsAgo: Int) {
        logFilters = Filters()
        search = ""
        span = .month
        offset = -monthsAgo
        page = .log
    }
}

// MARK: - Content

/// An account, goal or debt, its amounts in its own currency.
struct AccountLine: Identifiable {
    let choice: AccountChoice
    let kind: AccountKind
    let currency: String
    /// What a foreign account comes to in the main currency, a goal's target or a debt's rate.
    let note: String
    /// The note with a rounded amount, for when the full one doesn't fit: an amount cut off reads as another one.
    var shortNote: String?
    let moneyIn: Double
    let moneyOut: Double
    let balance: Double
    /// In and out for the last six months, oldest first.
    let months: [Bucket]
    /// The balance at the end of each of those months, and now.
    let monthBalances: [Double]
    /// Where a goal or debt is heading.
    var pace: InsightsPace?

    var id: String { choice.key }

    /// How money goes in and out of a goal or debt.
    var actions: [SavingsAction] {
        switch kind {
        case .goal: return [.addMoney, .takeOut]
        case .debt: return [.pay, .charge]
        default: return []
        }
    }

    /// What it can be made instead.
    var conversions: [AccountKind] { kind == .everyday ? [.goal, .debt] : [.everyday] }
}

/// Money about to be moved into or out of a goal or debt.
struct MoneyMove: Identifiable {
    let id = UUID()
    let account: Account
    let action: SavingsAction
}

/// What everything was worth when a month ended, or is now, in the main currency.
struct NetWorthMonth: Identifiable {
    /// How many months ago.
    let id: Int
    let label: String
    let name: String
    /// For the card over the chart, where the full name can be cut off.
    let shortName: String
    let total: Double
    /// What the month added to it.
    let change: Double
}

/// Everything Accounts shows, worked out once and kept until the data changes.
@MainActor
struct AccountsContent {
    let summary: AccountBalancesSummary
    let monthChange: Double
    /// The last twelve months, oldest first.
    let netWorth: [NetWorthMonth]
    let everyday: [AccountLine]
    let goals: [AccountLine]
    let debts: [AccountLine]

    var all: [AccountLine] { everyday + goals + debts }

    init(model: MacModel) {
        let data = model.data
        let converter = model.converter
        let main = model.mainCurrency
        let summary = model.balances
        self.summary = summary

        // Transfers count here: what matters to an account is what moved through it.
        let intervals = (0 ... 5).reversed().map { model.interval(.month, offset: -$0) }
        let months = intervals.map { interval -> (incoming: [String: MoneyTotal], outgoing: [String: MoneyTotal], change: Double) in
            let transactions = model.transactions(in: interval)
            return (DataController.balancesByAccount(transactions.filter(\.income), using: converter, currencies: summary.currencies),
                    DataController.balancesByAccount(transactions.filter { !$0.income }, using: converter, currencies: summary.currencies),
                    interval == intervals.last ? transactions.heldTotal(using: converter, currencies: summary.currencies, now: .now).value : 0)
        }
        monthChange = months.last?.change ?? 0

        // Back from the total now, taking off what each later month added, at today's rates as the total is.
        var running = summary.total.value
        var history: [NetWorthMonth] = []
        for ago in 0 ... 11 {
            let interval = ago < intervals.count ? intervals[intervals.count - 1 - ago] : model.interval(.month, offset: -ago)
            let change = ago == 0 ? monthChange
                : model.transactions(in: interval).heldTotal(using: converter, currencies: summary.currencies, now: .now).value
            let month = model.namedMonth(startingAt: interval.start)
            history.insert(NetWorthMonth(id: ago, label: month.formatted(.dateTime.month(.abbreviated)), name: month.formatted(.dateTime.month(.wide).year()),
                                         shortName: month.formatted(.dateTime.month(.abbreviated).year()),
                                         total: running, change: change), at: 0)
            running -= change
            // Not a sliver of a cent left over from the sums.
            if abs(running) < 0.005 { running = 0 }
        }
        netWorth = history

        func line(_ choice: AccountChoice, _ kind: AccountKind, note: String, shortNote: String? = nil, pace: InsightsPace? = nil) -> AccountLine {
            let buckets = months.indices.map { index in
                Bucket(id: index, label: model.namedMonth(startingAt: intervals[index].start).formatted(.dateTime.month(.abbreviated)),
                       value: abs(months[index].incoming[choice.key]?.value ?? 0), second: abs(months[index].outgoing[choice.key]?.value ?? 0))
            }
            // Back from the balance now, taking off what each later month moved.
            let balance = summary.balances[choice.key]?.value ?? 0
            var balances: [Double] = []
            var running = balance
            for bucket in buckets.reversed() {
                balances.insert(running, at: 0)
                running -= bucket.value - bucket.second
            }
            return AccountLine(choice: choice, kind: kind, currency: choice.currency(mainCurrency: main), note: note, shortNote: shortNote,
                               moneyIn: buckets.last?.value ?? 0, moneyOut: buckets.last?.second ?? 0,
                               balance: balance, months: buckets, monthBalances: balances, pace: pace)
        }

        everyday = model.everydayChoices.map { choice in
            let code = choice.currency(mainCurrency: main)
            let name = Locale.current.localizedString(forCurrencyCode: code) ?? code
            guard code != main.uppercased() else { return line(choice, .everyday, note: name) }
            // Just the currency when there's no rate for it.
            guard let worth = converter.convert(summary.balances[choice.key]?.value ?? 0, from: code, on: .now) else { return line(choice, .everyday, note: name) }
            let full = MoneyText.string(worth, currencyCode: main, sign: worth < 0 ? .expense : .none, showCents: false)
            return line(choice, .everyday, note: String(localized: "\(name), about \(full)"),
                        shortNote: String(localized: "\(name), about \(MoneyText.short(worth, currencyCode: main))"))
        }
        goals = data.accounts(of: .goal).map { account in
            let progress = account.goalProgress(using: converter)
            let target = MoneyText.string(progress.target, currencyCode: account.currency(mainCurrency: main), showCents: false)
            return line(.account(account), .goal, note: !progress.hasTarget ? "" : progress.repeatsMonthly
                ? String(localized: "\(target) a month") : String(localized: "of \(target)"),
                        pace: InsightsPace.make(account: account, converter: converter))
        }
        debts = data.accounts(of: .debt).map { account in
            let status = account.debtStatus(using: converter)
            let rate = (status.yearlyRate / 100).formatted(.percent.precision(.fractionLength(0 ... 2)))
            return line(.account(account), .debt, note: status.yearlyRate > 0 ? String(localized: "\(rate) interest") : "",
                        pace: InsightsPace.make(account: account, converter: converter))
        }
    }
}

// MARK: - Rows

struct AccountColumns {
    let showsNote: Bool
    let showsFlow: Bool
    /// Room for a long currency's name and what it comes to, when there is any.
    private let noteWidth: CGFloat
    private static let gap: CGFloat = 16

    init(width: CGFloat) {
        showsNote = width >= 700
        showsFlow = width >= 500
        noteWidth = width >= 860 ? 224 : 168
    }

    func row<Name: View, Note: View, In: View, Out: View, Balance: View>(name: Name, note: Note, moneyIn: In, moneyOut: Out, balance: Balance) -> some View {
        HStack(spacing: Self.gap) {
            name.frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
            if showsNote { note.frame(width: noteWidth, alignment: .leading) }
            if showsFlow {
                moneyIn.frame(width: 112, alignment: .trailing)
                moneyOut.frame(width: 112, alignment: .trailing)
            }
            balance.frame(width: 128, alignment: .trailing)
        }
    }
}

/// When a goal gets there or a debt is paid off, at the rate it's going: the iPhone's Pace card, on the open row.
private struct PaceView: View {
    let pace: InsightsPace
    let currency: String

    private var words: InsightsPaceWords {
        InsightsPaceWords(pace: pace) { MoneyText.string($0, currencyCode: currency, showCents: false) }
    }

    /// Goals fill green and debts with the text colour; anything finished is green.
    private var colour: Color { pace.isDebt && !pace.isDone ? DM.ink : DM.income }

    private var status: LocalizedStringKey? {
        switch pace.state {
        case .onTrack: return "On track"
        case .behind: return "Behind"
        case .notStarted: return "Not started"
        case .paused: return "Paused"
        case .overdue: return "Overdue"
        case .reached: return "Reached"
        case .monthDone: return "Done"
        case .paidOff: return "Paid off"
        case .adding: return "with no deadline"
        case .month(_, let daysLeft, _, _): return "\(daysLeft) days left"
        // The rate is on the row itself.
        case .debt: return nil
        }
    }

    var body: some View {
        let words = words
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: words.headline).dmText(.body, .semibold).foregroundStyle(DM.ink).layoutPriority(2)
                if let detail = words.detail {
                    Text(verbatim: detail).dmText(.body).foregroundStyle(DM.secondary).help(detail)
                }
                Spacer(minLength: 4)
                if let status { Text(status).dmText(.detail, .medium).foregroundStyle(DM.secondary).layoutPriority(1) }
            }
            // Faded: where it gets to by its deadline at this pace.
            Meter(segments: [.init(share: pace.share, colour: colour), .init(share: max(pace.projected - pace.share, 0), colour: colour.opacity(0.3))])
            HStack(spacing: 8) {
                Text(verbatim: words.progressText)
                Spacer(minLength: 0)
                Text(verbatim: words.targetText)
            }
            .dmText(.detail)
            .foregroundStyle(DM.secondary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pace")
    }
}

/// Three dots that open a menu. Keeps its own anchor, since the row's buttons are laid out two ways to see which fits.
private struct MoreButton: View {
    let entries: () -> [MenuEntry]
    @State private var anchor: NSView?

    var body: some View {
        IconButton(symbol: "ellipsis", help: String(localized: "More")) { if let anchor { popUpMenu(entries(), below: anchor) } }
            .background(MenuAnchor(view: $anchor))
            .clickProbe("moreAccount")
    }
}

private struct AccountTableRow: View {
    let line: AccountLine
    let columns: AccountColumns
    let isOpen: Bool
    /// Where the keyboard is.
    let isCurrent: Bool
    let scroll: (UnitPoint?) -> Void
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onAdjust: (() -> Void)?
    let onMove: (SavingsAction) -> Void
    let onConvert: (AccountKind) -> Void
    let onDelete: () -> Void

    @EnvironmentObject private var model: MacModel
    @State private var isHovered = false
    @DMMetric private var height = DM.row

    var body: some View {
        OpeningRow(isOpen: isOpen, item: line, scroll: scroll) {
            Button(action: onToggle) {
                columns.row(name: nameCell, note: noteCell,
                            moneyIn: flow(line.moneyIn), moneyOut: flow(line.moneyOut), balance: balanceCell)
                    .dmText(.body)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, DM.rowInset)
                    .frame(height: height)
                    .background(isCurrent ? DM.selection : (isHovered && !isOpen ? DM.hover : .clear),
                                in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                    .animation(DMMotion.hover, value: isCurrent)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .clickProbe("accountRow")
            .focusable(false)
            .onHover { isHovered = $0 }
            .animation(DMMotion.hover, value: isHovered)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("savings-\(line.choice.name)")
            .accessibilityHint(isOpen ? "Closes it" : "Shows its last six months")
        } detail: { line in
            VStack(alignment: .leading, spacing: 16) {
                // In a narrow window the key goes under the buttons, and then some of them into the menu, so their
                // titles stay whole.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        buttons()
                        Spacer(minLength: 12)
                        legend
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        buttons()
                        legend
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        buttons(isShort: true)
                        legend
                    }
                }
                if let pace = line.pace { PaceView(pace: pace, currency: line.currency) }
                PairChart(buckets: line.months, current: line.months.count - 1, balances: line.monthBalances, height: 120, barWidth: 22,
                          emptyText: String(localized: "Nothing in or out yet"),
                          shortFormat: { MoneyText.short($0, currencyCode: line.currency) }) {
                    MoneyText.string($0, currencyCode: line.currency)
                }
            }
            .padding(.leading, DM.rowInset + DM.tile + 12)
            .padding(.trailing, DM.rowInset)
            .padding(.top, 8)
            .padding(.bottom, DM.rowInset + 4)
        }
    }

    private func buttons(isShort: Bool = false) -> some View {
        HStack(spacing: 6) {
            ForEach(line.actions) { action in
                Button(action.title) { onMove(action) }.buttonStyle(SecondaryButtonStyle()).clickProbe("moveMoney")
            }
            if !isShort {
                Button("Show in Log") { model.showInLog(account: line.id) }.buttonStyle(SecondaryButtonStyle())
            }
            Button("Edit", action: onEdit).buttonStyle(SecondaryButtonStyle()).accessibilityIdentifier("editAccount").clickProbe("editAccount")
            if let onAdjust {
                Button("Adjust Balance", action: onAdjust).buttonStyle(SecondaryButtonStyle()).accessibilityIdentifier("adjustBalance")
            }
            // Main has nothing more to offer.
            if isShort || line.choice.account != nil {
                MoreButton(entries: { moreEntries(withLog: isShort) }).accessibilityIdentifier("moreAccount")
            }
        }
    }

    private var legend: some View {
        Legend(items: line.kind == .debt ? [(DM.income, String(localized: "Paid")), (DM.ink, String(localized: "Added"))] : [(DM.income, String(localized: "In")), (DM.ink, String(localized: "Out"))])
    }

    private func moreEntries(withLog: Bool) -> [MenuEntry] {
        var entries: [MenuEntry] = []
        if withLog { entries.append(MenuEntry(title: String(localized: "Show in Log")) { model.showInLog(account: line.id) }) }
        guard line.choice.account != nil else { return entries }
        entries += line.conversions.map { kind in MenuEntry(title: AccountConversion.title(kind)) { onConvert(kind) } }
        return entries + [.separator, MenuEntry(title: String(localized: "Delete"), action: onDelete)]
    }

    private var noteCell: some View {
        ViewThatFits(in: .horizontal) {
            Text(verbatim: line.note)
            Text(verbatim: line.shortNote ?? line.note)
        }
        .foregroundStyle(DM.secondary)
        .minimumScaleFactor(1)
        .help(line.note)
    }

    private var nameCell: some View {
        HStack(spacing: 12) {
            SymbolTile(symbol: line.choice.symbol)
            Text(verbatim: line.choice.name).fontWeight(.medium).help(line.choice.name)
        }
        // A long name is cut off. Only amounts shrink to fit.
        .minimumScaleFactor(1)
    }

    private func flow(_ amount: Double) -> some View {
        let text = amount < 0.005 ? "—" : MoneyText.string(amount, currencyCode: line.currency)
        return Text(verbatim: text).foregroundStyle(DM.secondary)
    }

    private var balanceCell: some View {
        MoneyText(amount: line.balance, currencyCode: line.currency, sign: line.balance < -0.004 ? .expense : .none, weight: .medium, style: .body)
    }
}

/// Adds an account, or changes one's name, icon and currency, as the iPhone's account editor does.
struct AccountSheet: View {
    /// The account being changed, or nil for a new one.
    var editing: AccountChoice?
    /// Closes it where it isn't a sheet, as in the menu bar.
    var close: (() -> Void)?
    /// Called with the new account instead of selecting it on the Accounts page, such as by the transaction editor.
    var onAdd: ((Account) -> Void)?
    @EnvironmentObject private var data: DataController
    @EnvironmentObject private var model: MacModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    /// Picked here. Until one is, a new account's icon suits its name, as on the iPhone.
    @State private var pickedSymbol: String?
    /// Picked here, or the account's own when it opened.
    @State private var pickedCurrency: String?
    @State private var asksToConvert = false
    @State private var isGone = false

    private var symbol: String { pickedSymbol ?? AccountIcons.guess(for: name) }
    private var currency: String { pickedCurrency ?? model.mainCurrency.uppercased() }
    private var isMain: Bool { editing == .main }

    /// Main can go back to having no name of its own.
    private var canSave: Bool {
        if isMain, name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        return data.accountNameCheck(name, editing: editing) == .none
    }

    private var problem: String? {
        if isGone { return String(localized: "This was deleted on another device.") }
        return data.accountNameCheck(name, editing: editing) == .duplicateName ? String(localized: "You already have an account with this name.") : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(editing.map { String(localized: "Edit \($0.name)") } ?? String(localized: "New Account")).dmText(.heading)
            BoxedTextField(placeholder: isMain ? MainAccount.defaultName : String(localized: "Name, such as Savings or Card"), text: $name, startsFocused: true)
                .accessibilityIdentifier("accountName")
                .padding(.top, 16)
            // Its line is always kept, so the sheet doesn't jump when it appears.
            Text(problem ?? " ").dmText(.detail).foregroundStyle(DM.over)
                .padding(.top, 4)
                .accessibilityHidden(problem == nil)
            AccountIconGrid(selection: symbol) { pickedSymbol = $0 }
                .padding(.top, 8)
            // Main is always in the main currency.
            if !isMain {
                HStack(spacing: 12) {
                    Text("Currency").dmText(.body).foregroundStyle(DM.secondary)
                    CurrencyField(code: Binding(get: { currency }, set: { pickedCurrency = $0 }), suggested: [model.mainCurrency])
                }
                .padding(.top, 16)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: finish).buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button(editing == nil ? "Add Account" : "Save") {
                    if canConvert { asksToConvert = true } else { save(converting: false) }
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
                .accessibilityIdentifier("saveAccount")
            }
            .padding(.top, 20)
        }
        .dmSheet(width: 380)
        .confirmationDialog(Text("Currency"), isPresented: $asksToConvert, titleVisibility: .visible) {
            Button("Convert to \(currency)") { save(converting: true) }
            Button("Keep the Same Amounts") { save(converting: false) }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear {
            guard let editing, pickedCurrency == nil else { return }
            name = editing.name
            pickedSymbol = editing.symbol
            pickedCurrency = model.currency(of: editing).uppercased()
        }
    }

    /// Whether a new currency could convert what Dime keeps for the account itself, as on the iPhone. Its
    /// transactions keep their own currencies. With no rate there's nothing to convert with.
    private var canConvert: Bool {
        guard let account = editing?.account, !account.isGone else { return false }
        let previous = account.currency(mainCurrency: model.mainCurrency)
        guard previous.uppercased() != currency,
              account.startingBalance != 0 || account.targetAmount != 0 || account.paymentAmount != 0 else { return false }
        return model.converter.rate(from: previous, to: currency, on: .now) != nil
    }

    private func save(converting: Bool) {
        guard canSave else { return }
        if let editing {
            guard editing.account?.isGone != true else {
                isGone = true
                return
            }
            data.renameAccount(editing, to: name, symbol: symbol)
            data.setCurrency(currency, of: editing, convertingStoredAmounts: converting)
        } else {
            let account = data.addAccount(named: name, symbol: symbol)
            data.setCurrency(currency, of: .account(account))
            MacCurrency.stamp(account, with: model.mainCurrency)
            data.save()
            if let onAdd { onAdd(account) } else { model.selectedAccountKey = account.key }
        }
        finish()
    }

    private func finish() {
        if let close { close() } else { dismiss() }
    }
}

/// Every account icon, as on the iPhone, with one it doesn't list, such as an emoji, first.
struct AccountIconGrid: View {
    let selection: String
    let onPick: (String) -> Void
    /// The one it opened with stays listed after another is picked.
    @State private var original: String?

    var body: some View {
        let extra = [original ?? selection].filter { !AccountIcons.all.contains($0) }
        let items = extra + AccountIcons.all
        // Three rows either way, so nothing below moves.
        let columns = extra.isEmpty ? 8 : 9
        // Not a lazy grid: inside a sheet's grid of fields that takes one row's height and draws over its neighbours.
        VStack(spacing: 6) {
            ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { start in
                HStack(spacing: 6) {
                    ForEach(start ..< start + columns, id: \.self) { index in
                        if index < items.count { button(items[index]) } else { Color.clear.frame(maxWidth: .infinity).frame(height: 32) }
                    }
                }
            }
        }
        .onAppear { if original == nil { original = selection } }
    }

    private func button(_ item: String) -> some View {
        let isOn = selection == item
        return Button { onPick(item) } label: {
            AccountSymbol(symbol: item)
                .foregroundStyle(isOn ? DM.inkReversed : DM.secondary)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(isOn ? DM.ink : DM.fillOnCard, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .clickProbe("accountIcon-\(item)")
    }
}

struct AdjustBalanceSheet: View {
    let choice: AccountChoice
    let balance: MoneyTotal
    /// The main window's, so it can be undone there once the sheet is gone.
    let undoManager: UndoManager?
    @EnvironmentObject private var data: DataController
    @EnvironmentObject private var model: MacModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    /// Tried to adjust while an amount in the balance had no exchange rate.
    @State private var wantedRate = false

    var body: some View {
        let currency = model.currency(of: choice)
        VStack(alignment: .leading, spacing: 16) {
            Text("Adjust \(choice.name)’s Balance").dmText(.heading)
            Text("Dime shows \(MoneyText.string(balance.value, currencyCode: currency, sign: balance.value < 0 ? .expense : .none)). Enter what it really is, and Dime logs the difference as a correction.")
                .dmText(.detail).foregroundStyle(DM.secondary).fixedSize(horizontal: false, vertical: true)
            AmountField(text: $text, currencyCode: currency, allowsNegative: true, placeholder: String(localized: "New balance"), startsFocused: true)
            if wantedRate, !balance.report.isComplete {
                Text("No exchange rate yet").dmText(.detail).foregroundStyle(DM.over)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Adjust") {
                    guard let value = AmountInput.parseSigned(text) else { return }
                    guard let difference = balance.adjustment(to: value) else {
                        wantedRate = true
                        data.refreshExchangeRates(force: true)
                        return
                    }
                    // The balance it already shows logs nothing, rather than a correction of zero.
                    let smallest = pow(10, -Double(CurrencyDigits.fractionDigits(for: currency))) / 2
                    if abs(difference) >= smallest {
                        let correction = data.saveBalanceAdjustment(in: choice, difference: difference, currencyCode: currency, date: .now, note: "")
                        data.save()
                        model.added([correction], undoManager: undoManager, actionName: String(localized: "Adjust Balance"))
                    }
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(AmountInput.parseSigned(text) == nil)
            }
        }
        .dmSheet(width: 380)
    }
}
