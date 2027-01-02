//
//  RecurringWidget.swift
//  ExpenditureWidgetExtension
//
//  What repeats this month: what it comes to, the days it falls on, and what's next.
//

import SwiftUI
import WidgetKit

struct RecurringWidget: Widget {
    let kind = "RecurringWidget"

    private var supportedFamilies: [WidgetFamily] {
        if #available(iOSApplicationExtension 16, *) {
            return [.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline]
        }
        return [.systemSmall, .systemMedium, .systemLarge]
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: RecurringProvider()) { entry in
            RecurringWidgetView(entry: entry)
        }
        .configurationDisplayName("Recurring Calendar")
        .description("See what's due and when")
        .supportedFamilies(supportedFamilies)
    }
}

struct RecurringWidgetEntry: TimelineEntry {
    let date: Date
    let calendar: RecurringCalendar
}

struct RecurringProvider: TimelineProvider {
    func placeholder(in _: Context) -> RecurringWidgetEntry {
        entry()
    }

    func getSnapshot(in context: Context, completion: @escaping (RecurringWidgetEntry) -> Void) {
        let current = entry()
        completion(context.isPreview && current.calendar.isEmpty ? Self.sample() : current)
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<RecurringWidgetEntry>) -> Void) {
        DataController.shared.refreshRecordsForWidget()
        completion(Timeline(entries: [entry()], policy: .after(DataController.nextWidgetRefresh())))
    }

    private func entry(now: Date = .now) -> RecurringWidgetEntry {
        // The widget writes amounts in the main currency and names no account, so it counts them all.
        RecurringWidgetEntry(date: now, calendar: .month(.shared, containing: now, everyAccount: true, now: now))
    }

    /// What the widget gallery shows before anything repeats.
    private static func sample(now: Date = .now) -> RecurringWidgetEntry {
        let calendar = RecurringCalendar.displayCalendar
        let month = calendar.dateInterval(of: .month, for: now) ?? DateInterval(start: now, duration: 30 * 86400)
        let today = calendar.startOfDay(for: now)
        let charges: [(day: Int, name: String, emoji: String, colour: String, amount: Double)] = [
            (1, String(localized: "Rent"), "🏠", "#3E8EDE", 1200), (5, "Netflix", "🎬", "#E05A8A", 15.49), (9, "Spotify", "🎧", "#A06CD5", 10.99),
            (14, "iCloud+", "☁️", "#5AB0E8", 2.99), (19, "Disney+", "🍿", "#E5A823", 9.99), (26, "Duolingo", "🦉", "#4CAF7A", 6.99)
        ]
        var payments: [RecurringPayment] = []
        var upcoming: [RecurringPayment] = []
        for charge in charges {
            guard let date = calendar.date(byAdding: .day, value: charge.day - 1, to: month.start) else { continue }
            func payment(on date: Date) -> RecurringPayment {
                RecurringPayment(id: "sample-\(charge.name)-\(date.timeIntervalSince1970)", object: nil, name: charge.name, emoji: charge.emoji, colour: charge.colour,
                                 date: date, amount: charge.amount, cadence: "", isPaid: date < today)
            }
            payments.append(payment(on: date))
            if let next = date < today ? calendar.date(byAdding: .month, value: 1, to: date) : date { upcoming.append(payment(on: next)) }
        }
        return RecurringWidgetEntry(date: now, calendar: RecurringCalendar(kind: .month, interval: month, payments: payments,
                                                                           upcoming: upcoming.sorted { $0.date < $1.date }, now: now, calendar: calendar))
    }
}

struct RecurringWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: RecurringWidgetEntry
    private let formatter = InsightsFormatter.current

    private var calendar: RecurringCalendar { entry.calendar }
    /// Soonest first: what's left of this month, then next month's.
    private var next: [RecurringPayment] { calendar.upcoming }

    var body: some View {
        if #available(iOSApplicationExtension 16, *), family == .accessoryInline {
            inline
        } else if #available(iOSApplicationExtension 16, *), family == .accessoryRectangular {
            rectangular
                .accessoryWidgetBackground()
                .widgetURL(URL(string: "dimeapp://insights"))
        } else {
            home
                .dynamicTypeSize(...DynamicTypeSize.large)
                .budgetWidgetBackground()
                .widgetURL(URL(string: calendar.isEmpty ? "dimeapp://newExpense" : "dimeapp://insights"))
        }
    }

    @ViewBuilder
    private var home: some View {
        if calendar.isEmpty {
            empty
        } else {
            switch family {
            case .systemMedium: medium
            case .systemLarge: large
            default: small
            }
        }
    }

    // MARK: Home Screen

    private var section: RecurringCalendar.Section { calendar.sections[0] }

    private var amount: some View {
        VStack(alignment: .leading, spacing: 1) {
            InsightsCardTitle("Recurring")

            if calendar.payments.isEmpty {
                Text("Nothing due")
                    .font(.app(.title3, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                InsightsAmountText(amount: calendar.total, sign: calendar.report.approximatePrefix, formatter: formatter, font: .app(.title2, weight: .semibold))
                    .widgetAmount()

                Text("this month")
                    .font(.app(.footnote, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            amount

            Spacer(minLength: 6)

            // Seven across and up to six down, in what's left of the height.
            RecurringMiniMonth(section: section, spacing: 2.5, fadesPaid: true)
                .aspectRatio(7 / CGFloat(max(section.weeks.count, 1)), contentMode: .fit)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 18) {
            small

            VStack(alignment: .leading, spacing: 0) {
                InsightsCardTitle("Next Up")
                    .padding(.bottom, 6)

                ForEach(next.prefix(3)) { payment in
                    row(payment)
                        .frame(maxHeight: .infinity)
                }

                // Fewer than three keep to the top.
                ForEach(Array(min(next.count, 3) ..< 3), id: \.self) { _ in
                    Color.clear.frame(maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func row(_ payment: RecurringPayment) -> some View {
        HStack(spacing: 8) {
            WidgetEmojiTile(emoji: payment.emoji ?? "", colour: payment.colour, size: 28, symbol: payment.emoji == nil ? Uncategorised.symbol(income: false) : nil)

            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: payment.name)
                    .font(.app(.footnote, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)

                Text(verbatim: payment.shortDue)
                    .font(.app(.caption2, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
            }
            .lineLimit(1)
            .widgetPrivate()

            Spacer(minLength: 2)

            if let amount = payment.amount {
                Text(verbatim: formatter.compact(amount))
                    .font(.app(.footnote, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)
                    .layoutPriority(1)
                    .widgetAmount()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                amount

                Spacer(minLength: 0)

                if let first = next.first {
                    VStack(alignment: .trailing, spacing: 1) {
                        InsightsCardTitle("Next Up")

                        Text(verbatim: first.name)
                            .font(.app(.subheadline, weight: .semibold))
                            .foregroundColor(Color.PrimaryText)

                        Text(verbatim: first.due)
                            .font(.app(.footnote, weight: .medium))
                            .foregroundColor(Color.SubtitleText)
                    }
                    .lineLimit(1)
                    .widgetPrivate()
                    .accessibilityElement(children: .combine)
                }
            }

            Spacer(minLength: 8)

            WidgetTintReader { tinted in
                VStack(spacing: 5) {
                    RecurringWeekdays(spacing: 5, size: 11)

                    RecurringGrid(section: section, spacing: 5) { day in
                        RecurringDayTile(day: day, fadesPaid: true, isTinted: tinted, surface: Color.PrimaryBackground)
                    }
                    // A month across six weeks gets smaller squares rather than running out of the widget.
                    .aspectRatio(7 / CGFloat(max(section.weeks.count, 1)), contentMode: .fit)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 0) {
            InsightsCardTitle("Recurring")

            Spacer(minLength: 6)

            Text("Rent, bills and subscriptions show here once they repeat.")
                .font(.app(.footnote, weight: .medium))
                .foregroundColor(Color.SubtitleText)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 6)

            if family == .systemSmall {
                // A small widget opens from anywhere, so this only says what it does.
                Label("widget-log-button", systemImage: "plus")
                    .font(.app(.subheadline, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else {
                WidgetNewExpenseButton()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Lock Screen

    /// "$456 this month".
    private var summary: String {
        guard !calendar.payments.isEmpty else { return String(localized: "Nothing due") }
        return "\(formatter.rounded(calendar.total)) \(String(localized: "this month"))"
    }

    private var inline: some View {
        Group {
            if let first = next.first {
                Text(verbatim: "\(first.name), \(first.due)")
            } else {
                Text("Nothing due")
            }
        }
        .widgetPrivate()
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: summary)
                .font(.app(.headline, weight: .semibold))
                .widgetAmount()

            ForEach(next.prefix(2)) { payment in
                Text(verbatim: "\(payment.name), \(payment.due)")
                    .font(.app(.subheadline, weight: .medium))
                    .foregroundColor(.secondary)
                    .widgetPrivate()
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
