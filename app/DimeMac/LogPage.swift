//
//  LogPage.swift
//  DimeMac
//
//  Transactions as a table grouped by day, with a details panel on the right. Rows are 36 pt; a selected row has
//  8 pt around its content and lines up with the header's edges.
//

import CoreData
import SwiftUI

struct LogPage: View {
    @EnvironmentObject private var model: MacModel
    @Environment(\.undoManager) private var undoManager
    @FocusState private var searchFocused: Bool

    var body: some View {
        let _ = model.revision
        let interval = model.interval()
        let all = model.filteredTransactions(in: interval).filter {
            model.categoryFilter == nil || $0.wrappedCategoryName == model.categoryFilter
        }
        let count = all.oneLegPerTransfer().count
        let shown = filtered(all)
        let net = model.earned(all) - model.spent(all)

        VStack(spacing: 0) {
            PageHeader(title: "Log", subtitle: subtitle(count: count, net: net, withNet: true),
                       shortSubtitle: subtitle(count: count, net: net, withNet: false)) {
                Segmented(options: Span.allCases.map { ($0, $0.title) }, selection: Binding(
                    get: { model.span }, set: { model.span = $0; model.offset = 0 }))
                PeriodStepper(label: model.periodLabel(interval), back: { model.offset -= 1 }, forward: { model.offset += 1 },
                              canGoForward: model.offset < 0)
                FilterMenu()
                IconButton(symbol: "sidebar.right", help: model.showsInspector ? "Hide Details" : "Show Details", isOn: model.showsInspector) {
                    model.showsInspector.toggle()
                }
                SearchField(text: $model.search, focus: $searchFocused)
                NewTransactionButton()
            }
            .overlay(alignment: .leading) { ShowSidebarButton() }
            .background {
                Button("Find") { searchFocused = true }.keyboardShortcut("f", modifiers: .command).hidden()
            }

            HStack(spacing: 0) {
                if all.isEmpty && (model.accountFilter != nil || model.categoryFilter != nil) {
                    EmptyState(symbol: "line.3.horizontal.decrease", title: "Nothing matches these filters",
                               message: "Nothing in \(model.periodName.lowercased()) matches the account or category you picked.") {
                        Button("Clear Filters") { model.accountFilter = nil; model.categoryFilter = nil }.buttonStyle(PrimaryButtonStyle())
                    }
                } else if all.isEmpty && model.search.isEmpty {
                    EmptyState(symbol: "list.bullet.rectangle.portrait", title: "No transactions yet",
                               message: model.offset == 0 && model.span == .week
                                   ? "Add an expense or income with ⌘N. Everything you log on your iPhone shows up here too."
                                   : "Nothing was logged in this period.") {
                        NewTransactionButton(title: "New Transaction")
                    }
                } else if shown.isEmpty {
                    EmptyState(symbol: "magnifyingglass", title: "No results for “\(model.search)”",
                               message: "Nothing in \(model.periodName.lowercased()) matches. Try another word, or search all time.") {
                        Button("Search All Time") { model.span = .year; model.offset = 0 }.buttonStyle(PrimaryButtonStyle())
                    }
                } else {
                    VStack(spacing: 0) {
                        FirstLogTipCard(hasLogs: shown.contains { !$0.isBalanceAdjustment })
                            .padding(.horizontal, 20)
                            .padding(.bottom, 8)
                        LogTable(days: group(shown))
                    }
                }
                if model.showsInspector {
                    Rectangle().fill(DM.line).frame(width: 1)
                    TransactionDetails(transaction: model.transaction(with: model.selection))
                        .frame(width: DM.inspectorWidth)
                }
            }
        }
        .onDeleteCommand {
            if let transaction = model.transaction(with: model.selection) { model.delete(transaction, undoManager: undoManager) }
        }
    }

    private func subtitle(count: Int, net: Double, withNet: Bool) -> String {
        var parts = [model.periodName]
        if model.accountFilter != nil { parts.append(model.accountFilterName) }
        if let category = model.categoryFilter { parts.append(category) }
        guard count > 0 else { return (parts + ["No transactions"]).joined(separator: " · ") }
        parts.append("\(count) transaction\(count == 1 ? "" : "s")")
        if withNet {
            parts.append(MoneyText.string(net, currencyCode: model.mainCurrency, sign: net < 0 ? .expense : .income))
        }
        return parts.joined(separator: " · ")
    }

    private func filtered(_ transactions: [Transaction]) -> [Transaction] {
        // A transfer has two legs, money out of one account and into another: the log shows it once, by
        // whichever leg is here (only the incoming one when filtered to the account it went into).
        let transactions = transactions.oneLegPerTransfer()
        let query = model.search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return transactions }
        return transactions.filter {
            model.title($0).localizedCaseInsensitiveContains(query)
                || $0.wrappedCategoryName.localizedCaseInsensitiveContains(query)
                || model.accountLabel($0).localizedCaseInsensitiveContains(query)
        }
    }

    private func group(_ transactions: [Transaction]) -> [LogDay] {
        let calendar = model.calendar
        var days: [LogDay] = []
        for transaction in transactions {
            let day = calendar.startOfDay(for: transaction.wrappedDate)
            if days.last?.day == day {
                days[days.count - 1].transactions.append(transaction)
            } else {
                days.append(LogDay(day: day, transactions: [transaction]))
            }
        }
        return days
    }
}

struct LogDay: Identifiable {
    let day: Date
    var transactions: [Transaction]
    var id: Date { day }
}

/// Column widths for the Log table. Name always keeps the most room: below
/// 680 pt the Time column goes, and below 620 pt Account goes too, the way
/// Finder drops columns rather than squeezing names.
struct LogColumns: Equatable {
    var showsAccount = true
    var showsTime = true
    let category: CGFloat = 130
    let account: CGFloat = 120
    let time: CGFloat = 84
    let amount: CGFloat = 104

    init(width: CGFloat) {
        showsTime = width >= 680
        showsAccount = width >= 620
    }
}

private struct LogTable: View {
    let days: [LogDay]
    @EnvironmentObject private var model: MacModel

    var body: some View {
        GeometryReader { proxy in
            table(LogColumns(width: proxy.size.width - 56))
        }
    }

    private func table(_ columns: LogColumns) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Name").frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
                Text("Category").frame(width: columns.category, alignment: .leading)
                if columns.showsAccount { Text("Account").frame(width: columns.account, alignment: .leading) }
                if columns.showsTime { Text("Time").frame(width: columns.time, alignment: .leading) }
                Text("Amount").frame(width: columns.amount, alignment: .trailing)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(DM.secondary)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .overlay(alignment: .bottom) { Rectangle().fill(DM.line).frame(height: 1) }
            .padding(.horizontal, 20)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(days) { day in
                        dayHeader(day)
                        ForEach(day.transactions, id: \.objectID) { transaction in
                            LogRow(transaction: transaction, isSelected: model.selection == transaction.objectID, columns: columns)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
    }

    private func dayHeader(_ day: LogDay) -> some View {
        let net = model.earned(day.transactions) - model.spent(day.transactions)
        return HStack {
            Text(dayTitle(day.day)).font(.system(size: 13, weight: .semibold))
            Spacer()
            MoneyText(amount: net, currencyCode: model.mainCurrency, sign: net < 0 ? .expense : .none, size: 12, colour: DM.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .frame(height: 48, alignment: .bottom)
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = model.calendar
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

private struct LogRow: View {
    @ObservedObject var transaction: Transaction
    let isSelected: Bool
    let columns: LogColumns
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @Environment(\.undoManager) private var undoManager
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 10) {
                if transaction.isTransfer || transaction.category == nil {
                    SymbolTile(symbol: transaction.isTransfer ? "arrow.left.arrow.right" : "plusminus")
                } else {
                    EmojiTile(emoji: transaction.category?.wrappedEmoji ?? "", colour: transaction.wrappedColour)
                }
                Text(model.title(transaction))
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                if transaction.recurringType > 0 {
                    DimeIcon("repeat", size: 12).foregroundStyle(DM.tertiary)
                }
            }
            .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            Text(transaction.isTransfer ? "Transfer" : transaction.wrappedCategoryName)
                .frame(width: columns.category, alignment: .leading)
                .foregroundStyle(DM.secondary)
            if columns.showsAccount {
                Text(model.accountLabel(transaction))
                    .frame(width: columns.account, alignment: .leading)
                    .foregroundStyle(DM.secondary)
            }
            if columns.showsTime {
                Text(transaction.wrappedDate.formatted(date: .omitted, time: .shortened))
                    .frame(width: columns.time, alignment: .leading)
                    .foregroundStyle(DM.secondary)
            }
            // An amount is never cut off: a long one shrinks a little instead.
            MoneyText(amount: transaction.wrappedAmount, currencyCode: transaction.currencyCode ?? model.mainCurrency,
                      sign: transaction.income || transaction.isTransfer ? .none : .expense)
                .minimumScaleFactor(0.7)
                .frame(width: columns.amount, alignment: .trailing)
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(isSelected ? DM.selection : (isHovering ? DM.hover : .clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering in withAnimation(.easeOut(duration: 0.12)) { isHovering = hovering } }
        .onTapGesture(count: 2) {
            if !transaction.isTransfer { model.editor = EditorRequest(editing: transaction.objectID) }
        }
        .simultaneousGesture(TapGesture().onEnded { model.selection = transaction.objectID })
        .contextMenu { menu }
    }

    @ViewBuilder private var menu: some View {
        if !transaction.isTransfer {
            Button { model.editor = EditorRequest(editing: transaction.objectID) } label: { Label("Edit…", systemImage: "pencil") }
            Button { model.duplicate(transaction, undoManager: undoManager) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                .keyboardShortcut("d", modifiers: .command)
            Divider()
            Menu {
                // An inline picker draws the system checkmark beside the current category.
                Picker("Category", selection: Binding(
                    get: { transaction.category?.objectID },
                    set: { id in
                        guard let id, let category = try? data.container.viewContext.existingObject(with: id) as? Category else { return }
                        model.setCategory(category, of: transaction, undoManager: undoManager)
                    })) {
                    ForEach(data.getAllCategories(income: transaction.income), id: \.objectID) { category in
                        Text("\(category.wrappedEmoji)  \(category.wrappedName)").tag(Optional(category.objectID))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Label("Category", systemImage: "tag")
            }
            Divider()
        }
        Button(role: .destructive) { model.delete(transaction, undoManager: undoManager) } label: { Label("Delete", systemImage: "trash") }
            .keyboardShortcut(.delete, modifiers: .command)
    }
}

/// The right-hand panel: the selected transaction's details.
struct TransactionDetails: View {
    let transaction: Transaction?
    @EnvironmentObject private var model: MacModel
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        if let transaction {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    if transaction.isTransfer || transaction.category == nil {
                        SymbolTile(symbol: transaction.isTransfer ? "arrow.left.arrow.right" : "plusminus", size: 40)
                    } else {
                        EmojiTile(emoji: transaction.category?.wrappedEmoji ?? "", colour: transaction.wrappedColour, size: 40)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.title(transaction)).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                        Text(transaction.wrappedDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                            .font(.system(size: 12)).foregroundStyle(DM.secondary)
                    }
                }
                MoneyText(amount: transaction.wrappedAmount, currencyCode: transaction.currencyCode ?? model.mainCurrency,
                          sign: transaction.income || transaction.isTransfer ? .none : .expense, size: 28, weight: .semibold)
                    .padding(.top, 20)
                    .padding(.bottom, 12)
                if !transaction.isTransfer {
                    PropertyRow(label: "Category") {
                        HStack(spacing: 6) {
                            if let category = transaction.category {
                                EmojiTile(emoji: category.wrappedEmoji, colour: category.wrappedColour, size: 16)
                            }
                            Text(transaction.wrappedCategoryName)
                        }
                    }
                }
                PropertyRow(label: "Account") { Text(model.accountLabel(transaction)) }
                PropertyRow(label: "Repeats") { Text(repeatName(transaction)) }
                if !transaction.wrappedNote.isEmpty {
                    PropertyRow(label: "Note") { Text(transaction.wrappedNote).lineLimit(3) }
                }
                HStack(spacing: 8) {
                    if !transaction.isTransfer {
                        Button("Edit…") { model.editor = EditorRequest(editing: transaction.objectID) }
                            .buttonStyle(SecondaryButtonStyle())
                        Button("Duplicate") { model.duplicate(transaction, undoManager: undoManager) }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                    Button("Delete") { model.delete(transaction, undoManager: undoManager) }
                        .buttonStyle(SecondaryButtonStyle(destructive: true))
                }
                .padding(.top, 16)
                Spacer()
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("Select a transaction to see its details.")
                .font(.system(size: 13))
                .foregroundStyle(DM.secondary)
                .multilineTextAlignment(.center)
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func repeatName(_ transaction: Transaction) -> String {
        let every = max(1, Int(transaction.recurringCoefficient))
        switch transaction.recurringType {
        case 1: return every == 1 ? "Daily" : "Every \(every) days"
        case 2: return every == 1 ? "Weekly" : "Every \(every) weeks"
        case 3: return every == 1 ? "Monthly" : "Every \(every) months"
        default: return "Never"
        }
    }
}
