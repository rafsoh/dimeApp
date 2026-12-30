//
//  InsightsPanels.swift
//  DimeMac
//
//  What sits beside Insights' chart and table in a wide window, and under them in a narrow one: spending against the
//  period before, a few facts, the days of the week, and where the money went by name. Also a year's daily heat map
//  and the small pieces the table draws in its rows. All about spending, whichever total is chosen.
//

import SwiftUI

struct InsightsPanels: View {
    let content: InsightsContent
    /// One column beside the table, or as many as fit under it.
    let isColumn: Bool
    @EnvironmentObject private var model: MacModel

    static let width: CGFloat = 300
    static let gap: CGFloat = 40

    var body: some View {
        if isColumn {
            VStack(alignment: .leading, spacing: 32) { panels }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: Self.gap, alignment: .top)], alignment: .leading, spacing: 32) { panels }
        }
    }

    @ViewBuilder private var panels: some View {
        let patterns = content.patterns
        if patterns.pace.count > 1, !patterns.previousPace.isEmpty { PacePanel(content: content) }
        facts
        if !content.calendar.upcoming.isEmpty { nextUp }
        if !patterns.weekdays.isEmpty { WeekdayPanel(weekdays: patterns.weekdays) }
        if !patterns.places.isEmpty { places }
    }

    private func money(_ amount: Double) -> String { MoneyText.string(amount, currencyCode: model.mainCurrency) }

    private var facts: some View {
        let patterns = content.patterns
        return InsightsPanel(title: "At a Glance") {
            VStack(spacing: 0) {
                if patterns.elapsedDays > 1 { Fact(title: "Average day", value: money(patterns.averageDay)) }
                if let typical = patterns.typical { Fact(title: "Typical expense", value: money(typical)) }
                if patterns.elapsedDays > 1, let biggest = patterns.biggest {
                    Fact(title: "Biggest day", note: biggest.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), value: money(biggest.total))
                }
                if patterns.elapsedDays > 1 {
                    Fact(title: "Days without spending", value: "\(patterns.quietDays.formatted()) / \(patterns.elapsedDays.formatted())")
                }
                if content.repeating > 0, content.figures.spent > 0 {
                    Fact(title: "Recurring", note: (content.repeating / content.figures.spent).formatted(.percent.precision(.fractionLength(0))), value: money(content.repeating))
                }
            }
        }
    }

    /// The next charge of what repeats, soonest first, whatever period is shown.
    private var nextUp: some View {
        InsightsPanel(title: "Next Up") {
            VStack(spacing: 0) {
                ForEach(content.calendar.upcoming.prefix(5)) { RecurringLine(payment: $0, note: $0.shortDue) }
            }
            .padding(.horizontal, -DM.rowInset)
        }
    }

    private var places: some View {
        InsightsPanel(title: "Most Spent On") {
            VStack(spacing: 0) {
                ForEach(content.patterns.places.prefix(6), id: \.name) { place in
                    PlaceLine(place: place, look: content.look(place.category))
                }
            }
        }
    }
}

private struct InsightsPanel<Content: View>: View {
    let title: LocalizedStringKey
    var caption: String?
    @ViewBuilder let content: Content

    var body: some View {
        // Rows have space of their own above their text. A caption and the chart under it have none, so they get more.
        VStack(alignment: .leading, spacing: caption == nil ? 8 : 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).dmText(.heading).foregroundStyle(DM.ink).accessibilityAddTraits(.isHeader)
                if let caption { Text(verbatim: caption).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1).truncationMode(.tail).help(caption) }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Fact: View {
    let title: LocalizedStringKey
    var note = ""
    let value: String
    @DMMetric private var height = DM.controlHeight

    var body: some View {
        HStack(spacing: 8) {
            Text(title).foregroundStyle(DM.secondary)
            Spacer(minLength: 0)
            Text(verbatim: note).foregroundStyle(DM.secondary)
            Text(verbatim: value).fontWeight(.medium).foregroundStyle(DM.ink).layoutPriority(1)
        }
        .dmText(.body)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(height: height)
        .accessibilityElement(children: .combine)
    }
}

/// A name and what it came to. Clicking searches the Log for it. An arrow says so under the pointer: a fill would stick
/// out past the heading and the other panels.
private struct PlaceLine: View {
    let place: InsightsPatterns.Place
    let look: InsightsContent.Look
    @EnvironmentObject private var model: MacModel
    @State private var isHovered = false
    @DMMetric private var height: CGFloat = 36

    var body: some View {
        Button { model.showInLog(named: place.name) } label: {
            HStack(spacing: 12) {
                if let emoji = look.emoji { EmojiTile(emoji: emoji, colour: look.hex) } else { SymbolTile(symbol: Uncategorised.symbol(income: false)) }
                HStack(spacing: 8) {
                    Text(verbatim: place.name).dmText(.body, .medium).foregroundStyle(DM.ink)
                    if place.count > 1 { Text(verbatim: "×\(place.count.formatted())").dmText(.body).foregroundStyle(DM.secondary).layoutPriority(1) }
                }
                .lineLimit(1)
                DimeIcon("chevron.right", size: 12).foregroundStyle(DM.secondary).opacity(isHovered ? 1 : 0).padding(.leading, -6)
                Spacer(minLength: 0)
                MoneyText(amount: place.total, currencyCode: model.mainCurrency, weight: .medium, style: .body).layoutPriority(1)
            }
            .frame(height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .help(place.name)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Show in Log")
        .clickProbe("insightsPlace")
    }
}

// MARK: - Pace

/// What had been spent by each day: this period in black, on to its forecast in dashes, and the usual one in grey, or
/// the one before until there are enough to say what's usual.
private struct PacePanel: View {
    let content: InsightsContent
    @EnvironmentObject private var model: MacModel
    @State private var hovered: Int?
    @Environment(\.layoutDirection) private var direction

    private let height: CGFloat = 120

    var body: some View {
        let patterns = content.patterns
        let (now, before) = (patterns.pace, base)
        let count = max(patterns.days.count, before.count)
        let top = max(now.last ?? 0, before.last ?? 0, content.forecast ?? 0, 0.01)
        InsightsPanel(title: "Pace", caption: hovered.map { caption(at: $0) } ?? summary) {
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { proxy in
                    let size = proxy.size
                    ZStack(alignment: .topLeading) {
                        Rectangle().fill(DM.line).frame(height: 1).frame(maxHeight: .infinity, alignment: .bottom)
                        PaceLine(values: before, count: count, top: top).stroke(DM.tertiary, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        if let forecast = content.forecast, let last = now.last, now.count < patterns.days.count {
                            Path { path in
                                path.move(to: CGPoint(x: x(now.count - 1, count, size), y: size.height * CGFloat(1 - last / top)))
                                path.addLine(to: CGPoint(x: x(patterns.days.count - 1, count, size), y: size.height * CGFloat(1 - forecast / top)))
                            }
                            .stroke(DM.secondary, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 5]))
                        }
                        PaceLine(values: now, count: count, top: top).stroke(DM.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        if let hovered {
                            Rectangle().fill(DM.tertiary).frame(width: 1, height: size.height).offset(x: x(hovered, count, size) - 0.5)
                            if before.indices.contains(hovered) { dot(DM.tertiary, hovered, before[hovered], count, top, size) }
                        }
                        let last = hovered ?? now.count - 1
                        if now.indices.contains(last) { dot(DM.ink, last, now[last], count, top, size) }
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case let .active(point) = phase {
                            let at = direction == .rightToLeft ? size.width - point.x : point.x
                            let index = min(max(Int((at / max(size.width, 1) * CGFloat(max(count - 1, 1))).rounded()), 0), count - 1)
                            if index != hovered { hovered = index }
                        } else {
                            hovered = nil
                        }
                    }
                }
                .frame(height: height)
                Legend(items: [(DM.ink, content.periodName), (DM.tertiary, isUsual ? String(localized: "Usual") : content.previousPeriodName)]).lineLimit(1)
                    .help(isUsual ? String(localized: "Usual is the middle of your recent periods: half were higher and half were lower.") : "")
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(summary)
        }
    }

    private var isUsual: Bool { !content.patterns.usualPace.isEmpty }
    private var base: [Double] { isUsual ? content.patterns.usualPace : content.patterns.previousPace }

    private func x(_ index: Int, _ count: Int, _ size: CGSize) -> CGFloat { size.width * CGFloat(index) / CGFloat(max(count - 1, 1)) }

    private func dot(_ colour: Color, _ index: Int, _ value: Double, _ count: Int, _ top: Double, _ size: CGSize) -> some View {
        Circle().fill(colour).frame(width: 8, height: 8)
            .overlay(Circle().strokeBorder(DM.background, lineWidth: 2).padding(-2))
            .offset(x: x(index, count, size) - 4, y: size.height * CGFloat(1 - value / top) - 4)
    }

    private var summary: String {
        if let usual = content.patterns.usualSoFar {
            let change = content.figures.spent - usual
            return MoneyText.string(change, currencyCode: model.mainCurrency, sign: abs(change) < 0.5 ? .none : .signed, showCents: false)
                + " " + String(localized: "vs usual")
        }
        let change = content.figures.spent - (content.figures.previousSpent ?? 0)
        guard abs(change) >= 0.5 else { return String(localized: "Same as \(content.comparisonName)") }
        return MoneyText.string(change, currencyCode: model.mainCurrency, sign: .signed, showCents: false) + " " + content.changeTitle
    }

    /// "Dec 12: $900 · $870".
    private func caption(at index: Int) -> String {
        let patterns = content.patterns
        var amounts = [patterns.pace, base].compactMap { values in
            values.indices.contains(index) ? MoneyText.string(values[index], currencyCode: model.mainCurrency, showCents: false) : nil
        }
        if let forecast = content.forecast, index == patterns.days.count - 1, index >= patterns.pace.count {
            amounts.insert("~" + MoneyText.string(forecast, currencyCode: model.mainCurrency, showCents: false), at: 0)
        }
        let day = patterns.days.indices.contains(index) ? patterns.days[index].date.formatted(.dateTime.month(.abbreviated).day()) + ": " : ""
        return day + amounts.joined(separator: " · ")
    }
}

private struct PaceLine: Shape {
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

private struct WeekdayPanel: View {
    let weekdays: [InsightsPatterns.Weekday]
    @EnvironmentObject private var model: MacModel
    @State private var hovered: Int?

    private let height: CGFloat = 72

    var body: some View {
        let most = weekdays.max { $0.average < $1.average }
        let top = max(most?.average ?? 0, 0.01)
        InsightsPanel(title: "Days of the Week", caption: caption(most)) {
            HStack(spacing: 8) {
                ForEach(weekdays, id: \.number) { day in
                    let isOn = hovered.map { $0 == day.number } ?? (day.number == most?.number)
                    Button { model.showInLog(weekday: day.number) } label: {
                        VStack(spacing: 8) {
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: DM.barRadius, style: .continuous).fill(DM.track)
                                if day.average > 0 {
                                    RoundedRectangle(cornerRadius: DM.barRadius, style: .continuous).fill(isOn ? DM.ink : DM.barPast)
                                        .frame(height: max(height * CGFloat(day.average / top), DM.barRadius * 2))
                                }
                            }
                            .frame(height: height)
                            Text(verbatim: model.calendar.shortStandaloneWeekdaySymbols[day.number - 1])
                                .dmText(.axis, isOn ? .bold : .medium).foregroundStyle(isOn ? DM.ink : DM.secondary).lineLimit(1).fixedSize()
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .onHover { hovered = $0 ? day.number : (hovered == day.number ? nil : hovered) }
                    .accessibilityElement()
                    .accessibilityLabel(model.calendar.standaloneWeekdaySymbols[day.number - 1])
                    .accessibilityValue(money(day.average))
                    .accessibilityHint("Show in Log")
                    .clickProbe("insightsWeekday")
                }
            }
            .animation(DMMotion.hover, value: hovered)
        }
    }

    private func money(_ amount: Double) -> String { MoneyText.string(amount, currencyCode: model.mainCurrency, showCents: false) }

    private func caption(_ most: InsightsPatterns.Weekday?) -> String? {
        if let hovered, let day = weekdays.first(where: { $0.number == hovered }) {
            return name(day) + ": " + money(day.average)
        }
        return most.flatMap { $0.average > 0 ? String(localized: "\(name($0)) costs the most, \(money($0.average)) on average") : nil }
    }

    private func name(_ day: InsightsPatterns.Weekday) -> String { model.calendar.standaloneWeekdaySymbols[day.number - 1] }
}

// MARK: - A year, day by day

/// A square a day, a column a week. The darker, the more was spent. Clicking a day shows it in the Log.
struct YearHeatMap: View {
    let patterns: InsightsPatterns
    @EnvironmentObject private var model: MacModel
    @State private var hovered: Int?
    @Environment(\.layoutDirection) private var direction

    private static let labels: CGFloat = 36
    private static let gap: CGFloat = 3
    private static let opacities = [0, 0.2, 0.42, 0.68, 1]

    var body: some View {
        let shades = patterns.shades
        let lead = leadingDays
        let weeks = max((patterns.days.count + lead + 6) / 7, 1)
        InsightsPanel(title: "Every Day", caption: hovered.map { caption(at: $0) } ?? quiet) {
            GeometryReader { proxy in
                let side = Self.side(proxy.size.width, weeks)
                let pitch = side + Self.gap
                ZStack(alignment: .topLeading) {
                    Canvas { context, _ in
                        for (index, day) in patterns.days.enumerated() {
                            let slot = index + lead
                            let rect = CGRect(x: CGFloat(slot / 7) * pitch, y: CGFloat(slot % 7) * pitch, width: side, height: side)
                            let path = Path(roundedRect: rect, cornerRadius: min(4, side / 3), style: .continuous)
                            let shade = InsightsPatterns.shade(day.total, shades)
                            let colour = day.isFuture ? DM.trackFuture : (shade == 0 ? DM.track : DM.ink.opacity(Self.opacities[shade]))
                            context.fill(path, with: .color(colour))
                            if index == hovered { context.stroke(path, with: .color(DM.ink), lineWidth: 2) }
                        }
                    }
                    ForEach(months, id: \.index) { month in
                        Text(verbatim: month.name).dmText(.axis).foregroundStyle(DM.secondary).fixedSize()
                            .offset(x: CGFloat((month.index + lead) / 7) * pitch, y: 7 * pitch + 5)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case let .active(point) = phase {
                        let x = direction == .rightToLeft ? proxy.size.width - point.x : point.x
                        let row = Int(point.y / pitch)
                        let index = Int(x / pitch) * 7 + row - lead
                        let next = row < 7 && patterns.days.indices.contains(index) && !patterns.days[index].isFuture ? index : nil
                        if next != hovered { hovered = next }
                    } else {
                        hovered = nil
                    }
                }
                .onTapGesture { if let hovered { model.showInLog(day: patterns.days[hovered].date) } }
            }
            // Square cells: as tall as seven of them at this width, with the months' names under.
            .aspectRatio(CGFloat(weeks) / 7, contentMode: .fit)
            .padding(.bottom, 20)
            .padding(.leading, Self.labels)
            .overlay(alignment: .leading) { weekdayNames }
            .accessibilityElement()
            .accessibilityLabel("Every Day")
            .accessibilityValue(quiet)
        }
        .clickProbe("insightsYear")
    }

    private var quiet: String {
        String(localized: "Days without spending") + ": \(patterns.quietDays.formatted()) / \(patterns.elapsedDays.formatted())"
    }

    private static func side(_ width: CGFloat, _ weeks: Int) -> CGFloat { max(2, width / CGFloat(weeks) - gap) }

    /// Squares left out before the first day, so every row is one day of the week.
    private var leadingDays: Int {
        guard let first = patterns.days.first else { return 0 }
        return (model.calendar.component(.weekday, from: first.date) - model.calendar.firstWeekday + 7) % 7
    }

    /// Every other one: they're closer together than text can be.
    private var weekdayNames: some View {
        VStack(spacing: 0) {
            ForEach(0 ..< 7, id: \.self) { row in
                let number = (model.calendar.firstWeekday - 1 + row) % 7
                Text(verbatim: row % 2 == 1 ? model.calendar.shortStandaloneWeekdaySymbols[number] : " ").dmText(.axis).foregroundStyle(DM.secondary)
                    .lineLimit(1)
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(width: Self.labels, alignment: .leading)
        .padding(.bottom, 20)
    }

    private var months: [(index: Int, name: String)] {
        patterns.days.indices.filter { model.calendar.component(.day, from: patterns.days[$0].date) == 1 }
            .map { ($0, patterns.days[$0].date.formatted(.dateTime.month(.abbreviated))) }
    }

    private func caption(at index: Int) -> String {
        let day = patterns.days[index]
        return day.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) + ": " + MoneyText.string(day.total, currencyCode: model.mainCurrency)
    }
}

// MARK: - In the table

/// A row's last few periods, this one in full colour.
struct TrendBars: View {
    let values: [Double]
    let colour: Color

    var body: some View {
        let top = max(values.max() ?? 0, 0.01)
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(values.indices, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(values[index] > 0 ? colour.opacity(index == values.count - 1 ? 1 : 0.4) : DM.track)
                    .frame(width: 8, height: max(CGFloat(values[index] / top) * 20, 3))
            }
        }
        .frame(height: 20, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

/// A row's months of a year, tinted by how each compares with the row's largest.
struct MonthCells: View {
    let values: [Double]
    let colour: Color
    let currencyCode: String

    var body: some View {
        let top = max(values.max() ?? 0, 0.01)
        HStack(spacing: 4) {
            ForEach(values.indices, id: \.self) { index in
                let value = values[index]
                Text(verbatim: value > 0 ? MoneyText.short(value.rounded(), currencyCode: currencyCode) : " ")
                    .dmText(.detail).foregroundStyle(DM.ink).lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28, alignment: .trailing)
                    .background(value > 0 ? colour.opacity(0.08 + 0.34 * value / top) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
    }
}

/// What the ticked categories come to, over the bottom of the page.
struct InsightsTickBar: View {
    let count: Int
    let total: Double
    let note: String
    let onShowInLog: () -> Void
    let onClear: () -> Void
    @EnvironmentObject private var model: MacModel

    var body: some View {
        HStack(spacing: 8) {
            IconButton(symbol: "xmark", help: String(localized: "Deselect (Esc)"), action: onClear)
            Text("\(count) selected").dmText(.body, .medium).fixedSize()
            MoneyText(amount: total, currencyCode: model.mainCurrency, weight: .medium, style: .body)
            Text(verbatim: note).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1).padding(.trailing, 8)
            Button("Show in Log", action: onShowInLog).buttonStyle(SecondaryButtonStyle()).fixedSize().clickProbe("insightsTickedLog")
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
        .dmCard(floats: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selection")
    }
}

// MARK: - To the Log

extension MacModel {
    /// Everything called this in the period.
    func showInLog(named name: String) {
        openLog(insightsFilters)
        search = name
        searchesPeriod = true
    }

    func showInLog(weekday: Int) {
        var filters = insightsFilters
        filters.weekdays = [weekday]
        openLog(filters)
    }

    func showInLog(categories: Set<CategoryFilter>) {
        var filters = insightsFilters
        filters.categories = categories
        openLog(filters)
    }

    /// One day, whatever period Insights has.
    func showInLog(day: Date) {
        openLog(insightsFilters)
        show(DayRange(day, day, calendar: calendar))
    }

    private func openLog(_ filters: Filters) {
        search = ""
        leaveViewForLog()
        logFilters = filters
        select(nil)
        page = .log
    }
}
