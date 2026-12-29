//
//  InsightsPage.swift
//  DimeMac
//
//  A dashboard for the period: what was spent each day (or week, or month), money in and out over the last six
//  periods, then categories, the largest expenses and budgets.
//

import CoreData
import SwiftUI

struct InsightsPage: View {
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    /// Groups unfolded in By category. On the Mac a group opens in place; on iPhone and iPad it's tapped into.
    @State private var unfolded: Set<NSManagedObjectID> = []

    var body: some View {
        let _ = model.revision
        let interval = model.interval()
        let transactions = model.filteredTransactions(in: interval)
        let spent = model.spent(transactions)

        VStack(spacing: 0) {
            PageHeader(title: "Insights", subtitle: "\(model.periodLabel(interval)) · \(model.accountFilterName)") {
                AccountScopeMenu()
                Segmented(options: Span.allCases.map { ($0, $0.title) }, selection: Binding(
                    get: { model.span }, set: { model.span = $0; model.offset = 0 }))
                PeriodStepper(label: model.periodLabel(interval), back: { model.offset -= 1 }, forward: { model.offset += 1 },
                              canGoForward: model.offset < 0)
                ShareCSVButton(fileName: "Dime \(model.periodLabel(interval))") {
                    model.filteredTransactions(in: interval).oneLegPerTransfer()
                }
            }
            .overlay(alignment: .leading) { ShowSidebarButton() }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        spendingPanel(interval: interval, transactions: transactions, spent: spent)
                            .frame(maxWidth: .infinity)
                            .layoutPriority(2)
                        netPanel()
                            .frame(width: 300)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .top, spacing: 12) {
                        categoryPanel(transactions, spent: spent)
                        largestPanel(transactions)
                        budgetsPanel()
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 4)
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
    }

    // MARK: Spending

    private func spendingPanel(interval: DateInterval, transactions: [Transaction], spent: Double) -> some View {
        let buckets = spendingBuckets(interval: interval, transactions: transactions)
        let current = currentBucket(interval: interval, count: buckets.count)
        let elapsed = max(1, (current ?? (buckets.count - 1)) + 1)
        let average = spent / Double(elapsed)
        let previous = model.spent(model.filteredTransactions(in: model.interval(offset: model.offset - 1)))
        let change = previous > 0 ? (spent - previous) / previous * 100 : 0
        let unit = model.span == .week ? "day" : (model.span == .month ? "week" : "month")

        return ChartPanel(label: "Spent \(model.periodName.lowercased())",
                          value: AnyView(MoneyText(amount: spent, currencyCode: model.mainCurrency, size: 24, weight: .semibold)),
                          footLeading: "\(MoneyText.string(average, currencyCode: model.mainCurrency)) a \(unit) on average",
                          footTrailing: AnyView(changeText(change, hasPrevious: previous > 0))) {
            EmptyView()
        } chart: {
            ColumnChart(buckets: buckets, current: current, height: 200, average: average,
                        averageLabel: "avg \(MoneyText.string(average, currencyCode: model.mainCurrency, showCents: false))",
                        format: { MoneyText.string($0, currencyCode: model.mainCurrency) })
        }
    }

    private func changeText(_ change: Double, hasPrevious: Bool) -> some View {
        Group {
            if hasPrevious {
                Text("\(change <= 0 ? "↓" : "↑") \(Int(abs(change).rounded()))% vs last \(model.span.title.lowercased())")
                    .foregroundStyle(change <= 0 ? DM.incomeText : DM.over)
            } else {
                Text("")
            }
        }
    }

    private func spendingBuckets(interval: DateInterval, transactions: [Transaction]) -> [Bucket] {
        let calendar = model.calendar
        var starts: [Date] = []
        let step: Calendar.Component
        switch model.span {
        case .week: step = .day
        case .month: step = .weekOfYear
        case .year: step = .month
        }
        var cursor = model.span == .month ? (calendar.dateInterval(of: .weekOfYear, for: interval.start)?.start ?? interval.start) : interval.start
        while cursor < interval.end, starts.count < 12 {
            starts.append(cursor)
            cursor = calendar.date(byAdding: step, value: 1, to: cursor) ?? interval.end
        }
        return starts.enumerated().map { index, start in
            let end = index + 1 < starts.count ? starts[index + 1] : interval.end
            let inBucket = transactions.filter { $0.wrappedDate >= start && $0.wrappedDate < end }
            let label: String
            switch model.span {
            case .week: label = start.formatted(.dateTime.weekday(.abbreviated))
            case .month: label = max(start, interval.start).formatted(.dateTime.month(.abbreviated).day())
            case .year: label = start.formatted(.dateTime.month(.abbreviated))
            }
            return Bucket(id: index, label: label, value: model.spent(inBucket))
        }
    }

    private func currentBucket(interval: DateInterval, count: Int) -> Int? {
        guard model.offset == 0 else { return count - 1 }
        let calendar = model.calendar
        let now = Date()
        switch model.span {
        case .week:
            return calendar.dateComponents([.day], from: interval.start, to: calendar.startOfDay(for: now)).day
        case .month:
            let first = calendar.dateInterval(of: .weekOfYear, for: interval.start)?.start ?? interval.start
            return calendar.dateComponents([.weekOfYear], from: first, to: now).weekOfYear
        case .year:
            return calendar.component(.month, from: now) - 1
        }
    }

    // MARK: Net

    private func netPanel() -> some View {
        let buckets: [Bucket] = (0..<6).map { index in
            let offset = model.offset - 5 + index
            let interval = model.interval(offset: offset)
            let transactions = model.filteredTransactions(in: interval)
            let label: String
            switch model.span {
            case .week: label = interval.start.formatted(.dateTime.month(.abbreviated).day())
            case .month: label = interval.start.formatted(.dateTime.month(.abbreviated))
            case .year: label = interval.start.formatted(.dateTime.year())
            }
            return Bucket(id: index, label: label, value: model.earned(transactions), second: model.spent(transactions))
        }
        let current = buckets[5]
        let net = current.value - current.second

        return ChartPanel(label: "Net \(model.periodName.lowercased())",
                          value: AnyView(MoneyText(amount: net, currencyCode: model.mainCurrency, sign: net < 0 ? .expense : .income,
                                                   size: 24, weight: .semibold)),
                          footLeading: "Income \(MoneyText.string(current.value, currencyCode: model.mainCurrency))",
                          footTrailing: AnyView(Text("Spent \(MoneyText.string(current.second, currencyCode: model.mainCurrency))"))) {
            Legend(items: [(DM.income, "In"), (DM.ink, "Out")])
        } chart: {
            PairChart(buckets: buckets, current: 5, height: 200)
        }
    }

    // MARK: Lists

    private func categoryPanel(_ transactions: [Transaction], spent: Double) -> some View {
        let totals = model.groupedCategoryTotals(transactions)
        return Panel {
            PanelTitle(title: "By category", trailing: "\(totals.count) categor\(totals.count == 1 ? "y" : "ies")")
            if totals.isEmpty {
                Text("Nothing spent yet.").font(.system(size: 13)).foregroundStyle(DM.secondary)
            } else {
                GeometryReader { proxy in
                    HStack(spacing: 2) {
                        ForEach(totals) { total in
                            Rectangle().fill(Color(dimeColour: total.colour))
                                .frame(width: max(2, (proxy.size.width - CGFloat(totals.count - 1) * 2) * CGFloat(total.total / max(spent, 0.01))))
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 8)
                .padding(.bottom, 8)
                ForEach(totals.prefix(6)) { total in
                    if total.isGroup, let id = total.id {
                        let open = unfolded.contains(id)
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                if open { unfolded.remove(id) } else { unfolded.insert(id) }
                            }
                        } label: {
                            categoryRow(total, spent: spent, chevron: open ? "chevron.down" : "chevron.forward")
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityValue(Text(open ? "Expanded" : "Collapsed"))
                        .accessibilityAddTraits(.isButton)
                        if open {
                            ForEach(total.members) { member in
                                categoryRow(member, spent: spent, chevron: nil)
                                    .padding(.leading, 30)
                                    .transition(.opacity)
                            }
                        }
                    } else {
                        categoryRow(total, spent: spent, chevron: nil)
                    }
                }
            }
        }
    }

    /// A category's or group's line: its tile, name, share of spending and amount. A group shows a folder.
    private func categoryRow(_ total: CategoryTotal, spent: Double, chevron: String?) -> some View {
        HStack(spacing: 10) {
            if total.isGroup {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(dimeColour: total.colour).opacity(0.2))
                    .frame(width: 20, height: 20)
                    .overlay(Image(systemName: "folder.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color(dimeColour: total.colour)))
            } else {
                EmojiTile(emoji: total.emoji, colour: total.colour)
            }
            Text(total.name).lineLimit(1).layoutPriority(1)
                .accessibilityLabel(total.isGroup ? Text("\(total.name), group") : Text(total.name))
            if let chevron {
                Image(systemName: chevron).font(.system(size: 10, weight: .semibold)).foregroundStyle(DM.secondary)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 8)
            Text("\(Int((total.total / max(spent, 0.01) * 100).rounded()))%").font(.system(size: 12)).monospacedDigit()
                .foregroundStyle(DM.secondary).fixedSize()
            MoneyText(amount: total.total, currencyCode: model.mainCurrency).fixedSize()
        }
        .font(.system(size: 13))
        .frame(height: 32)
    }

    private func largestPanel(_ transactions: [Transaction]) -> some View {
        let largest = transactions.filter { model.counts($0) && !$0.income }.sorted { model.value($0) > model.value($1) }.prefix(5)
        return Panel {
            PanelTitle(title: "Largest expenses", trailing: model.periodName)
            if largest.isEmpty {
                Text("Nothing spent yet.").font(.system(size: 13)).foregroundStyle(DM.secondary)
            }
            ForEach(Array(largest), id: \.objectID) { transaction in
                Button {
                    model.select(transaction.objectID)
                    model.page = .log
                } label: {
                    HStack(spacing: 10) {
                        EmojiTile(emoji: transaction.category?.wrappedEmoji ?? "❓", colour: transaction.wrappedColour)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.title(transaction)).lineLimit(1)
                            Text(transaction.wrappedDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                                .font(.system(size: 11.5)).foregroundStyle(DM.secondary).lineLimit(1)
                        }
                        .layoutPriority(1)
                        Spacer(minLength: 8)
                        MoneyText(amount: transaction.wrappedAmount, currencyCode: transaction.currencyCode ?? model.mainCurrency, sign: .expense)
                            .fixedSize()
                    }
                    .font(.system(size: 13))
                    .frame(height: 38)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func budgetsPanel() -> some View {
        let budgets = data.getAllBudgets().filter { $0.category != nil }.prefix(4)
        return Panel {
            PanelTitle(title: "Budgets", trailing: Date().formatted(.dateTime.month(.wide)))
            if budgets.isEmpty {
                Text("No budgets yet. Add one in Plan.").font(.system(size: 13)).foregroundStyle(DM.secondary)
            }
            ForEach(Array(budgets), id: \.objectID) { budget in
                let figures = model.figures(for: budget)
                let spent = figures.spent
                let over = figures.isOver
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(budget.wrappedName).font(.system(size: 13)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text("\(MoneyText.string(spent, currencyCode: model.mainCurrency)) of \(MoneyText.string(figures.total, currencyCode: model.mainCurrency, showCents: false))")
                            .font(.system(size: 12)).monospacedDigit()
                            .foregroundStyle(over ? DM.over : DM.secondary)
                    }
                    ProgressBar(share: figures.total > 0 ? spent / figures.total : 0, colour: over ? DM.over : DM.ink)
                }
                .padding(.bottom, 12)
            }
        }
    }
}
