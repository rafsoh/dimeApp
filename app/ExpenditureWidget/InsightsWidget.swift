//
//  InsightsWidget.swift
//  dime
//
//  Created by Rafael Soh on 14/8/22.
//

import CoreData
import Foundation
import SwiftUI
import WidgetKit

struct InsightsWidget: Widget {
    let kind: String = "InsightsWidget"

    var body: some WidgetConfiguration {
        IntentConfiguration(kind: kind, intent: InsightsWidgetConfigurationIntent.self, provider: InsightsProvider()) { entry in
            InsightsWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Insights")
        .description("Analyse your expenditure breakdowns over various time periods.")
        .supportedFamilies([.systemMedium])
    }
}

struct InsightsProvider: IntentTimelineProvider {
    typealias Intent = InsightsWidgetConfigurationIntent

    public typealias Entry = InsightsWidgetEntry

    func placeholder(in _: Context) -> InsightsWidgetEntry {
        let results = loadData(type: .week, income: true)

        return InsightsWidgetEntry(date: Date(), amount: results.amount, duration: .week, maximum: results.maximum, dates: results.dates, dictionary: results.dateDictionary, numberOfDays: results.numberOfDays, average: results.average, categories: results.categories, income: true, conversion: results.report)
    }

    func getSnapshot(for configuration: InsightsWidgetConfigurationIntent, in _: Context, completion: @escaping (InsightsWidgetEntry) -> Void) {
        let loaded = loadData(type: configuration.duration, income: configuration.income == .income)

        let entry = InsightsWidgetEntry(date: Date(), amount: loaded.amount, duration: configuration.duration, maximum: loaded.maximum, dates: loaded.dates, dictionary: loaded.dateDictionary, numberOfDays: loaded.numberOfDays, average: loaded.average, categories: loaded.categories, income: configuration.income == .income, conversion: loaded.report)
        completion(entry)
    }

    func getTimeline(for configuration: InsightsWidgetConfigurationIntent, in _: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        DataController.shared.refreshRecordsForWidget()
        let loaded = loadData(type: configuration.duration, income: configuration.income == .income)

        let entry = InsightsWidgetEntry(date: Date(), amount: loaded.amount, duration: configuration.duration, maximum: loaded.maximum, dates: loaded.dates, dictionary: loaded.dateDictionary, numberOfDays: loaded.numberOfDays, average: loaded.average, categories: loaded.categories, income: configuration.income == .income, conversion: loaded.report)

        let timeline = Timeline(entries: [entry], policy: .after(DataController.nextWidgetRefresh()))

        completion(timeline)
    }

    func loadData(type: InsightsTimePeriod, income: Bool) -> (amount: Double, maximum: Double, average: Double, numberOfDays: Int, dates: [Date], dateDictionary: [Date: Double], categories: [HoldingCategory], report: ConversionReport) {
//        let dataController = DataController()
        let dataController = DataController.shared
        let itemRequest = dataController.fetchRequestForWidgetInsights(type: type, income: income)
        let categoryRequest = dataController.fetchRequestForCategories(income: income)

        let categories = dataController.results(for: categoryRequest)
        let transactions = dataController.results(for: itemRequest.fetchRequest)
        let converter = dataController.currencyConverter
        var report = ConversionReport()
        var iterativeDate = itemRequest.date

        switch type {
        case .unknown:
            return (0, 0, 0, 0, [Date](), [Date: Double](), [HoldingCategory](), report)
        case .week:
            var dates = [Date]()
            var nextDate = iterativeDate

            // calendar initialization
            var calendar = Calendar(identifier: .gregorian)

            calendar.firstWeekday = UserDefaults(suiteName: "group.com.rafaelsoh.dime")!.integer(forKey: "firstWeekday")
            calendar.minimumDaysInFirstWeek = 4

            var dictionary = [Date: Double]()
            var totalForWeek = 0.0
            var maximum = 0.0
            var numberOfDays = 0

            for _ in 1 ... 7 {
                nextDate = calendar.date(byAdding: .day, value: 1, to: iterativeDate)!

                let holding = transactions.filter {
                    $0.wrappedDate >= iterativeDate && $0.wrappedDate < nextDate
                }

                let holdingTotal = holding.total(using: converter)
                let total = holdingTotal.value
                report.merge(holdingTotal.report)

                totalForWeek += total

                dictionary[iterativeDate] = total

                if total > maximum {
                    maximum = total
                }

                if total != 0 {
                    numberOfDays += 1
                }

                dates.append(iterativeDate)
                iterativeDate = nextDate
            }

            let numberOfDaysPast = Calendar.current.dateComponents([.day], from: itemRequest.date, to: Date.now)

            var holdingCat = holdingCategories(categories, transactions: transactions, total: totalForWeek, converter: converter, income: income)

            let uncategorisedTotal = transactions.filter { $0.category == nil }.reduce(0.0) { $0 + converter.amountInBreakdown(of: $1.money) }

            if uncategorisedTotal != 0 {
                holdingCat.append(HoldingCategory(colour: Uncategorised.colour, emoji: "", name: Uncategorised.name, percent: uncategorisedTotal / totalForWeek, uncategorised: true))
            }

            holdingCat.sort(by: { lhs, rhs in
                lhs.percent > rhs.percent
            })

            return (totalForWeek, maximum, totalForWeek / Double((numberOfDaysPast.day! + 1)), numberOfDays, dates, dictionary, holdingCat, report)
        case .month:
            var dates = [Date]()
            var nextDate = iterativeDate

            let calendar = Calendar(identifier: .gregorian)
            // The user's month runs to the next one's start, which needn't be a calendar month: under the last-day
            // setting 30 Nov runs to 30 Dec.
            let periodEnd = monthPeriodStart(after: iterativeDate)
            let range = 0 ..< max(1, Calendar.current.dateComponents([.day], from: iterativeDate, to: periodEnd).day ?? 1)

            var dictionary = [Date: Double]()
            var totalForMonth = 0.0
            var maximum = 0.0
            var numberOfDays = 0

            for _ in 1 ... range.count {
                nextDate = calendar.date(byAdding: .day, value: 1, to: iterativeDate)!

                let holding = transactions.filter {
                    $0.wrappedDate >= iterativeDate && $0.wrappedDate < nextDate
                }

                let holdingTotal = holding.total(using: converter)
                let total = holdingTotal.value
                report.merge(holdingTotal.report)

                totalForMonth += total

                dictionary[iterativeDate] = total

                if total > maximum {
                    maximum = total
                }

                if total != 0 {
                    numberOfDays += 1
                }

                dates.append(iterativeDate)
                iterativeDate = nextDate
            }

            let numDays = Calendar.current.dateComponents([.day], from: itemRequest.date, to: Date.now)

            var holdingCat = holdingCategories(categories, transactions: transactions, total: totalForMonth, converter: converter, income: income)

            let uncategorisedTotal = transactions.filter { $0.category == nil }.reduce(0.0) { $0 + converter.amountInBreakdown(of: $1.money) }

            if uncategorisedTotal != 0 {
                holdingCat.append(HoldingCategory(colour: Uncategorised.colour, emoji: "", name: Uncategorised.name, percent: uncategorisedTotal / totalForMonth, uncategorised: true))
            }

            holdingCat.sort(by: { lhs, rhs in
                lhs.percent > rhs.percent
            })

            return (totalForMonth, maximum, totalForMonth / Double((numDays.day! + 1)), numberOfDays, dates, dictionary, holdingCat, report)
        case .year:
            // trackin dates
            var dates = [Date]()
            var nextDate = iterativeDate

            let calendar = Calendar(identifier: .gregorian)

            var dictionary = [Date: Double]()
            var totalForYear = 0.0
            var maximum = 0.0
            var numberOfDays = 0

            // Each bar is one of the user's months, as on the Insights tab.
            let starts = yearMonthBarStarts(year: itemRequest.date)
            let yearEnd = calendar.date(byAdding: .year, value: 1, to: itemRequest.date)!

            for index in starts.indices {
                iterativeDate = starts[index]
                nextDate = index + 1 < starts.count ? starts[index + 1] : yearEnd

                let holding = transactions.filter {
                    $0.wrappedDate >= iterativeDate && $0.wrappedDate < nextDate
                }

                let holdingTotal = holding.total(using: converter)
                let total = holdingTotal.value
                report.merge(holdingTotal.report)

                totalForYear += total

                dictionary[iterativeDate] = total

                if total > maximum {
                    maximum = total
                }

                if total != 0 {
                    numberOfDays += 1
                }

                dates.append(iterativeDate)
                iterativeDate = nextDate
            }

            let months = (yearMonthBarIndex(of: Date.now, in: starts) ?? 11) + 1

            var holdingCat = holdingCategories(categories, transactions: transactions, total: totalForYear, converter: converter, income: income)

            let uncategorisedTotal = transactions.filter { $0.category == nil }.reduce(0.0) { $0 + converter.amountInBreakdown(of: $1.money) }

            if uncategorisedTotal != 0 {
                holdingCat.append(HoldingCategory(colour: Uncategorised.colour, emoji: "", name: Uncategorised.name, percent: uncategorisedTotal / totalForYear, uncategorised: true))
            }

            holdingCat.sort(by: { lhs, rhs in
                lhs.percent > rhs.percent
            })

            return (totalForYear, maximum, totalForYear / Double(months), numberOfDays, dates, dictionary, holdingCat, report)
        }
    }
}

struct InsightsWidgetEntry: TimelineEntry {
    let date: Date
    let amount: Double
    let duration: InsightsTimePeriod
    let maximum: Double
    let dates: [Date]
    let dictionary: [Date: Double]
    let numberOfDays: Int
    let average: Double
    let categories: [HoldingCategory]
    let income: Bool
    var conversion = ConversionReport()
}

/// The medium widget, laid out like the Spent and Categories cards on the Insights tab.
struct InsightsWidgetEntryView: View {
    let entry: InsightsProvider.Entry
    let formatter = InsightsFormatter.current

    var title: String {
        switch (entry.income, entry.duration) {
        case (true, .week):
            return String(localized: "Earned this week")
        case (false, .week):
            return String(localized: "Spent this week")
        case (true, .month):
            return String(localized: "Earned this month")
        case (false, .month):
            return String(localized: "Spent this month")
        case (true, .year):
            return String(localized: "Earned this year")
        case (false, .year):
            return String(localized: "Spent this year")
        case (true, _):
            return String(localized: "Earned")
        case (false, _):
            return String(localized: "Spent")
        }
    }

    var buckets: [WidgetChartBucket] {
        let yearly = entry.duration == .year
        let labelFormatter = DateFormatter()
        labelFormatter.dateFormat = yearly ? "MMMMM" : (entry.duration == .month ? "d" : "EEEEE")

        // A year's bars are the user's months, each named after the calendar month it mostly falls in.
        let currentBar = yearly ? yearMonthBarIndex(of: Date.now, in: entry.dates) : nil

        return entry.dates.enumerated().map { index, date in
            let named = yearly ? Calendar.current.date(byAdding: .month, value: index, to: entry.dates[0]) ?? date : date
            return WidgetChartBucket(
                date: date,
                value: entry.dictionary[date] ?? 0,
                label: entry.duration != .month || index % 7 == 0 ? labelFormatter.string(from: named) : "",
                isCurrent: yearly ? currentBar == index : Calendar.current.isDate(date, inSameDayAs: Date.now)
            )
        }
    }

    var body: some View {
        GeometryReader { proxy in
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    InsightsCardTitle(verbatim: title)

                    InsightsAmountText(amount: entry.amount, sign: entry.conversion.approximatePrefix, formatter: formatter, font: .app(.title2, weight: .semibold))
                        .widgetAmount()
                        .padding(.top, 2)

                    WidgetBarChart(buckets: buckets, average: entry.average, colour: entry.income ? Color.IncomeGreen : Color.PrimaryText, formatter: formatter)
                        .padding(.top, 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                InsightsWidgetCategories(categories: entry.categories, income: entry.income)
                    .frame(width: proxy.size.width * 0.42)
                    .frame(maxHeight: .infinity)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .budgetWidgetBackground()
        .widgetURL(URL(string: "dimeapp://insights"))
    }
}

struct HoldingCategory: Hashable {
    let colour: String
    let emoji: String
    let name: String
    let percent: Double
    var uncategorised = false
    /// A group's categories added up, shown with a folder.
    var group = false
}

/// Each category's share of `total`, with a group's categories added up under the group, as Insights shows them.
func holdingCategories(_ categories: [Category], transactions: [Transaction], total: Double, converter: CurrencyConverter, income: Bool) -> [HoldingCategory] {
    var spent: [NSManagedObjectID: Double] = [:]
    for transaction in transactions {
        guard let category = transaction.category else { continue }
        spent[category.objectID, default: 0] += converter.amountInBreakdown(of: transaction.money)
    }

    let resolved = categories.first?.managedObjectContext.map { CategoryGroups.resolve(in: $0, income: income) } ?? .empty
    var holding: [HoldingCategory] = []
    for row in resolved.hasGroups ? resolved.rows : categories.map(CategoryGroups.Resolved.Row.category) {
        switch row {
        case let .category(category):
            let amount = spent[category.objectID] ?? 0
            guard amount != 0 else { continue }
            holding.append(HoldingCategory(colour: category.wrappedColour, emoji: category.wrappedEmoji, name: category.wrappedName, percent: amount / total))
        case let .group(group, members):
            let amount = members.reduce(0) { $0 + (spent[$1.objectID] ?? 0) }
            guard amount != 0 else { continue }
            holding.append(HoldingCategory(colour: group.wrappedColour(members: members), emoji: "", name: group.wrappedName, percent: amount / total, group: true))
        }
    }
    return holding
}

struct WidgetChartBucket: Identifiable {
    let date: Date
    let value: Double
    let label: String
    let isCurrent: Bool

    var id: Date { date }

    var isFuture: Bool { date > Date.now }
}

/// A compact version of the Insights tab's bar chart: tracks behind every bar, today in full
/// strength while the period runs, and a dashed average with its label.
struct WidgetBarChart: View {
    let buckets: [WidgetChartBucket]
    let average: Double
    let colour: Color
    let formatter: InsightsFormatter

    private let averageLabelHeight: CGFloat = 15

    private var maxValue: Double {
        let maximum = max(buckets.map(\.value).max() ?? 0, average)
        return maximum > 0 ? maximum * 1.1 : 1
    }

    private var spacing: CGFloat {
        buckets.count > 20 ? 1.5 : (buckets.count > 8 ? 3 : 6)
    }

    private var radius: CGFloat {
        buckets.count > 20 ? 1.5 : (buckets.count > 8 ? 3 : 5)
    }

    private var trackOpacity: Double {
        buckets.count > 20 ? 0.055 : 0.07
    }

    private var emphasisesCurrent: Bool {
        buckets.contains(where: \.isCurrent)
    }

    // An average of one or two scattered days is noise, so it needs a quarter of the elapsed buckets.
    private var showsAverage: Bool {
        let withData = buckets.filter { $0.value > 0 }.count
        let elapsed = buckets.filter { !$0.isFuture }.count
        return average > 0 && withData > 1 && Double(withData) >= Double(elapsed) * 0.25
    }

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { proxy in
                let height = proxy.size.height

                HStack(alignment: .bottom, spacing: spacing) {
                    ForEach(buckets) { bucket in
                        bar(bucket, height: height)
                    }
                }
                .overlay {
                    if showsAverage {
                        averageOverlay(height: height)
                    }
                }
            }

            HStack(spacing: spacing) {
                ForEach(buckets) { bucket in
                    Text(bucket.label)
                        .font(.app(.caption2, weight: .medium))
                        .foregroundColor(bucket.isCurrent ? Color.PrimaryText : Color.SubtitleText)
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityHidden(true)
    }

    func bar(_ bucket: WidgetChartBucket, height: CGFloat) -> some View {
        let valueHeight = bucket.value > 0 ? max(3, height * bucket.value / maxValue) : 0
        let dimmed = emphasisesCurrent && !bucket.isCurrent

        return ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.PrimaryText.opacity(bucket.isFuture ? trackOpacity / 2 : trackOpacity))

            if valueHeight > 0 {
                RoundedRectangle(cornerRadius: min(radius, valueHeight / 2), style: .continuous)
                    .fill(colour.opacity(dimmed ? 0.7 : 1))
                    .frame(height: valueHeight)
                    .widgetAccent()
            }
        }
        .frame(maxWidth: .infinity)
    }

    // The label sits just above the line, or just below it when the line is too close to the top.
    func averageOverlay(height: CGFloat) -> some View {
        let averageY = height - height * average / maxValue
        let above = averageY - 2 - averageLabelHeight
        let labelY = above >= 0 ? above : min(averageY + 2, height - averageLabelHeight)

        return ZStack(alignment: .topTrailing) {
            Line()
                .stroke(Color.SubtitleText, style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [3, 3]))
                .frame(height: 1)
                .offset(y: averageY)

            WidgetTintReader { tinted in
                (Text("avg ") + Text(formatter.compact(average)).fontWeight(.semibold))
                    .font(.app(.caption2, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
                    .fixedSize()
                    .widgetPrivate()
                    .padding(.horizontal, 5)
                    .frame(height: averageLabelHeight)
                    // Tinted styles turn this backing white, the same as the text on it, so there it's left out.
                    .background(Color.PrimaryBackground.opacity(tinted ? 0 : 0.9), in: Capsule())
            }
            .offset(y: labelY)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

/// The share bar and top categories from the Insights tab's Categories card.
struct InsightsWidgetCategories: View {
    let categories: [HoldingCategory]
    let income: Bool

    /// Two rows, so the Log button always fits under them.
    private var top: [HoldingCategory] {
        Array(categories.prefix(2))
    }

    func colour(for category: HoldingCategory) -> String {
        guard !category.uncategorised else { return category.colour }
        return income ? Color.colorArray[(categories.firstIndex(of: category) ?? 0) % Color.colorArray.count] : category.colour
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if categories.isEmpty {
                Text("No transactions")
                    .font(.app(.subheadline, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                shareBar

                VStack(alignment: .leading, spacing: 5) {
                    ForEach(top, id: \.self) { category in
                        HStack(spacing: 6) {
                            WidgetEmojiTile(emoji: category.emoji, colour: colour(for: category), size: 20, symbol: category.uncategorised ? Uncategorised.symbol(income: income) : category.group ? "folder.fill" : nil)

                            Text(category.name)
                                .font(.app(.footnote, weight: .medium))
                                .foregroundColor(Color.PrimaryText)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Text("\(Int((category.percent * 100).rounded()))%")
                                .font(.app(.footnote, weight: .medium))
                                .foregroundColor(Color.SubtitleText)
                                .lineLimit(1)
                                .layoutPriority(1)
                        }
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }

            WidgetNewExpenseButton()
        }
    }

    var shareBar: some View {
        let shown = categories.filter { $0.percent >= 0.01 }
        let shownTotal = shown.reduce(0) { $0 + $1.percent }

        return GeometryReader { proxy in
            let available = proxy.size.width - 2 * CGFloat(max(0, shown.count - 1))

            HStack(spacing: 2) {
                ForEach(shown, id: \.self) { category in
                    Rectangle()
                        .fill(Color(hex: colour(for: category)))
                        .frame(width: max(4, available * category.percent / max(shownTotal, 0.0001)))
                }
            }
        }
        .frame(height: 10)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}
