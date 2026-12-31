//
//  InsightsPage.swift
//  DimeMac
//
//  Where the money went. One chart, switched between spent, income and net by the three totals above it, then every
//  category with its share, how it compares with the period before, and what's usual. A category opens in place to
//  its largest transactions, and the chart shows its part of each day. The table can go by account instead, and the
//  period's largest transactions are listed under it. What repeats has a calendar of its own, see RecurringTab. Any transaction opens in place to edit.
//

import CoreData
import SwiftUI

struct InsightsPage: View {
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @Environment(\.undoManager) private var undoManager

    @TracksIncome private var tracksIncome
    @State private var cursor: String?
    @StateObject private var lines = OpenLine()
    @State private var sort = CategorySort()
    @State private var memo = Memo<InsightsContent.Key, InsightsContent>()
    @FocusState private var tableFocused: Bool

    /// Spending alone while income isn't tracked. The choice comes back with it.
    private var side: InsightsSide { tracksIncome ? model.insights.side : .spent }
    private var goesByAccount: Bool { model.insights.goesByAccount }
    private var showsRecurring: Bool { model.insights.showsRecurring && side == .spent }
    /// The open category or account.
    private var opened: String? {
        get { model.insights.opened }
        nonmutating set { if model.insights.opened != newValue { model.insights.opened = newValue } }
    }

    var body: some View {
        let content = memo(InsightsContent.Key(revision: model.revision, period: model.period, filters: model.insightsFilters)) {
            InsightsContent(model: model)
        }
        VStack(spacing: 0) {
            PageBar(endsInIcon: true) {
                ViewTitle(page: .insights)
            } trailing: {
                PeriodControls()
                FilterMenu(filters: $model.insightsFilters)
                ShareCSVButton(fileName: "Dime \(model.periodLabel(model.interval()))") {
                    model.transactions(in: model.interval(), matching: model.insightsFilters).oneLegPerTransfer()
                }
            }

            if !content.isFirstRun { FilterRow(filters: $model.insightsFilters) }

            if model.isOpenViewBroken {
                BrokenViewState()
            } else if content.isFirstRun {
                EmptyState(symbol: "chart.bar.xaxis", title: String(localized: "Nothing to show yet"),
                           message: String(localized: "Log an expense and see where your money goes, day by day and category by category.")) {
                    NewTransactionButton(title: String(localized: "New Transaction"))
                }
            } else {
                GeometryReader { page(content, width: $0.size.width - DM.pageMargin * 2) }
            }
        }
        .environmentObject(lines)
        .onChange(of: showsRecurring) {
            lines.close(undoManager)
            opened = nil
            model.insights.ticked = []
        }
        .onChange(of: goesByAccount) {
            opened = nil
            model.insights.ticked = []
            cursor = nil
        }
        // What an open transaction is in goes with these. Its changes are kept, as when clicking away from it.
        .onChange(of: opened) { if lines.open?.place == .category { lines.close(undoManager) } }
        .onChange(of: InsightsContent.Key(revision: 0, period: model.period, filters: model.insightsFilters)) { lines.close(undoManager) }
        .onChange(of: side) { lines.close(undoManager) }
        .onDisappear { lines.close(undoManager) }
        .onAppear { DispatchQueue.main.async { tableFocused = true } }
    }

    private func page(_ content: InsightsContent, width whole: CGFloat) -> some View {
        // Beside the table once both have room. A year's months need the whole width.
        let hasPanels = content.figures.spent > 0
        let isBeside = hasPanels && content.span != .year && whole >= 580 + InsightsPanels.gap + InsightsPanels.width
        let width = isBeside ? whole - InsightsPanels.gap - InsightsPanels.width : whole
        return ScrollViewReader { scroller in
            ScrollView(.vertical, showsIndicators: false) {
                HStack(alignment: .top, spacing: InsightsPanels.gap) {
                    VStack(alignment: .leading, spacing: 0) {
                        totals(content)
                        chart(content).padding(.top, 16)
                        if content.span == .year, hasPanels { YearHeatMap(patterns: content.patterns).padding(.top, 24) }
                        VStack(alignment: .leading, spacing: 0) { table(content, width: width, scroller) }
                            .padding(.top, 20)
                        lists(content, columns: InsightsColumns(width: width), scroller)
                        if hasPanels, !isBeside { InsightsPanels(content: content, isColumn: false).padding(.top, 32) }
                    }
                    .frame(width: width)
                    if isBeside {
                        // Its first heading is level with the totals' names.
                        InsightsPanels(content: content, isColumn: true).frame(width: InsightsPanels.width).padding(.top, DM.rowInset)
                    }
                }
                .padding(.top, 4)
                .padding(.horizontal, DM.pageMargin)
                .padding(.bottom, ticked(content).isEmpty ? 32 : 76)
                // Empty space closes an open transaction, as in the Log.
                .background(Color.clear.contentShape(Rectangle()).onTapGesture { lines.close(undoManager) })
            }
        }
        // Room for the panels comes and goes at once, so the chart never slides while its bars fade.
        .transaction(value: whole) { $0.animation = nil }
        // Only the bar itself comes in: on the whole page this would move the chart's bars too.
        .overlay(alignment: .bottom) { ZStack { tickBar(content) }.animation(DMMotion.popover, value: ticked(content).isEmpty) }
    }

    // MARK: Several categories

    /// The ticked categories that have a row here, largest first.
    private func ticked(_ content: InsightsContent) -> [InsightsFigures.CategoryRow] {
        guard !model.insights.ticked.isEmpty, !isByAccount(content) else { return [] }
        return rows(content).filter { model.insights.ticked.contains($0.id) }
    }

    @ViewBuilder private func tickBar(_ content: InsightsContent) -> some View {
        let ticked = self.ticked(content)
        if !ticked.isEmpty {
            let total = ticked.reduce(0) { $0 + $1.total }
            let whole = side == .income ? content.figures.income : content.figures.spent
            let share = (whole > 0 ? total / whole : 0).formatted(Self.percent)
            let daily = MoneyText.string(total / Double(content.figures.elapsedColumns), currencyCode: model.mainCurrency)
            let notes = [share, content.unit == .day ? String(localized: "\(daily) a day") : nil].compactMap { $0 }
            InsightsTickBar(count: ticked.count, total: total, note: notes.joined(separator: " · ")) {
                model.showInLog(categories: Set(ticked.map { row in
                    let filter = content.look(row.id).filter
                    return filter == .uncategorised ? .uncategorisedOnly(income: row.isIncome) : filter
                }))
            } onClear: {
                model.insights.ticked = []
            }
            .padding(.bottom, 16)
            .transition(.opacity.combined(with: .offset(y: 8)))
        }
    }

    private func tick(_ id: String) {
        if model.insights.ticked.remove(id) == nil { model.insights.ticked.insert(id) }
    }

    // MARK: Totals

    private func totals(_ content: InsightsContent) -> some View {
        let figures = content.figures
        return HStack(spacing: 4) {
            total(.spent, "Spent", figures.spent, note: comparison(figures.spent, figures.previousSpent, content),
                  shortNote: shortComparison(figures.spent, figures.previousSpent, content), forecast: forecast(content))
            if tracksIncome {
                total(.income, "Income", figures.income, note: comparison(figures.income, figures.previousIncome, content),
                      shortNote: shortComparison(figures.income, figures.previousIncome, content))
                total(.net, "Net", figures.net, note: netNote(figures), shortNote: figures.income > 0 && figures.net >= 0 ? (figures.net / figures.income).formatted(Self.percent) : nil)
            }
        }
        // The first one's text lines up with the chart and table; its fill reaches past them.
        .padding(.horizontal, -DM.rowInset)
    }

    private func total(_ value: InsightsSide, _ title: LocalizedStringKey, _ amount: Double, note: String, shortNote: String? = nil, forecast: String? = nil) -> some View {
        InsightsTotal(title: title, amount: amount, currencyCode: model.mainCurrency,
                      sign: value == .net ? .signed : .none, note: note, shortNote: shortNote, forecast: forecast, isOn: side == value) {
            model.insights.side = value
            model.insights.ticked = []
            opened = nil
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

    private static let percent = FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(0))

    /// "−52% vs Nov".
    private func shortComparison(_ amount: Double, _ previous: Double?, _ content: InsightsContent) -> String? {
        guard let previous, previous > 0 else { return nil }
        let change = min((amount - previous) / previous, 999.99)
        return change.formatted(Self.percent.sign(strategy: .always(includingZero: false))) + " " + content.changeTitle
    }

    private func forecast(_ content: InsightsContent) -> String? {
        content.forecast.map { amount in
            let money = MoneyText.string(amount, currencyCode: model.mainCurrency, showCents: false)
            return String(localized: "~\(money) forecasted")
        }
    }

    private func netNote(_ figures: InsightsFigures) -> String {
        if figures.income <= 0 { return figures.spent > 0 ? String(localized: "No income yet") : "" }
        if figures.net < 0 { return String(localized: "Spent more than came in") }
        return String(localized: "\(Int((figures.net / figures.income * 100).rounded()))% of income kept")
    }

    // MARK: Chart

    private func chart(_ content: InsightsContent) -> some View {
        let figures = isByAccount(content) ? content.byAccount ?? content.figures : content.figures
        // The largest at the bottom of each column.
        let ticked = self.ticked(content)
        let row = ticked.isEmpty ? rows(content).first { $0.id == opened } : nil
        let picked = ticked.isEmpty ? row?.total : ticked.reduce(0) { $0 + $1.total }
        let average: Double? = picked.map { $0 / Double(figures.elapsedColumns) }
            ?? (content.unit != .hour && (side == .spent || content.unit == .month) ? figures.average(side) : nil)
        let items = figures.columns.map { column in
            PeriodChart.Item(value: column.value(side), highlight: row.map { $0.columns[column.id] },
                             stack: ticked.map { $0.columns[column.id] },
                             isFuture: column.isFuture, isCurrent: column.isCurrent,
                             label: content.axisLabel(column), spokenLabel: content.columnName(column))
        }
        return PeriodChart(items: items, average: average,
                           colour: side == .income ? DM.income : DM.ink, pastColour: side == .income ? DM.incomePast : DM.barPast,
                           highlightColour: row.map { content.look($0.id).colour } ?? DM.ink,
                           stackColours: ticked.map { content.look($0.id).colour },
                           currencyCode: model.mainCurrency, emptyText: emptyText) { index in
            select(figures.columns[index], content)
        } detail: { index in
            detail(figures.columns[index], row: row, ticked: ticked, content)
        }
        // The bars move only from one period to the next of the same length. Anything else is drawn at once.
        .animation(DMMotion.chart, value: model.offset)
        .id(model.periodLength)
    }

    /// The iPhone's words for a chart with nothing in it.
    private var emptyText: String {
        switch side {
        case .income: return String(localized: "No income this period")
        case .spent: return model.isCurrentPeriod ? String(localized: "Nothing spent yet") : String(localized: "No spending in this period")
        case .net: return model.isCurrentPeriod ? String(localized: "Nothing logged yet") : String(localized: "Nothing logged in this period")
        }
    }

    private func detail(_ column: InsightsFigures.Column, row: InsightsFigures.CategoryRow?, ticked: [InsightsFigures.CategoryRow], _ content: InsightsContent) -> ChartDetail {
        let title = content.columnName(column)
        func money(_ amount: Double, _ sign: MoneySign = .none) -> String { MoneyText.string(amount, currencyCode: model.mainCurrency, sign: sign) }
        guard side != .net else {
            return ChartDetail(title: title, value: money(column.value(.net), .signed),
                               lines: [(String(localized: "Income"), money(column.income)), (String(localized: "Spent"), money(column.spent))])
        }
        if !ticked.isEmpty {
            let parts = ticked.filter { $0.columns[column.id] > 0 }
            return ChartDetail(title: title, value: money(parts.reduce(0) { $0 + $1.columns[column.id] }),
                               lines: parts.map { (name: content.look($0.id).name, value: money($0.columns[column.id])) })
        }
        let entries = column.entries.filter { $0.isIncome == (side == .income) && (row?.includes($0.category) ?? true) }
        let sum = entries.reduce(0) { $0 + $1.amount }
        var lines = entries.prefix(entries.count == 3 ? 3 : 2).map { (name: content.name($0), value: money($0.amount)) }
        let rest = entries.dropFirst(lines.count)
        if !rest.isEmpty { lines.append((String(localized: "\(rest.count) more"), money(rest.reduce(0) { $0 + $1.amount }))) }
        return ChartDetail(title: title, value: money(sum), lines: lines)
    }

    /// A week's, month's or year's column opens it; a day's goes to it in the Log.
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
        } else if content.unit != .day, content.unit != .hour {
            // A week, month or year of a longer period: those dates.
            model.show(DayRange(column.interval.start, column.interval.end.addingTimeInterval(-1), calendar: model.calendar))
        } else if let first = column.entries.max(by: { $0.date < $1.date }) {
            model.showInLog(content.transactions[first.index])
        }
    }

    // MARK: Table

    private func rows(_ content: InsightsContent) -> [InsightsFigures.CategoryRow] {
        let byAccount = isByAccount(content) ? content.byAccount : nil
        switch side {
        case .spent: return byAccount?.spending ?? content.spending
        case .income: return byAccount?.earning ?? content.earning
        case .net: return []
        }
    }

    private func isByAccount(_ content: InsightsContent) -> Bool { goesByAccount && content.byAccount != nil }

    @ViewBuilder private func table(_ content: InsightsContent, width: CGFloat, _ scroller: ScrollViewProxy) -> some View {
        if side == .net {
            PeriodsTable(content: content, columns: InsightsColumns(width: width)) { offset in
                withAnimation(DMMotion.chart) { model.offset += offset }
            }
        } else {
            let rows = sort.apply(to: self.rows(content), name: { content.look($0).name })
            let largest = rows.map(\.total).max() ?? 0
            let columns = InsightsColumns(width: width, months: content.span == .year)
            if showsRecurring {
                RecurringTab(content: content, width: width) { groupings(content) }
            } else if !rows.isEmpty || side == .spent {
                groupings(content).padding(.bottom, 8)
            }
            if showsRecurring {
                EmptyView()
            } else if rows.isEmpty {
                // The chart says there's nothing.
                if !model.insightsFilters.isEmpty {
                    Button("Clear Filters") { model.insightsFilters = Filters() }.buttonStyle(SecondaryButtonStyle())
                        .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    header(columns, content)
                    let picked = isByAccount(content) ? [] : rows.map { model.insights.ticked.contains($0.id) }
                    ForEach(rows) { row in
                        let index = rows.firstIndex { $0.id == row.id } ?? 0
                        CategoryTableRow(row: row, content: content, columns: columns, largest: largest, sort: sort,
                                         isTicked: picked.indices.contains(index) && picked[index], canTick: !isByAccount(content),
                                         joinsAbove: picked.indices.contains(index - 1) && picked[index - 1],
                                         joinsBelow: picked.indices.contains(index + 1) && picked[index + 1],
                                         isOpen: opened == row.id, isCurrent: tableFocused && cursor == row.id && opened != row.id,
                                         scroll: { scroller.scrollTo(row.id, anchor: $0) }, onTick: { tick(row.id) }) {
                            tableFocused = true
                            cursor = row.id
                            // ⌘-click adds to what's ticked, as in the Log.
                            if NSEvent.modifierFlags.contains(.command), !isByAccount(content) { tick(row.id) } else { toggle(row.id) }
                        }
                        // A new row for another length, so one that was open is closed without folding away.
                        .id(model.periodLength)
                        .id(row.id)
                    }
                    if columns.showsMonths { everything(columns, rows) }
                }
                .padding(.horizontal, -DM.rowInset)
                .focusable()
                .focused($tableFocused)
                .focusEffectDisabled()
                .onKeyPress(.downArrow) { move(1, in: rows, scroller) }
                .onKeyPress(.upArrow) { move(-1, in: rows, scroller) }
                .onKeyPress(keys: [.return, .space]) { _ in
                    guard let cursor, lines.open == nil else { return .ignored }
                    toggle(cursor)
                    return .handled
                }
                .onKeyPress(.escape) {
                    guard lines.open == nil else { return .ignored }
                    if !model.insights.ticked.isEmpty {
                        model.insights.ticked = []
                        return .handled
                    }
                    guard opened != nil else { return .ignored }
                    opened = nil
                    return .handled
                }
            }
        }
    }

    private enum Grouping { case category, account, recurring }

    private func groupingOptions(_ content: InsightsContent) -> [(Grouping, String)] {
        var options: [(Grouping, String)] = [(.category, "Categories")]
        if content.byAccount != nil { options.append((.account, "Accounts")) }
        if side == .spent { options.append((.recurring, "Recurring")) }
        return options
    }

    /// By category, by account with more than one, or what repeats.
    @ViewBuilder private func groupings(_ content: InsightsContent) -> some View {
        let options = groupingOptions(content)
        if options.count > 1 {
            Segmented(options: options, selection: Binding {
                showsRecurring ? .recurring : (isByAccount(content) ? .account : .category)
            } set: { picked in
                model.insights.showsRecurring = picked == .recurring
                if picked != .recurring { model.insights.goesByAccount = picked == .account }
            })
            .fixedSize()
            .accessibilityIdentifier("insightsGrouping")
            .clickProbe("insightsGrouping")
        }
    }

    /// The months' totals, under a year's table.
    private func everything(_ columns: InsightsColumns, _ rows: [InsightsFigures.CategoryRow]) -> some View {
        let months = (rows.first?.columns.indices ?? 0 ..< 0).map { month in rows.reduce(0) { $0 + $1.columns[month] } }
        return columns.row {
            Text("Everything").dmText(.body, .medium).foregroundStyle(DM.ink)
        } meter: {
            MonthCells(values: months, colour: .clear, currencyCode: model.mainCurrency)
        } amount: {
            MoneyText(amount: rows.reduce(0) { $0 + $1.total }, currencyCode: model.mainCurrency, weight: .medium, style: .body).minimumScaleFactor(0.6)
        } share: { EmptyCell() } change: { EmptyCell() } average: { EmptyCell() } count: { EmptyCell() }
        .padding(.horizontal, DM.rowInset)
        .frame(height: DM.row)
        .accessibilityElement(children: .combine)
    }

    // MARK: Lists

    /// The period's largest.
    @ViewBuilder private func lists(_ content: InsightsContent, columns: InsightsColumns, _ scroller: ScrollViewProxy) -> some View {
        let largest = content.largest(side)
        if side != .net, !largest.isEmpty, !showsRecurring {
            list(side == .income ? "Largest income" : "Largest expenses", columns: columns) {
                ForEach(largest, id: \.objectID) { transaction in
                    TransactionLine(transaction: transaction, place: .largest, scroller: scroller, note: transaction.wrappedDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
                                    shortNote: transaction.wrappedDate.formatted(.dateTime.month(.abbreviated).day()),
                                    amount: model.value(transaction), columns: columns)
                }
            }
        }
    }

    private func list<Lines: View>(_ title: LocalizedStringKey, note: String = "", columns: InsightsColumns, @ViewBuilder lines: () -> Lines) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: InsightsColumns.gap) {
                Text(title).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Text(verbatim: note).monospacedDigit()
            }
            .dmText(.detail, .medium)
            .foregroundStyle(DM.secondary)
            .lineLimit(1)
            .padding(.horizontal, DM.rowInset)
            .frame(height: 28)
            .padding(.bottom, 4)
            lines()
        }
        .padding(.horizontal, -DM.rowInset)
        .padding(.top, 24)
    }

    private func toggle(_ id: String) {
        opened = opened == id ? nil : id
    }

    private func move(_ step: Int, in rows: [InsightsFigures.CategoryRow], _ scroller: ScrollViewProxy) -> KeyPress.Result {
        guard !rows.isEmpty, lines.open == nil else { return .ignored }
        let index = rows.firstIndex { $0.id == cursor }.map { min(max($0 + step, 0), rows.count - 1) } ?? 0
        cursor = rows[index].id
        DispatchQueue.main.async { scroller.scrollTo(rows[index].id) }
        return .handled
    }

    private func header(_ columns: InsightsColumns, _ content: InsightsContent) -> some View {
        columns.row {
            SortHeader(isByAccount(content) ? "Account" : "Category", key: .name, sort: $sort, alignment: .leading)
        } meter: {
            if columns.showsMonths {
                HStack(spacing: 4) {
                    ForEach(content.figures.columns) { column in
                        Text(verbatim: content.axisLabel(column) ?? "").dmText(.detail, .medium).foregroundStyle(column.isCurrent ? DM.ink : DM.secondary)
                            .lineLimit(1).padding(.horizontal, 6).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            } else {
                Color.clear.frame(height: 1)
            }
        } amount: {
            SortHeader(side == .income ? "Income" : "Spent", key: .total, sort: $sort)
        } share: {
            SortHeader("Share", key: .total, sort: $sort, showsArrow: false)
        } change: {
            SortHeader(verbatim: content.changeTitle, key: .change, sort: $sort)
        } average: {
            SortHeader("Trend", key: .average, sort: $sort).help(content.averageTitle)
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
        let period: MacModel.Period
        let filters: Filters
    }

    struct Look {
        let name: String
        let emoji: String?
        let hex: String
        let isIncome: Bool
        /// What shows it alone in the Log.
        var filter = CategoryFilter.uncategorised
        var isGroup = false
        /// For an account: its symbol, and its key for the Log.
        var symbol: String?
        var account: String?
        var colour: Color { account == nil ? Color(dimeColour: hex) : DM.ink }
    }

    let figures: InsightsFigures
    /// The categories, with each group's added up into one row that opens to them.
    let spending: [InsightsFigures.CategoryRow]
    let earning: [InsightsFigures.CategoryRow]
    /// The same figures with accounts in place of categories, when more than one is shown.
    let byAccount: InsightsFigures?
    /// What repeats, by day: what was logged in the period, and what's still to come.
    let calendar: RecurringCalendar
    /// What spending is heading for by the end of the period in progress.
    let forecast: Double?
    let transactions: [Transaction]
    let span: Span
    /// What each column of the chart covers.
    let unit: ColumnUnit
    /// Nothing has ever been logged.
    let isFirstRun: Bool
    let patterns: InsightsPatterns
    /// What was spent on things that repeat.
    let repeating: Double
    /// "December 2026", and the same for the period before.
    let periodName: String
    let previousPeriodName: String
    private let trends: [String: [Double]]
    private let earningTrends: [String: [Double]]
    private let looks: [String: Look]
    private let titles: (Transaction) -> String

    init(model: MacModel) {
        let now = Date()
        span = model.span
        let filters = model.insightsFilters
        let periods = (0 ... 6).reversed().map { model.interval(offset: model.offset - $0, now: now) }
        let all = DateInterval(start: periods[0].start, end: max(periods[6].end, periods[0].start))
        let unit = ColumnUnit.of(span, periods[6], calendar: model.calendar)
        self.unit = unit
        let columnStarts: [Date]?
        switch unit {
        case .hour, .day: columnStarts = nil
        case .week, .month, .year:
            columnStarts = span == .year ? model.yearColumnStarts(periods[6].start) : ColumnUnit.starts(unit, in: periods[6], calendar: model.calendar)
        }
        let transactions = model.transactions(in: all, matching: filters).filter { model.counts($0) }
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
        let first = model.firstTransactionDate
        func work(_ entries: [InsightsEntry]) -> InsightsFigures {
            InsightsFigures(entries: entries, periods: periods, unit: unit.component,
                            columnStarts: columnStarts,
                            firstEntry: first, now: now, calendar: model.calendar)
        }
        let figures = work(entries)
        self.figures = figures

        // Whatever this period has in it, so the switch doesn't come and go between months.
        if filters.accounts.count != 1, model.everydayChoices.count > 1 {
            let choices = transactions.map(\.accountChoice)
            for choice in Set(choices) {
                looks[choice.key] = Look(name: choice.name, emoji: nil, hex: Uncategorised.colour, isIncome: false, symbol: choice.symbol, account: choice.key)
            }
            byAccount = work(entries.map { entry in
                InsightsEntry(date: entry.date, amount: entry.amount, isIncome: entry.isIncome, category: choices[entry.index].key, index: entry.index)
            })
        } else {
            byAccount = nil
        }

        // Whatever day the next one falls on: it's the charge that was picked, not when it's due.
        let matches = model.matcher(filters.clearing(.weekdays))
        let charges = InsightsRecurringCharge.make(model.data).filter { !$0.transaction.isGone && matches($0.transaction, $0.transaction.wrappedDate) }
        calendar = RecurringCalendar.make(model.data, kind: span.recurringKind, interval: periods[6], charges: charges, now: now) { matches($0, $0.wrappedDate) }
        // Only some days or amounts say nothing about how the rest of the period will go. A day, or dates picked up to
        // today, are as good as over.
        if figures.isInProgress, span != .day, span != .custom, !filters.isSet(.weekdays), !filters.isSet(.amount), let shown = periods.last {
            let expenses = figures.columns.flatMap(\.entries).filter { !$0.isIncome && !transactions[$0.index].onceRecurring }
            let before = DateInterval(start: SpendingForecast.historyStart(before: shown.start, calendar: model.calendar), end: shown.start)
            let history = model.transactions(in: before, matching: filters).filter { model.counts($0) && !$0.income && !$0.onceRecurring }
            forecast = figures.spent == 0 ? nil : SpendingForecast.amount(
                spent: figures.spent,
                expenses: expenses.map { SpendingForecast.Expense(date: $0.date, amount: $0.amount, name: model.title(transactions[$0.index])) },
                history: history.map { SpendingForecast.Expense(date: $0.wrappedDate, amount: model.value($0), name: model.title($0)) },
                scheduled: charges.reduce(0) { $0 + $1.total(from: shown.start, to: shown.end) },
                from: shown.start, to: shown.end, firstDay: first, now: now, calendar: model.calendar
            )
        } else {
            forecast = nil
        }

        self.looks = looks
        titles = { model.title($0) }
        patterns = InsightsPatterns(entries: entries, period: periods[6], earlier: Array(periods.dropLast()), firstEntry: first, now: now, calendar: model.calendar) {
            model.title(transactions[$0.index])
        } isRecurring: {
            transactions[$0.index].onceRecurring
        }
        repeating = figures.columns.flatMap(\.entries).filter { !$0.isIncome && transactions[$0.index].onceRecurring }.reduce(0) { $0 + $1.amount }
        periodName = model.periodLabel(periods[6])
        previousPeriodName = model.periodLabel(periods[5])
        // An account's key is never a category's id, so both go in one table.
        let recent = Array(periods.suffix(6))
        let byKey = byAccount == nil ? [] : entries.map { entry in
            InsightsEntry(date: entry.date, amount: entry.amount, isIncome: entry.isIncome, category: transactions[entry.index].accountChoice.key, index: entry.index)
        }
        trends = InsightsPatterns.trends(entries + byKey, income: false, periods: recent)
        earningTrends = InsightsPatterns.trends(entries + byKey, income: true, periods: recent)
        isFirstRun = first == nil
        spending = InsightsFigures.grouped(figures.spending, by: groups, averages: figures.spendingAverages)
        earning = InsightsFigures.grouped(figures.earning, by: groups, averages: figures.earningAverages)
    }

    /// The calendar of another period, with the page's filters.
    func recurringCalendar(_ model: MacModel, in interval: DateInterval, kind: RecurringCalendar.Kind) -> RecurringCalendar {
        let matches = model.matcher(model.insightsFilters.clearing(.weekdays))
        return RecurringCalendar.make(model.data, kind: kind, interval: interval) { matches($0, $0.wrappedDate) }
    }

    func look(_ id: String) -> Look {
        looks[id] ?? Look(name: Uncategorised.name, emoji: nil, hex: Uncategorised.colour, isIncome: false)
    }

    /// The last six periods' totals for a row, oldest first. Empty without an earlier one to show.
    func trend(_ row: InsightsFigures.CategoryRow) -> [Double] {
        guard figures.history.count > 1 else { return [] }
        let known = row.isIncome ? earningTrends : trends
        let parts = (row.members.isEmpty ? [row.id] : row.members.map(\.id)).compactMap { known[$0] }
        guard let first = parts.first else { return [] }
        return first.indices.map { index in parts.reduce(0) { $0 + $1[index] } }
    }

    /// The period's five largest, for one side.
    func largest(_ side: InsightsSide) -> [Transaction] {
        figures.columns.flatMap(\.entries).filter { $0.isIncome == (side == .income) }
            .sorted { $0.amount == $1.amount ? $0.index < $1.index : $0.amount > $1.amount }
            .prefix(5).map { transactions[$0.index] }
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
            case .quarter: return compared.start.formatted(.dateTime.quarter(.abbreviated).year())
            case .day: return compared.start.formatted(.dateTime.month(.abbreviated).day())
            case .custom: return Self.range(compared, Date.IntervalFormatStyle().month(.abbreviated).day())
            }
        }
        let style = Date.IntervalFormatStyle().month(.abbreviated).day()
        return Self.range(compared, span == .year ? style.year() : style)
    }

    /// From the first day to the last, not the day after it.
    private static func range(_ interval: DateInterval, _ style: Date.IntervalFormatStyle) -> String {
        (interval.start ..< max(interval.start.addingTimeInterval(1), interval.end.addingTimeInterval(-1))).formatted(style)
    }

    var changeTitle: String {
        switch span {
        case .week: return String(localized: "vs week before")
        case .month: return String(localized: "vs \(monthPeriodNamedMonth(start: figures.comparison.start).formatted(.dateTime.month(.abbreviated)))")
        case .year: return String(localized: "vs \(figures.comparison.start.formatted(.dateTime.year()))")
        case .quarter: return String(localized: "vs \(figures.comparison.start.formatted(.dateTime.quarter(.abbreviated)))")
        case .day: return String(localized: "vs \(figures.comparison.start.formatted(.dateTime.month(.abbreviated).day()))")
        case .custom:
            // In figures and never with years, to fit its column.
            let style = Date.FormatStyle.dateTime.month(.defaultDigits).day()
            let last = max(figures.comparison.start, figures.comparison.end.addingTimeInterval(-1))
            let days = "\(figures.comparison.start.formatted(style)) – \(last.formatted(style))"
            return String(localized: "vs \(days)")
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
        case .day, .quarter, .custom: return String(localized: "Average")
        }
    }

    /// A year's columns are its months in order. One can start late in the month before.
    private func month(of column: InsightsFigures.Column) -> Date {
        let first = figures.columns.first?.interval.start ?? column.interval.start
        return Calendar.current.date(byAdding: .month, value: column.id, to: first) ?? column.interval.start
    }

    func columnName(_ column: InsightsFigures.Column) -> String {
        let start = column.interval.start
        switch unit {
        case .hour: return start.formatted(.dateTime.hour())
        case .day: return start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        case .week: return Self.range(column.interval, Date.IntervalFormatStyle().month(.abbreviated).day())
        case .month: return span == .year ? month(of: column).formatted(.dateTime.month(.wide)) : start.formatted(.dateTime.month(.wide).year())
        case .year: return start.formatted(.dateTime.year())
        }
    }

    /// Every weekday or month by name; a month's days by number, one a week and the last.
    func axisLabel(_ column: InsightsFigures.Column) -> String? {
        let start = column.interval.start
        switch unit {
        case .hour: return column.id % 6 == 0 ? start.formatted(.dateTime.hour()) : nil
        case .year: return start.formatted(.dateTime.year())
        case .month:
            if span == .year { return month(of: column).formatted(.dateTime.month(.abbreviated)) }
            // Up to two years of them: every other one past a year.
            return figures.columns.count <= 12 || column.id % 2 == 0 ? start.formatted(.dateTime.month(.abbreviated)) : nil
        case .week:
            if figures.columns.count <= 7 { return start.formatted(.dateTime.month(.abbreviated).day()) }
            // The month's name under the week it starts in. The first may only be the end of one.
            let calendar = Calendar.current
            func startsMonth(_ column: InsightsFigures.Column) -> Bool {
                column.id == 0 || !calendar.isDate(column.interval.start, equalTo: figures.columns[column.id - 1].interval.start, toGranularity: .month)
            }
            guard startsMonth(column), column.id > 0 || !figures.columns.dropFirst().prefix(1).contains(where: startsMonth) else { return nil }
            return start.formatted(.dateTime.month(.abbreviated))
        case .day where figures.columns.count <= 7: return start.formatted(.dateTime.weekday(.abbreviated))
        case .day:
            let last = figures.columns.count - 1
            let today = figures.columns.first(where: \.isCurrent)?.id
            if !column.isCurrent {
                // Never two side by side: today wins over its neighbours, and the 29th over the 30th.
                if let today, abs(today - column.id) == 1 { return nil }
                guard column.id % 7 == 0 || (column.id == last && last % 7 > 1) else { return nil }
            }
            return start.formatted(.dateTime.day())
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
        let insightsFilters = insightsFilters
        leaveViewForLog()
        if page == .insights {
            var members: [NSManagedObjectID] = []
            if case let .group(id) = filter, let group = try? context.existingObject(with: id) as? CategoryGroup { members = group.members(in: context).map(\.objectID) }
            logFilters = insightsFilters.narrowed(to: filter, members: members)
        } else {
            logFilters = Filters(categories: [filter])
        }
        select(nil)
        page = .log
    }

    /// Opens the Log on one account's transactions in this period.
    func showInLog(accountInPeriod key: String) {
        search = ""
        let insightsFilters = insightsFilters
        leaveViewForLog()
        logFilters = insightsFilters
        logFilters.accounts = [key]
        select(nil)
        page = .log
    }

    /// Opens the Log with this transaction selected, clearing filters that would hide it.
    func showInLog(_ transaction: Transaction) {
        search = ""
        let insightsFilters = insightsFilters
        leaveViewForLog()
        logFilters = Filters(accounts: insightsFilters.accounts)
        // What repeats is listed by its last time, which can be in an earlier period.
        reveal(transaction)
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
    /// For when the note doesn't fit whole. The tooltip has all of it.
    var shortNote: String?
    var forecast: String?
    let isOn: Bool
    let action: () -> Void
    @State private var isHovered = false

    private var notes: [String] { [note, forecast ?? ""].filter { !$0.isEmpty } }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).dmText(.detail, .medium).foregroundStyle(isOn ? DM.ink : DM.secondary)
                MoneyText(amount: amount, currencyCode: currencyCode, sign: sign, weight: .semibold,
                          colour: isOn || isHovered ? DM.ink : DM.secondary, style: .title)
                    .minimumScaleFactor(0.5)
                // Keeps its line when there's nothing to compare with.
                // The forecast joins it where both fit whole, and is in the tooltip either way.
                ViewThatFits(in: .horizontal) {
                    if notes.count > 1 { Text(verbatim: notes.joined(separator: " · ")) }
                    Text(verbatim: notes.first ?? " ")
                    // Shorter rather than smaller, so the three stay one size.
                    if let shortNote { Text(verbatim: shortNote) }
                }
                .dmText(.detail).foregroundStyle(DM.secondary).lineLimit(1).help(notes.joined(separator: "\n"))
            }
            .padding(DM.rowInset)
            .frame(maxWidth: 320, alignment: .leading)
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
    /// A year's months in place of the bar and everything after the amount.
    let showsMonths: Bool
    let showsChange: Bool
    let showsAverage: Bool
    let showsCount: Bool

    init(width: CGFloat, months: Bool = false) {
        showsMonths = months && width >= 900
        showsCount = width >= 780 && !showsMonths
        showsAverage = width >= 690 && !showsMonths
        showsMeter = width >= 580
        showsChange = width >= 440 && !showsMonths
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
            if !showsMonths { share().frame(width: 48, alignment: .trailing) }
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
    let isTicked: Bool
    let canTick: Bool
    /// The rows above and below are ticked too, so they make one shape, as in the Log.
    let joinsAbove: Bool
    let joinsBelow: Bool
    let isOpen: Bool
    /// Where the keyboard is.
    let isCurrent: Bool
    let scroll: (UnitPoint?) -> Void
    let onTick: () -> Void
    let onToggle: () -> Void

    @EnvironmentObject private var model: MacModel
    @State private var isHovered = false
    @State private var isTileHovered = false
    @DMMetric private var height = DM.row

    var body: some View {
        let look = content.look(row.id)
        let top = isTicked && joinsAbove ? 0 : DM.radius
        let bottom = isTicked && joinsBelow ? 0 : DM.radius
        OpeningRow(isOpen: isOpen, item: row, scroll: scroll) {
            Button(action: onToggle) {
                columns.row {
                    HStack(spacing: 12) {
                        if let symbol = look.symbol {
                            SymbolTile(symbol: symbol)
                        } else if look.isGroup {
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
                    if columns.showsMonths {
                        MonthCells(values: row.columns, colour: look.colour, currencyCode: model.mainCurrency)
                    } else {
                        Meter(share: largest > 0 ? row.total / largest : 0, colour: look.colour)
                    }
                } amount: {
                    MoneyText(amount: row.total, currencyCode: model.mainCurrency, weight: .medium, style: .body).minimumScaleFactor(0.6)
                } share: {
                    secondary(share)
                } change: {
                    secondary(change)
                } average: {
                    let trend = content.trend(row)
                    if trend.isEmpty {
                        secondary("—")
                    } else {
                        TrendBars(values: trend, colour: look.colour)
                            .help(content.averageTitle + ": " + MoneyText.string(row.average ?? 0, currencyCode: model.mainCurrency, showCents: false))
                    }
                } count: {
                    secondary(row.entries.count.formatted())
                }
                .padding(.horizontal, DM.rowInset)
                .frame(height: height)
                .background(isCurrent || isTicked ? DM.selection : (isHovered && !isOpen ? DM.hover : .clear),
                            in: UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous))
                .animation(DMMotion.hover, value: isCurrent || isTicked)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Over the picture, a tick to pick several with, as in the Log.
            .overlay(alignment: .leading) {
                if canTick, !isOpen {
                    Button(action: onTick) {
                        SelectionTick(isOn: isTicked).opacity(isTicked || isTileHovered ? 1 : 0)
                            .padding(.horizontal, DM.rowInset)
                            .frame(height: height)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .onHover { isTileHovered = $0 }
                    .animation(DMMotion.hover, value: isTileHovered)
                    .accessibilityLabel("Select \(look.name)")
                    .accessibilityAddTraits(isTicked ? .isSelected : [])
                    .clickProbe("insightsTick")
                }
            }
            .clickProbe("insightsRow")
            .focusable(false)
            .onHover { isHovered = $0 }
            .animation(DMMotion.hover, value: isHovered)
            .accessibilityElement(children: .combine)
            .accessibilityHint(isOpen ? "Closes it" : (look.isGroup ? "Shows its categories" : "Shows its largest transactions"))
        } detail: { row in
            VStack(spacing: 0) {
                if row.members.isEmpty {
                    ForEach(row.entries.prefix(3).map(\.index), id: \.self) { index in
                        EntryLine(transaction: content.transactions[index], columns: columns, scroll: scroll)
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
                    // The Log lists everything in an account, not only this side of it, so it says no number.
                    ShowAllLine(count: look.account == nil ? row.entries.count : nil) {
                        if let account = look.account {
                            model.showInLog(accountInPeriod: account)
                        } else {
                            model.showInLog(look.filter == .uncategorised ? .uncategorisedOnly(income: row.isIncome) : look.filter)
                        }
                    }
                }
            }
            .padding(.bottom, 4)
            .clickProbe("insightsOpen")
        }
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
                if columns.showsMonths {
                    MonthCells(values: row.columns, colour: look.colour, currencyCode: model.mainCurrency)
                } else {
                    Meter(share: largest > 0 ? row.total / largest : 0, colour: look.colour)
                }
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
            .padding(.horizontal, DM.rowInset - 2)
            .frame(height: height)
            .background(isHovered ? DM.hoverOnCard : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .padding(.horizontal, 2)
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

/// The one transaction that's open on the page. Its edits live here, and are saved when it closes.
@MainActor
private final class OpenLine: ObservableObject {
    /// The same transaction can be listed twice: in its category, and among the largest.
    enum Place { case category, largest }

    struct Item {
        let id: NSManagedObjectID
        let place: Place
        let form: TransactionForm?
    }

    @Published private(set) var open: Item? {
        didSet { if open?.id != model?.insightsOpenID { model?.insightsOpenID = open?.id } }
    }
    private weak var model: MacModel?

    func item(_ transaction: Transaction, in place: Place) -> Item? {
        open.flatMap { $0.id == transaction.objectID && $0.place == place ? $0 : nil }
    }

    func show(_ transaction: Transaction, in place: Place, model: MacModel, data: DataController, _ undoManager: UndoManager?) {
        guard item(transaction, in: place) == nil else { return }
        close(undoManager)
        var form: TransactionForm?
        if !transaction.isTransfer {
            let new = TransactionForm()
            new.load(EditorRequest(editing: transaction.objectID), model: model, data: data)
            form = new
        }
        self.model = model
        open = Item(id: transaction.objectID, place: place, form: form)
        model.closeOpenRow = { [weak self] in self?.close(undoManager) }
    }

    /// Saves and closes. Someone who pressed Return on what can't be saved is told and stays; someone who clicked away
    /// keeps everything but the amount.
    func close(_ undoManager: UndoManager?, isAsked: Bool = false) {
        guard let item = open else { return }
        if let form = item.form, !form.save(undoManager: undoManager) {
            if isAsked {
                NSSound.beep()
                return
            }
            form.saveWhatCanBe(undoManager: undoManager)
        }
        forget()
    }

    func cancel() {
        open?.form?.discard()
        forget()
    }

    func forget() {
        open = nil
        model?.closeOpenRow = nil
    }
}

/// A transaction on Insights: a line that opens in place, as in the Log.
private struct OpeningLine<Line: View>: View {
    @ObservedObject var transaction: Transaction
    let place: OpenLine.Place
    let scroll: (UnitPoint?) -> Void
    @ViewBuilder let line: Line
    @EnvironmentObject private var lines: OpenLine
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let item = lines.item(transaction, in: place)
        OpeningRow(isOpen: item != nil, item: item, covers: true, surface: place == .category ? .fill : .card, scroll: scroll) {
            Button { lines.show(transaction, in: place, model: model, data: data, undoManager) } label: { line }
                .buttonStyle(.plain)
                .focusable(false)
                .opacity(item == nil ? 1 : 0)
                .animation(DMMotion.hover, value: item == nil)
                .allowsHitTesting(item == nil)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Edit")
                .accessibilityHidden(item != nil)
                .contextMenu {
                    Button("Show in Log") { model.showInLog(transaction) }
                    Divider()
                    TransactionMenu(transactions: [transaction])
                }
        } detail: { item in
            OpenTransaction(transaction: transaction, form: item.form, onShowInLog: showInLog, onSave: { lines.close(undoManager, isAsked: true) },
                            onCancel: lines.cancel, onDuplicate: {
                lines.close(undoManager)
                model.duplicate(transaction, undoManager: undoManager)
            }, onDelete: {
                lines.forget()
                model.delete([transaction], undoManager: undoManager)
            }, lineHeight: place == .category ? 32 : DM.row, weight: place == .category ? .regular : .medium)
        }
    }

    private func showInLog() {
        lines.close(undoManager)
        model.showInLog(transaction)
    }
}

/// One transaction inside an open category, its amount under the category's.
private struct EntryLine: View {
    @ObservedObject var transaction: Transaction
    let columns: InsightsColumns
    let scroll: (UnitPoint?) -> Void
    @EnvironmentObject private var model: MacModel
    @State private var isHovered = false
    @DMMetric private var height: CGFloat = 32

    var body: some View {
        let day = transaction.wrappedDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        OpeningLine(transaction: transaction, place: .category, scroll: scroll) {
            columns.row {
                Text(verbatim: model.title(transaction)).dmText(.body).lineLimit(1).padding(.leading, DM.tile + 12).help(model.title(transaction))
            } meter: {
                Text(verbatim: day).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1)
            } amount: {
                // In the main currency like the total above it, so the lines add up.
                MoneyText(amount: model.value(transaction), currencyCode: model.mainCurrency, style: .body).minimumScaleFactor(0.6)
            } share: { EmptyCell() } change: { EmptyCell() } average: { EmptyCell() } count: { EmptyCell() }
            .padding(.horizontal, DM.rowInset - 2)
            .frame(height: height)
            .background(isHovered ? DM.hoverOnCard : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .clickProbe("insightsEntry")
        }
    }
}

/// One transaction in a list under the table: its name and note in the table's columns, and its amount at the end, where it
/// stays when the line opens.
private struct TransactionLine: View {
    @ObservedObject var transaction: Transaction
    let place: OpenLine.Place
    let scroller: ScrollViewProxy
    /// Where the table has its bars, and shorter after the name when there's no room for them.
    let note: String
    let shortNote: String
    /// Nil without an exchange rate.
    let amount: Double?
    let columns: InsightsColumns
    @EnvironmentObject private var model: MacModel
    @State private var isHovered = false
    @DMMetric private var height = DM.row

    var body: some View {
        let id = "\(place)-\(transaction.objectID.uriRepresentation())"
        OpeningLine(transaction: transaction, place: place, scroll: { scroller.scrollTo(id, anchor: $0) }) {
            columns.row {
                HStack(spacing: 12) {
                    if let category = transaction.category {
                        EmojiTile(emoji: category.wrappedEmoji, colour: category.wrappedColour)
                    } else {
                        SymbolTile(symbol: Uncategorised.symbol(income: transaction.income))
                    }
                    HStack(spacing: 8) {
                        Text(verbatim: model.title(transaction)).dmText(.body, .medium).help(model.title(transaction))
                        if !columns.showsMeter {
                            Text(verbatim: shortNote).dmText(.body).foregroundStyle(DM.secondary).layoutPriority(1)
                        }
                    }
                    .lineLimit(1)
                }
            } meter: {
                Text(verbatim: note).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1)
            } amount: { EmptyCell() } share: { EmptyCell() } change: { EmptyCell() } average: { EmptyCell() } count: { EmptyCell() }
            .overlay(alignment: .trailing) {
                if let amount {
                    MoneyText(amount: amount, currencyCode: model.mainCurrency, weight: .medium, style: .body).fixedSize()
                } else {
                    Text(verbatim: "—").dmText(.body).foregroundStyle(DM.secondary)
                }
            }
            .padding(.horizontal, DM.rowInset)
            .frame(height: height)
            .background(isHovered ? DM.hover : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .animation(DMMotion.hover, value: isHovered)
            .clickProbe("insightsLine")
        }
        .id(id)
    }
}

/// Holds a column's width with nothing in it.
private struct EmptyCell: View {
    var body: some View { Color.clear.frame(height: 1) }
}

private struct ShowAllLine: View {
    let count: Int?
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Group {
                    if let count, count > 1 { Text("Show all \(count) in Log") } else { Text("Show in Log") }
                }
                .dmText(.body)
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

/// "3 more", under a list's first lines. Shows the rest.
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
