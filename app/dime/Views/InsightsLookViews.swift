//
//  InsightsLookViews.swift
//  dime
//
//  Insights' chart as a few looks at the same spending, swiped through in the same card: its bars, each day of a month,
//  how it builds up, and the days of the week. Also the card for the largest expenses and the names most was spent on.
//

import SwiftUI

struct InsightsChartPager<Chart: View>: View {
    enum Look: Hashable { case bars, days, pace, weekdays }

    /// Nil for income and transfers, which only have bars.
    let looks: InsightsLooks?
    let period: InsightsPeriod
    let formatter: InsightsFormatter
    let onDay: (Date) -> Void
    @ViewBuilder let chart: Chart

    @State private var look = Look.bars

    private let margin: CGFloat = 16

    private var shown: [Look] {
        guard let looks else { return [.bars] }
        return [.bars] + (looks.showsDays ? [.days] : []) + (looks.showsPace ? [.pace] : []) + (looks.showsWeekdays ? [.weekdays] : [])
    }

    var body: some View {
        let shown = shown

        if let looks, shown.count > 1 {
            VStack(spacing: 12) {
                // Swiped pages have no height of their own, so the bars, unseen, give them theirs.
                chart
                    .padding(.horizontal, margin)
                    .hidden()
                    .overlay {
                        TabView(selection: $look) {
                            ForEach(shown, id: \.self) { look in
                                page(look, looks)
                                    .padding(.horizontal, margin)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                    .tag(look)
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                    }

                HStack(spacing: 7) {
                    ForEach(shown, id: \.self) { item in
                        Circle()
                            .fill(Color.PrimaryText.opacity(item == look ? 1 : 0.2))
                            .frame(width: 6, height: 6)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: look)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            }
            .onChange(of: shown) { shown in
                if !shown.contains(look) { look = .bars }
            }
            .onAppear {
                #if DEBUG
                // `-insightsLook days|pace|weekdays` swipes to that look, for screenshots.
                let arguments = ProcessInfo.processInfo.arguments
                if let index = arguments.firstIndex(of: "-insightsLook"), index + 1 < arguments.count {
                    switch arguments[index + 1] {
                    case "days": look = .days
                    case "pace": look = .pace
                    default: look = .weekdays
                    }
                }
                #endif
                // The period can change while there's only the bars, as for income.
                if !shown.contains(look) { look = .bars }
            }
        } else {
            chart
                .padding(.horizontal, margin)
        }
    }

    @ViewBuilder private func page(_ look: Look, _ looks: InsightsLooks) -> some View {
        switch look {
        case .bars: chart
        case .days: InsightsDaysLook(patterns: looks.patterns, formatter: formatter, onSelect: onDay)
        case .pace: InsightsPaceLook(looks: looks, period: period, formatter: formatter)
        case .weekdays: InsightsWeekdayLook(weekdays: looks.patterns.weekdays, formatter: formatter)
        }
    }
}

/// A look's name on the left and what it says on the right, laid out as the bars' own.
private struct InsightsLookHeading: View {
    let title: LocalizedStringKey
    let caption: Text?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.app(.subheadline, weight: .semibold))
                .lineLimit(1)
                .layoutPriority(1)

            Spacer(minLength: 0)

            if let caption {
                caption
                    .font(.app(.subheadline, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .foregroundColor(Color.SubtitleText)
        .padding(.bottom, 6)
    }
}

// MARK: - Every day

/// A month as its calendar, darker the more was spent. The most expensive day is ringed until another is tapped, which
/// opens what was logged on it.
private struct InsightsDaysLook: View {
    let patterns: InsightsPatterns
    let formatter: InsightsFormatter
    let onSelect: (Date) -> Void

    @State private var picked: Date?

    private let gap: CGFloat = 5
    private static let opacities = [0.06, 0.2, 0.42, 0.68, 1]

    var body: some View {
        let calendar = TransactionSearchQuery.appCalendar()
        let shades = patterns.shades
        let lead = patterns.days.first.map { (calendar.component(.weekday, from: $0.date) - calendar.firstWeekday + 7) % 7 } ?? 0
        let rows = max((patterns.days.count + lead + 6) / 7, 1)
        let current = patterns.days.first { $0.date == picked } ?? patterns.biggest

        VStack(spacing: 8) {
            InsightsLookHeading(title: "Every Day", caption: current.map { day in
                Text(verbatim: CachedFormatter.date(template: "dMMM").string(from: day.date) + " · " + formatter.rounded(day.total))
            })

            VStack(spacing: gap) {
                ForEach(0 ..< rows, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(0 ..< 7, id: \.self) { column in
                            let index = row * 7 + column - lead
                            if patterns.days.indices.contains(index) {
                                cell(patterns.days[index], number: calendar.component(.day, from: patterns.days[index].date), shades: shades, isOn: patterns.days[index].date == current?.date)
                            } else {
                                Color.clear
                            }
                        }
                    }
                }
            }
        }
    }

    private func cell(_ day: InsightsPatterns.Day, number: Int, shades: [Double], isOn: Bool) -> some View {
        let shade = day.isFuture ? 0 : InsightsPatterns.shade(day.total, shades)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            picked = day.date
            if day.total > 0 { onSelect(day.date) }
        } label: {
            shape
                .fill(Color.PrimaryText.opacity(day.isFuture ? 0.03 : Self.opacities[shade]))
                .overlay {
                    Text(verbatim: number.formatted())
                        .font(.app(.caption, weight: .semibold))
                        .foregroundColor(shade >= 3 ? Color.SettingsBackground : (shade == 0 ? Color.SubtitleText : Color.PrimaryText))
                        .opacity(day.isFuture ? 0.5 : 1)
                        .minimumScaleFactor(0.6)
                }
                .overlay {
                    if isOn {
                        // Set in from the edge, so it shows on the darkest day as well.
                        shape.inset(by: 2)
                            .stroke(Color.SettingsBackground, lineWidth: 1.5)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(day.isFuture)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: CachedFormatter.date(template: "EEEEdMMMM").string(from: day.date)))
        .accessibilityValue(Text(verbatim: formatter.string(day.total)))
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Pace

/// What had been spent by each day: this period in black, and the usual one, or the last, in grey.
private struct InsightsPaceLook: View {
    let looks: InsightsLooks
    let period: InsightsPeriod
    let formatter: InsightsFormatter

    private var now: [Double] { looks.patterns.pace }
    private var count: Int { max(looks.patterns.days.count, looks.base.count) }
    private var top: Double { max(now.last ?? 0, looks.base.last ?? 0, 0.01) * 1.04 }

    private var caption: Text {
        let change = looks.paceChange
        let sign = abs(change) < 0.5 ? "" : (change > 0 ? "+" : "−")
        let versus = looks.isUsual ? Text("vs usual") : Text("vs \(period.previousName)")
        return Text(verbatim: sign + formatter.rounded(abs(change)) + " ") + versus
    }

    /// The first, middle and last days, or months of a longer period.
    private var labels: [String] {
        let days = looks.patterns.days
        guard let first = days.first, let last = days.last else { return [] }
        let format = days.count <= 7 ? "EEE" : (days.count <= 31 ? "d" : "MMM")
        let formatter = CachedFormatter.date(template: format)
        return [first, days[days.count / 2], last].map { formatter.string(from: $0.date) }
    }

    var body: some View {
        VStack(spacing: 8) {
            InsightsLookHeading(title: "Pace", caption: caption)

            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    InsightsPaceLine(values: looks.base, count: count, top: top)
                        .stroke(Color.PrimaryText.opacity(0.25), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))

                    InsightsPaceLine(values: now, count: count, top: top)
                        .stroke(Color.PrimaryText, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))

                    if let last = now.last {
                        Circle()
                            .fill(Color.PrimaryText)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(Color.SettingsBackground, lineWidth: 2.5))
                            .position(x: proxy.size.width * CGFloat(now.count - 1) / CGFloat(max(count - 1, 1)), y: proxy.size.height * CGFloat(1 - last / top))
                    }
                }
            }
            .frame(maxHeight: .infinity)

            HStack {
                ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                    if index > 0 { Spacer(minLength: 0) }
                    Text(verbatim: label)
                        .font(.app(.footnote, weight: .medium))
                        .foregroundColor(Color.SubtitleText)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Pace"))
        .accessibilityValue(caption)
    }
}

private struct InsightsPaceLine: Shape {
    let values: [Double]
    let count: Int
    let top: Double

    func path(in rect: CGRect) -> Path {
        Path { path in
            for (index, value) in values.enumerated() {
                let point = CGPoint(x: rect.width * CGFloat(index) / CGFloat(max(count - 1, 1)), y: rect.height * CGFloat(1 - value / top))
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
    }
}

// MARK: - Days of the week

/// What each day of the week costs on average. The most expensive stands out until another is tapped.
private struct InsightsWeekdayLook: View {
    let weekdays: [InsightsPatterns.Weekday]
    let formatter: InsightsFormatter

    @State private var picked: Int?

    private let radius: CGFloat = 12

    var body: some View {
        let calendar = Calendar.current
        let most = weekdays.max { $0.average < $1.average }
        let top = max(most?.average ?? 0, 0.01) * 1.12
        let current = weekdays.first { $0.number == picked } ?? most

        VStack(spacing: 8) {
            InsightsLookHeading(title: "Days of the Week", caption: current.map { day in
                Text(verbatim: calendar.shortStandaloneWeekdaySymbols[day.number - 1] + " · ") + Text("avg ") + Text(verbatim: formatter.rounded(day.average))
            })

            HStack(spacing: 8) {
                ForEach(weekdays, id: \.number) { day in
                    let isOn = day.number == current?.number
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        picked = picked == day.number ? nil : day.number
                    } label: {
                        VStack(spacing: 8) {
                            GeometryReader { proxy in
                                ZStack(alignment: .bottom) {
                                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                                        .fill(Color.PrimaryText.opacity(0.07))

                                    if day.average > 0 {
                                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                                            .fill(Color.PrimaryText.opacity(isOn ? 1 : 0.4))
                                            .frame(height: max(8, proxy.size.height * CGFloat(day.average / top)))
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                            }

                            Text(verbatim: calendar.veryShortStandaloneWeekdaySymbols[day.number - 1])
                                .font(.app(.footnote, weight: isOn ? .semibold : .medium))
                                .foregroundColor(isOn ? Color.PrimaryText : Color.SubtitleText)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: calendar.standaloneWeekdaySymbols[day.number - 1]))
                    .accessibilityValue(Text("avg ") + Text(verbatim: formatter.string(day.average)))
                    .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
                }
            }
            .animation(.easeOut(duration: 0.2), value: picked)
        }
    }
}

// MARK: - Largest and most spent on

/// The largest expenses, and beside them the names most went to altogether, once one has come up more than once.
struct InsightsLargestCard: View {
    let title: LocalizedStringKey
    let largest: [Transaction]
    /// Empty when there's nothing more to them than the largest expenses.
    let places: [InsightsPlace]
    let formatter: InsightsFormatter
    let onSelect: (InsightsRoute) -> Void
    let onLargest: () -> Void

    @State private var picksPlaces = false

    private var showsPlaces: Bool { picksPlaces && !places.isEmpty }

    var body: some View {
        if showsPlaces {
            InsightsCard { content }
        } else {
            InsightsTappableCard(action: onLargest) { content }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if places.isEmpty {
                    InsightsCardTitle(title)
                } else {
                    HStack(spacing: 14) {
                        tab(title, places: false)
                        tab("Most spent on", places: true)
                    }
                    .minimumScaleFactor(0.8)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 10)

            if showsPlaces {
                ForEach(places) { place in
                    InsightsPlaceRow(place: place, formatter: formatter) { onSelect(.named(place.name)) }
                }
            } else {
                ForEach(largest, id: \.objectID) { transaction in
                    InsightsLogRow(transaction: transaction, dateFormat: "dMMM")
                }
                .padding(.horizontal, 6)
            }
        }
        .padding(.bottom, 10)
        #if DEBUG
        .onAppear {
            // `-insightsPlaces` picks Most spent on, for screenshots.
            if ProcessInfo.processInfo.arguments.contains("-insightsPlaces") { picksPlaces = true }
        }
        #endif
    }

    private func tab(_ title: LocalizedStringKey, places: Bool) -> some View {
        let isOn = showsPlaces == places

        return Button {
            guard !isOn else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.easeOut(duration: 0.2)) { picksPlaces = places }
        } label: {
            Text(title)
                .font(.app(.subheadline, weight: .semibold))
                .foregroundColor(isOn ? Color.PrimaryText : Color.SubtitleText)
                .lineLimit(1)
                // Easier to tap, without moving anything.
                .padding(.vertical, 10)
                .contentShape(Rectangle())
                .padding(.vertical, -10)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct InsightsPlaceRow: View {
    let place: InsightsPlace
    let formatter: InsightsFormatter
    let action: () -> Void

    private var slice: CategorySlice {
        let context = DataController.shared.container.viewContext
        guard let id = place.categoryID, let category = LogFilters.object(id, in: context, as: Category.self), !category.isGone else { return .uncategorised(income: false) }
        return .categorised(category)
    }

    var body: some View {
        let slice = slice

        Button(action: action) {
            InsightsIconRow {
                InsightsCategoryTile(slice: slice, side: $0)
            } title: {
                Text(verbatim: place.name)
            } subtitle: {
                // Its average, "5 × $42", or the category of something bought once.
                Text(verbatim: place.count > 1 ? "\(place.count.formatted()) × \(formatter.rounded(place.total / Double(place.count)))" : slice.name)
            } trailing: {
                InsightsAmountText(amount: place.total, formatter: formatter, font: .app(.body, weight: .medium))
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
