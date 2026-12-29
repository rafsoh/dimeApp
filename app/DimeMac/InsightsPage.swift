//
//  InsightsPage.swift
//  DimeMac
//
//  Where the money went. One chart, switched between spent, income and net by the three totals above it, then every
//  category with its share, how it compares with the period before, and what's usual. A category opens in place to
//  its largest transactions, and the chart shows its part of each day.
//

import CoreData
import SwiftUI

struct InsightsPage: View {
    @EnvironmentObject private var model: MacModel

    @State private var chosenSide: InsightsSide = .spent
    @TracksIncome private var tracksIncome
    @State private var opened: String?
    @State private var cursor: String?
    @State private var sort = CategorySort()
    @State private var memo = Memo<InsightsContent.Key, InsightsContent>()
    @FocusState private var tableFocused: Bool

    /// Spending alone while income isn't tracked. The choice comes back with it.
    private var side: InsightsSide { tracksIncome ? chosenSide : .spent }

    var body: some View {
        let content = memo(InsightsContent.Key(revision: model.revision, span: model.span, offset: model.offset, account: model.accountFilter)) {
            InsightsContent(model: model)
        }
        VStack(spacing: 0) {
            PageBar {
                PeriodTitle()
            } trailing: {
                AccountScopeMenu()
                ShareCSVButton(fileName: "Dime \(model.periodLabel(model.interval()))") {
                    model.filteredTransactions(in: model.interval()).oneLegPerTransfer()
                }
            }

            if content.isFirstRun {
                EmptyState(symbol: "chart.bar.xaxis", title: String(localized: "Nothing to show yet"),
                           message: String(localized: "Log an expense and see where your money goes, day by day and category by category.")) {
                    NewTransactionButton(title: String(localized: "New Transaction"))
                }
            } else {
                GeometryReader { proxy in
                    let margin = DM.pageMargin
                    ScrollViewReader { scroller in
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 0) {
                                totals(content)
                                chart(content).padding(.top, 16)
                                table(content, width: proxy.size.width - margin * 2).padding(.top, 20)
                            }
                            .padding(.top, 4)
                            .padding(.horizontal, margin)
                            .padding(.bottom, 32)
                        }
                        .onChange(of: opened) { _, id in
                            guard let id else { return }
                            DispatchQueue.main.async { withAnimation(DMMotion.open) { scroller.scrollTo(id) } }
                        }
                    }
                }
            }
        }
        .onChange(of: model.span) { opened = nil }
        .onAppear { DispatchQueue.main.async { tableFocused = true } }
    }

    // MARK: Totals

    private func totals(_ content: InsightsContent) -> some View {
        let figures = content.figures
        return HStack(spacing: 4) {
            total(.spent, "Spent", figures.spent, note: comparison(figures.spent, figures.previousSpent, content))
            if tracksIncome {
                total(.income, "Income", figures.income, note: comparison(figures.income, figures.previousIncome, content))
                total(.net, "Net", figures.net, note: netNote(figures))
            }
        }
        // The first one's text lines up with the chart and table; its fill reaches past them.
        .padding(.horizontal, -DM.rowInset)
    }

    private func total(_ value: InsightsSide, _ title: LocalizedStringKey, _ amount: Double, note: String) -> some View {
        InsightsTotal(title: title, amount: amount, currencyCode: model.mainCurrency,
                      sign: value == .net ? .signed : .none, note: note, isOn: side == value) {
            withAnimation(DMMotion.chart) {
                chosenSide = value
                opened = nil
            }
        }
    }

    private func comparison(_ amount: Double, _ previous: Double?, _ content: InsightsContent) -> String {
        guard let previous else { return "" }
        let name = content.comparisonName
        guard previous > 0 else { return amount > 0 ? String(localized: "Nothing in \(name)") : String(localized: "Same as \(name)") }
        let percent = Int(min((abs(amount - previous) / previous * 100).rounded(), 99_999))
        if percent == 0 { return String(localized: "Same as \(name)") }
        return amount > previous ? String(localized: "\(percent)% more than \(name)") : String(localized: "\(percent)% less than \(name)")
    }

    private func netNote(_ figures: InsightsFigures) -> String {
        if figures.income <= 0 { return figures.spent > 0 ? String(localized: "No income yet") : "" }
        if figures.net < 0 { return String(localized: "Spent more than came in") }
        return String(localized: "\(Int((figures.net / figures.income * 100).rounded()))% of income kept")
    }

    // MARK: Chart

    private func chart(_ content: InsightsContent) -> some View {
        let figures = content.figures
        let row = rows(content).first { $0.id == opened }
        let average: Double? = row.map { $0.total / Double(figures.elapsedColumns) }
            ?? (side == .spent || model.span == .year ? figures.average(side) : nil)
        let items = figures.columns.map { column in
            PeriodChart.Item(value: column.value(side), highlight: row.map { $0.columns[column.id] },
                             isFuture: column.isFuture, isCurrent: column.isCurrent,
                             label: content.axisLabel(column), spokenLabel: content.columnName(column))
        }
        return PeriodChart(items: items, average: average,
                           colour: side == .income ? DM.income : DM.ink, pastColour: side == .income ? DM.incomePast : DM.barPast,
                           highlightColour: row.map { content.look($0.id).colour } ?? DM.ink,
                           currencyCode: model.mainCurrency, emptyText: emptyText) { index in
            select(figures.columns[index], content)
        } detail: { index in
            detail(figures.columns[index], row: row, content)
        }
    }

    /// The iPhone's words for a chart with nothing in it.
    private var emptyText: String {
        switch side {
        case .income: return String(localized: "No income this period")
        case .spent: return model.offset == 0 ? String(localized: "Nothing spent yet") : String(localized: "No spending in this period")
        case .net: return model.offset == 0 ? String(localized: "Nothing logged yet") : String(localized: "Nothing logged in this period")
        }
    }

    private func detail(_ column: InsightsFigures.Column, row: InsightsFigures.CategoryRow?, _ content: InsightsContent) -> ChartDetail {
        let title = content.columnName(column)
        func money(_ amount: Double, _ sign: MoneySign = .none) -> String { MoneyText.string(amount, currencyCode: model.mainCurrency, sign: sign) }
        guard side != .net else {
            return ChartDetail(title: title, value: money(column.value(.net), .signed),
                               lines: [(String(localized: "Income"), money(column.income)), (String(localized: "Spent"), money(column.spent))])
        }
        let entries = column.entries.filter { $0.isIncome == (side == .income) && (row?.includes($0.category) ?? true) }
        let sum = entries.reduce(0) { $0 + $1.amount }
        var lines = entries.prefix(entries.count == 3 ? 3 : 2).map { (name: content.name($0), value: money($0.amount)) }
        let rest = entries.dropFirst(lines.count)
        if !rest.isEmpty { lines.append((String(localized: "\(rest.count) more"), money(rest.reduce(0) { $0 + $1.amount }))) }
        return ChartDetail(title: title, value: money(sum), lines: lines)
    }

    /// A month's column opens that month; a day's goes to it in the Log.
    private func select(_ column: InsightsFigures.Column, _ content: InsightsContent) {
        if model.span == .year {
            let calendar = model.calendar
            // Between the months both go by, whatever day they start on.
            let current = model.namedMonth(startingAt: model.interval(.month, offset: 0).start)
            let year = calendar.dateInterval(of: .year, for: column.interval.start)?.start ?? column.interval.start
            let picked = calendar.date(byAdding: .month, value: column.id, to: year) ?? year
            let months = calendar.dateComponents([.month], from: current, to: picked).month ?? 0
            model.span = .month
            model.offset = months
        } else if let first = column.entries.max(by: { $0.date < $1.date }) {
            model.showInLog(content.transactions[first.index])
        }
    }

    // MARK: Table

    private func rows(_ content: InsightsContent) -> [InsightsFigures.CategoryRow] {
        switch side {
        case .spent: return content.spending
        case .income: return content.earning
        case .net: return []
        }
    }

    @ViewBuilder private func table(_ content: InsightsContent, width: CGFloat) -> some View {
        if side == .net {
            PeriodsTable(content: content, columns: InsightsColumns(width: width)) { offset in
                withAnimation(DMMotion.chart) { model.offset += offset }
            }
        } else {
            let rows = sort.apply(to: self.rows(content), name: { content.look($0).name })
            let largest = rows.map(\.total).max() ?? 0
            let columns = InsightsColumns(width: width)
            if rows.isEmpty {
                // The chart says there's nothing.
                if model.accountFilter != nil {
                    Button("Show All Accounts") { model.accountFilter = nil }.buttonStyle(SecondaryButtonStyle())
                        .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    header(columns, content)
                    ForEach(rows) { row in
                        CategoryTableRow(row: row, content: content, columns: columns, largest: largest, sort: sort,
                                         isOpen: opened == row.id, isCurrent: tableFocused && cursor == row.id && opened != row.id) {
                            tableFocused = true
                            cursor = row.id
                            toggle(row.id)
                        }
                        .id(row.id)
                    }
                }
                .padding(.horizontal, -DM.rowInset)
                .focusable()
                .focused($tableFocused)
                .focusEffectDisabled()
                .onKeyPress(.downArrow) { move(1, in: rows) }
                .onKeyPress(.upArrow) { move(-1, in: rows) }
                .onKeyPress(keys: [.return, .space]) { _ in
                    guard let cursor else { return .ignored }
                    toggle(cursor)
                    return .handled
                }
                .onKeyPress(.escape) {
                    guard opened != nil else { return .ignored }
                    withAnimation(DMMotion.open) { opened = nil }
                    return .handled
                }
            }
        }
    }

    private func toggle(_ id: String) {
        withAnimation(DMMotion.open) { opened = opened == id ? nil : id }
    }

    private func move(_ step: Int, in rows: [InsightsFigures.CategoryRow]) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        let index = rows.firstIndex { $0.id == cursor }.map { min(max($0 + step, 0), rows.count - 1) } ?? 0
        cursor = rows[index].id
        return .handled
    }

    private func header(_ columns: InsightsColumns, _ content: InsightsContent) -> some View {
        columns.row {
            SortHeader("Category", key: .name, sort: $sort, alignment: .leading)
        } meter: {
            Color.clear.frame(height: 1)
        } amount: {
            SortHeader(side == .income ? "Income" : "Spent", key: .total, sort: $sort)
        } share: {
            SortHeader("Share", key: .total, sort: $sort, showsArrow: false)
        } change: {
            SortHeader(verbatim: content.changeTitle, key: .change, sort: $sort)
        } average: {
            SortHeader(verbatim: content.averageTitle, key: .average, sort: $sort)
        } count: {
            SortHeader("Count", key: .count, sort: $sort)
        }
        .padding(.horizontal, DM.rowInset)
        .frame(height: 28)
        .padding(.bottom, 4)
    }
}

// MARK: - Content

/// Everything the page shows for one period, worked out once and kept until the data or period changes.
@MainActor
struct InsightsContent {
    struct Key: Equatable {
        let revision: Int
        let span: Span
        let offset: Int
        let account: String?
    }

    struct Look {
        let name: String
        let emoji: String?
        let hex: String
        let isIncome: Bool
        /// What shows it alone in the Log.
        var filter = CategoryFilter.uncategorised
        var isGroup = false
        var colour: Color { Color(dimeColour: hex) }
    }

    let figures: InsightsFigures
    /// The categories, with each group's added up into one row that opens to them.
    let spending: [InsightsFigures.CategoryRow]
    let earning: [InsightsFigures.CategoryRow]
    let transactions: [Transaction]
    let span: Span
    /// Nothing has ever been logged.
    let isFirstRun: Bool
    private let looks: [String: Look]
    private let titles: (Transaction) -> String

    init(model: MacModel) {
        let now = Date()
        span = model.span
        let periods = (0 ... 6).reversed().map { model.interval(offset: model.offset - $0, now: now) }
        let all = DateInterval(start: periods[0].start, end: max(periods[6].end, periods[0].start))
        let transactions = model.filteredTransactions(in: all).filter { model.counts($0) }
        self.transactions = transactions

        var ids: [NSManagedObjectID: String] = [:]
        var looks: [String: Look] = [:]
        var entries: [InsightsEntry] = []
        entries.reserveCapacity(transactions.count)
        for (index, transaction) in transactions.enumerated() {
            let id: String
            if let category = transaction.category {
                let known = ids[category.objectID]
                id = known ?? category.objectID.uriRepresentation().absoluteString
                if known == nil {
                    ids[category.objectID] = id
                    looks[id] = Look(name: category.wrappedName, emoji: category.wrappedEmoji, hex: category.wrappedColour, isIncome: category.income,
                                      filter: .category(category.objectID))
                }
            } else {
                id = "none"
                if looks[id] == nil { looks[id] = Look(name: Uncategorised.name, emoji: nil, hex: Uncategorised.colour, isIncome: transaction.income) }
            }
            entries.append(InsightsEntry(date: transaction.wrappedDate, amount: model.value(transaction), isIncome: transaction.income,
                                      category: id, index: index))
        }
        let resolved = CategoryGroups.resolve(in: model.context)
        let groups = resolved.groups.map { group -> InsightsFigures.Group in
            let members = resolved.members(of: group)
            let id = group.objectID.uriRepresentation().absoluteString
            looks[id] = Look(name: group.wrappedName, emoji: nil, hex: group.wrappedColour(members: members), isIncome: group.income,
                             filter: .group(group.objectID), isGroup: true)
            return InsightsFigures.Group(id: id, categories: Set(members.compactMap { ids[$0.objectID] }))
        }
        self.looks = looks
        titles = { model.title($0) }
        let first = model.firstTransactionDate
        isFirstRun = first == nil
        figures = InsightsFigures(entries: entries, periods: periods, unit: model.span == .year ? .month : .day,
                                  columnStarts: model.span == .year ? model.yearColumnStarts(model.interval(now: now).start) : nil,
                                  firstEntry: first, now: now, calendar: model.calendar)
        spending = InsightsFigures.grouped(figures.spending, by: groups, averages: figures.spendingAverages)
        earning = InsightsFigures.grouped(figures.earning, by: groups, averages: figures.earningAverages)
    }

    func look(_ id: String) -> Look {
        looks[id] ?? Look(name: Uncategorised.name, emoji: nil, hex: Uncategorised.colour, isIncome: false)
    }

    func name(_ entry: InsightsEntry) -> String { titles(transactions[entry.index]) }

    // MARK: Words

    /// "Nov 1 – 29" part way through a month, "November" once it's over.
    var comparisonName: String {
        let compared = figures.comparison
        guard figures.isInProgress else {
            switch span {
            case .week: return String(localized: "the week before")
            case .month: return monthPeriodNamedMonth(start: compared.start).formatted(.dateTime.month(.wide))
            case .year: return compared.start.formatted(.dateTime.year())
            }
        }
        let last = max(compared.start.addingTimeInterval(1), compared.end.addingTimeInterval(-1))
        let style = Date.IntervalFormatStyle().month(.abbreviated).day()
        return (compared.start ..< last).formatted(span == .year ? style.year() : style)
    }

    var changeTitle: String {
        switch span {
        case .week: return String(localized: "vs week before")
        case .month: return String(localized: "vs \(monthPeriodNamedMonth(start: figures.comparison.start).formatted(.dateTime.month(.abbreviated)))")
        case .year: return String(localized: "vs \(figures.comparison.start.formatted(.dateTime.year()))")
        }
    }

    /// Says how many periods it covers, since someone new has fewer than six.
    var averageTitle: String {
        let count = figures.history.count - 1
        guard count > 0 else { return String(localized: "Average") }
        switch span {
        case .week: return String(localized: "\(count)-wk avg")
        case .month: return String(localized: "\(count)-mo avg")
        case .year: return String(localized: "\(count)-yr avg")
        }
    }

    /// A year's columns are its months in order. One can start late in the month before.
    private func month(of column: InsightsFigures.Column) -> Date {
        let first = figures.columns.first?.interval.start ?? column.interval.start
        return Calendar.current.date(byAdding: .month, value: column.id, to: first) ?? column.interval.start
    }

    func columnName(_ column: InsightsFigures.Column) -> String {
        span == .year ? month(of: column).formatted(.dateTime.month(.wide))
            : column.interval.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// Every weekday or month by name; a month's days by number, one a week and the last.
    func axisLabel(_ column: InsightsFigures.Column) -> String? {
        switch span {
        case .week: return column.interval.start.formatted(.dateTime.weekday(.abbreviated))
        case .year: return month(of: column).formatted(.dateTime.month(.abbreviated))
        case .month:
            let last = figures.columns.count - 1
            let today = figures.columns.first(where: \.isCurrent)?.id
            if !column.isCurrent {
                // Never two side by side: today wins over its neighbours, and the 29th over the 30th.
                if let today, abs(today - column.id) == 1 { return nil }
                guard column.id % 7 == 0 || (column.id == last && last % 7 > 1) else { return nil }
            }
            return column.interval.start.formatted(.dateTime.day())
        }
    }
}

extension MacModel {
    /// When the first thing was logged, so averages for someone new skip the time before it.
    var firstTransactionDate: Date? {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSPredicate(format: "%K != nil", #keyPath(Transaction.date))
        request.sortDescriptors = [NSSortDescriptor(key: #keyPath(Transaction.date), ascending: true)]
        request.fetchLimit = 1
        return (try? context.fetch(request))?.first?.date
    }

    /// Opens the Log on one category's or group's transactions in this period.
    func showInLog(_ filter: CategoryFilter) {
        search = ""
        categoryFilter = filter
        select(nil)
        page = .log
    }

    /// Opens the Log on what one category spent of a budget: the current period, in every account.
    func showInLog(_ filter: CategoryFilter, budgetType: Int16) {
        switch budgetType {
        case 1, 2: span = .week
        case 4: span = .year
        default: span = .month
        }
        offset = 0
        accountFilter = nil
        showInLog(filter)
    }

    /// Opens the Log with this transaction selected, clearing filters that would hide it.
    func showInLog(_ transaction: Transaction) {
        search = ""
        categoryFilter = nil
        select(transaction.objectID)
        page = .log
    }
}

// MARK: - Pieces

/// One of the three totals; picking it changes the chart and table below.
private struct InsightsTotal: View {
    let title: LocalizedStringKey
    let amount: Double
    let currencyCode: String
    let sign: MoneySign
    let note: String
    let isOn: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).dmText(.detail, .medium).foregroundStyle(isOn ? DM.ink : DM.secondary)
                MoneyText(amount: amount, currencyCode: currencyCode, sign: sign, weight: .semibold,
                          colour: isOn || isHovered ? DM.ink : DM.secondary, style: .title)
                    .minimumScaleFactor(0.5)
                // Keeps its line when there's nothing to compare with.
                Text(verbatim: note.isEmpty ? " " : note).dmText(.detail).foregroundStyle(DM.secondary).lineLimit(1).help(note)
            }
            .padding(.horizontal, DM.rowInset)
            .padding(.vertical, 10)
            .frame(maxWidth: 224, alignment: .leading)
            .background(isOn ? DM.panel : .clear, in: RoundedRectangle(cornerRadius: DM.panelRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The table's columns. As the page narrows the least important go first, never squeezing names or amounts.
struct InsightsColumns {
    let showsMeter: Bool
    let showsChange: Bool
    let showsAverage: Bool
    let showsCount: Bool

    init(width: CGFloat) {
        showsCount = width >= 780
        showsAverage = width >= 710
        showsMeter = width >= 580
        showsChange = width >= 440
    }

    static let gap: CGFloat = 16

    func row<Name: View, Bar: View, Amount: View, Share: View, Change: View, Average: View, Count: View>(
        @ViewBuilder name: () -> Name, @ViewBuilder meter: () -> Bar, @ViewBuilder amount: () -> Amount, @ViewBuilder share: () -> Share,
        @ViewBuilder change: () -> Change, @ViewBuilder average: () -> Average, @ViewBuilder count: () -> Count
    ) -> some View {
        HStack(spacing: Self.gap) {
            if showsMeter {
                name().frame(width: 180, alignment: .leading)
                meter().frame(minWidth: 40, maxWidth: .infinity, alignment: .leading)
            } else {
                name().frame(maxWidth: .infinity, alignment: .leading)
            }
            amount().frame(width: 112, alignment: .trailing)
            share().frame(width: 48, alignment: .trailing)
            if showsChange { change().frame(width: 96, alignment: .trailing) }
            if showsAverage { average().frame(width: 88, alignment: .trailing) }
            if showsCount { count().frame(width: 52, alignment: .trailing) }
        }
    }
}

/// How the category table is sorted. Clicking the same heading again turns it round.
struct CategorySort: Equatable {
    enum Key { case name, total, change, average, count }

    var key = Key.total
    var isAscending = false

    mutating func pick(_ key: Key) {
        if self.key == key { isAscending.toggle() } else { self = CategorySort(key: key, isAscending: key == .name) }
    }

    func apply(to rows: [InsightsFigures.CategoryRow], name: (String) -> String) -> [InsightsFigures.CategoryRow] {
        func number(_ row: InsightsFigures.CategoryRow) -> Double {
            switch key {
            case .name, .total: return row.total
            case .change: return row.change ?? 0
            case .average: return row.average ?? 0
            case .count: return Double(row.entries.count)
            }
        }
        if key == .name {
            return rows.sorted { (name($0.id).localizedStandardCompare(name($1.id)) == .orderedAscending) == isAscending }
        }
        return rows.sorted { isAscending ? number($0) < number($1) : number($0) > number($1) }
    }
}

private struct SortHeader: View {
    let title: Text
    let key: CategorySort.Key
    @Binding var sort: CategorySort
    let alignment: Alignment
    let showsArrow: Bool
    @State private var isHovered = false

    init(_ title: LocalizedStringKey, key: CategorySort.Key, sort: Binding<CategorySort>, alignment: Alignment = .trailing, showsArrow: Bool = true) {
        self.title = Text(title)
        self.key = key
        _sort = sort
        self.alignment = alignment
        self.showsArrow = showsArrow
    }

    init(verbatim title: String, key: CategorySort.Key, sort: Binding<CategorySort>) {
        self.title = Text(verbatim: title)
        self.key = key
        _sort = sort
        alignment = .trailing
        showsArrow = true
    }

    var body: some View {
        let isOn = sort.key == key && showsArrow
        Button { withAnimation(DMMotion.open) { sort.pick(key) } } label: {
            HStack(spacing: 4) {
                title.dmText(.detail, .medium).lineLimit(1).minimumScaleFactor(0.8)
                if isOn { DimeIcon("chevron.down", size: 10).rotationEffect(.degrees(sort.isAscending ? 180 : 0)) }
            }
            .foregroundStyle(isOn || isHovered ? DM.ink : DM.secondary)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityHint("Sorts the table")
    }
}

/// A category's line, and once open its largest transactions, on one card.
private struct CategoryTableRow: View {
    let row: InsightsFigures.CategoryRow
    let content: InsightsContent
    let columns: InsightsColumns
    let largest: Double
    /// The table's, for a group's categories too.
    let sort: CategorySort
    let isOpen: Bool
    /// Where the keyboard is.
    let isCurrent: Bool
    let onToggle: () -> Void

    @EnvironmentObject private var model: MacModel
    @State private var isHovered = false
    @DMMetric private var height = DM.row

    var body: some View {
        let look = content.look(row.id)
        VStack(spacing: 0) {
            Button(action: onToggle) {
                columns.row {
                    HStack(spacing: 12) {
                        if look.isGroup {
                            GroupTile(colour: look.hex)
                        } else if let emoji = look.emoji {
                            EmojiTile(emoji: emoji, colour: look.hex)
                        } else {
                            SymbolTile(symbol: Uncategorised.symbol(income: row.isIncome))
                        }
                        Text(verbatim: look.name).dmText(.body, .medium).lineLimit(1).help(look.name)
                            .accessibilityLabel(look.isGroup ? Text("\(look.name), group") : Text(verbatim: look.name))
                    }
                } meter: {
                    Meter(share: largest > 0 ? row.total / largest : 0, colour: look.colour)
                } amount: {
                    MoneyText(amount: row.total, currencyCode: model.mainCurrency, weight: .medium, style: .body).minimumScaleFactor(0.6)
                } share: {
                    secondary(share)
                } change: {
                    secondary(change)
                } average: {
                    secondary(row.average.map { MoneyText.string($0, currencyCode: model.mainCurrency, showCents: false) } ?? "—")
                } count: {
                    secondary(row.entries.count.formatted())
                }
                .padding(.horizontal, DM.rowInset)
                .frame(height: height)
                .background(isCurrent ? DM.selection : (isHovered && !isOpen ? DM.hover : .clear),
                            in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .clickProbe("insightsRow")
            .focusable(false)
            .onHover { isHovered = $0 }
            .animation(DMMotion.hover, value: isHovered)
            .accessibilityElement(children: .combine)
            .accessibilityHint(isOpen ? "Closes it" : (look.isGroup ? "Shows its categories" : "Shows its largest transactions"))

            if isOpen {
                VStack(spacing: 0) {
                    if row.members.isEmpty {
                        ForEach(row.entries.prefix(3).map(\.index), id: \.self) { index in
                            EntryLine(transaction: content.transactions[index], columns: columns)
                        }
                    } else {
                        ForEach(sort.apply(to: row.members, name: { content.look($0).name })) { member in
                            MemberLine(row: member, look: content.look(member.id), columns: columns, largest: largest)
                        }
                    }
                    if row.entries.isEmpty {
                        Text("Nothing was logged in \(model.periodLabel(model.interval())).").dmText(.body).foregroundStyle(DM.secondary)
                            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                            .padding(.leading, DM.rowInset + DM.tile + 12)
                    } else {
                        ShowAllLine(count: row.entries.count) {
                            model.showInLog(look.filter)
                        }
                    }
                }
                .padding(.bottom, 4)
                .clickProbe("insightsOpen")
                .transition(DMMotion.detail)
            }
        }
        .padding(.vertical, isOpen ? 4 : 0)
        .geometryGroup()
        .clipShape(RoundedRectangle(cornerRadius: DM.panelRadius, style: .continuous))
        .dmCard(isOn: isOpen)
        .padding(.vertical, isOpen ? 8 : 0)
        .zIndex(isOpen ? 1 : 0)
    }

    private func secondary(_ text: String) -> some View {
        Text(verbatim: text).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1).minimumScaleFactor(0.6)
    }

    private var share: String { row.shareText }
    private var change: String { row.changeText(currencyCode: model.mainCurrency) }
}

private extension InsightsFigures.CategoryRow {
    var shareText: String {
        let percent = share * 100
        return percent > 0 && percent < 1 ? "<1%" : (percent / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    func changeText(currencyCode: String) -> String {
        guard let change, abs(change) >= 0.5 else { return "—" }
        return MoneyText.string(change, currencyCode: currencyCode, sign: .signed, showCents: false)
    }
}

/// One category inside an open group, in the same columns as the group. Clicking shows its transactions in the Log.
private struct MemberLine: View {
    let row: InsightsFigures.CategoryRow
    let look: InsightsContent.Look
    let columns: InsightsColumns
    let largest: Double
    @EnvironmentObject private var model: MacModel
    @State private var isHovered = false
    @DMMetric private var height: CGFloat = 32

    var body: some View {
        Button { model.showInLog(look.filter) } label: {
            columns.row {
                HStack(spacing: 8) {
                    EmojiTile(emoji: look.emoji ?? "", colour: look.hex, size: 20)
                    Text(verbatim: look.name).dmText(.body).lineLimit(1).help(look.name)
                }
                // Under the group's name.
                .padding(.leading, DM.tile + 12)
            } meter: {
                Meter(share: largest > 0 ? row.total / largest : 0, colour: look.colour)
            } amount: {
                MoneyText(amount: row.total, currencyCode: model.mainCurrency, style: .body).minimumScaleFactor(0.6)
            } share: {
                secondary(row.shareText)
            } change: {
                secondary(row.changeText(currencyCode: model.mainCurrency))
            } average: {
                secondary(row.average.map { MoneyText.string($0, currencyCode: model.mainCurrency, showCents: false) } ?? "—")
            } count: {
                secondary(row.entries.count.formatted())
            }
            .padding(.horizontal, DM.rowInset - 4)
            .frame(height: height)
            .background(isHovered ? DM.hoverOnCard : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .help("Show in Log")
        .accessibilityElement(children: .combine)
        .accessibilityHint("Show in Log")
    }

    private func secondary(_ text: String) -> some View {
        Text(verbatim: text).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1).minimumScaleFactor(0.6)
    }
}

/// One transaction inside an open category, its amount under the category's. Clicking shows it in the Log.
private struct EntryLine: View {
    @ObservedObject var transaction: Transaction
    let columns: InsightsColumns
    @EnvironmentObject private var model: MacModel
    @State private var isHovered = false
    @DMMetric private var height: CGFloat = 32

    var body: some View {
        let day = transaction.wrappedDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        Button { model.showInLog(transaction) } label: {
            columns.row {
                Text(verbatim: model.title(transaction)).dmText(.body).lineLimit(1).padding(.leading, DM.tile + 12).help(model.title(transaction))
            } meter: {
                Text(verbatim: day).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1)
            } amount: {
                // In the main currency like the total above it, so the lines add up.
                MoneyText(amount: model.value(transaction), currencyCode: model.mainCurrency, style: .body).minimumScaleFactor(0.6)
            } share: { EmptyCell() } change: { EmptyCell() } average: { EmptyCell() } count: { EmptyCell() }
            .padding(.horizontal, DM.rowInset - 4)
            .frame(height: height)
            .background(isHovered ? DM.hoverOnCard : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .help("Show in Log")
    }
}

/// Holds a column's width with nothing in it.
private struct EmptyCell: View {
    var body: some View { Color.clear.frame(height: 1) }
}

private struct ShowAllLine: View {
    let count: Int
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(count == 1 ? "Show in Log" : "Show all \(count) in Log").dmText(.body)
                DimeIcon("chevron.right", size: 12)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isHovered ? DM.ink : DM.secondary)
            .padding(.leading, DM.rowInset + DM.tile + 12)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
    }
}

/// Net's table: this period and the ones before it, with what came in, went out and was kept.
private struct PeriodsTable: View {
    let content: InsightsContent
    let columns: InsightsColumns
    let onSelect: (Int) -> Void
    @EnvironmentObject private var model: MacModel

    var body: some View {
        VStack(spacing: 0) {
            line(name: Text("Period"), meter: EmptyCell(), income: Text("Income"), spent: Text("Spent"), net: Text("Net"))
                .dmText(.detail, .medium)
                .foregroundStyle(DM.secondary)
                .padding(.horizontal, DM.rowInset)
                .frame(height: 28)
                .padding(.bottom, 4)
            ForEach(content.figures.history) { period in
                Button { if period.id != 0 { onSelect(period.id) } } label: {
                    line(name: Text(verbatim: model.periodLabel(period.interval).sentenceCased).fontWeight(.medium),
                         meter: Meter(share: period.income > 0 ? max(period.net, 0) / period.income : 0, colour: DM.income),
                         income: money(period.income), spent: money(period.spent),
                         net: money(period.net, .signed).fontWeight(.medium))
                        .dmText(.body)
                        .padding(.horizontal, DM.rowInset)
                        .frame(height: DM.row)
                        .rowBackground(selected: period.id == 0)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help("The bar is the share of income kept")
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, -DM.rowInset)
    }

    private func money(_ amount: Double, _ sign: MoneySign = .none) -> Text {
        Text(verbatim: MoneyText.string(amount, currencyCode: model.mainCurrency, sign: sign))
    }

    private func line<Bar: View>(name: Text, meter: Bar, income: Text, spent: Text, net: Text) -> some View {
        HStack(spacing: InsightsColumns.gap) {
            if columns.showsMeter {
                name.frame(width: 180, alignment: .leading)
                meter.frame(minWidth: 40, maxWidth: .infinity, alignment: .leading)
            } else {
                name.frame(maxWidth: .infinity, alignment: .leading)
            }
            Group {
                if columns.showsChange { income; spent }
                net
            }
            .frame(width: 112, alignment: .trailing)
            .minimumScaleFactor(0.6)
        }
        .lineLimit(1)
    }
}
