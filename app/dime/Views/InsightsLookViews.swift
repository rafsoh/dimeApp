//
//  InsightsLookViews.swift
//  dime
//
//  Insights' chart as a few looks at the same spending, swiped through in the same card: its bars, how it builds up,
//  and the days of the week.
//

import SwiftUI

struct InsightsChartPager<Chart: View>: View {
    enum Look: Hashable { case bars, pace, weekdays }

    /// Nil for income and transfers, which only have bars.
    let looks: InsightsLooks?
    let period: InsightsPeriod
    let formatter: InsightsFormatter
    @ViewBuilder let chart: Chart

    @State private var look = Look.bars

    private let margin: CGFloat = 16

    private var shown: [Look] {
        guard let looks else { return [.bars] }
        return [.bars] + (looks.showsPace ? [.pace] : []) + (looks.showsWeekdays ? [.weekdays] : [])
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
                // `-insightsLook pace|weekdays` swipes to that look, for screenshots.
                let arguments = ProcessInfo.processInfo.arguments
                if let index = arguments.firstIndex(of: "-insightsLook"), index + 1 < arguments.count {
                    look = arguments[index + 1] == "pace" ? .pace : .weekdays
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
