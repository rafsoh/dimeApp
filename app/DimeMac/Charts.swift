//
//  Charts.swift
//  DimeMac
//
//  The app has two bars and no others: a column for amounts over time, and a 12 pt meter for a share of a whole.
//  Both have 4 pt corners and stand on a track. Black (white in dark mode) is all spending; a category's colour is
//  that category; grey is earlier.
//

import SwiftUI

/// A share of a whole: a budget, a goal, a category's part of spending. Its row says the same in words, so
/// VoiceOver skips it.
struct Meter: View {
    struct Segment {
        let share: Double
        let colour: Color
    }

    let segments: [Segment]
    /// Where even spending would be by today, 0 to 1. Drawn as a line, taller than the bar so it can't pass for
    /// part of it; whoever shows one also says what it means, in a label or on hover.
    var pace: Double?
    @Environment(\.dmOnCard) private var onCard

    static let height: CGFloat = 12
    static let paceHeight: CGFloat = 20

    init(share: Double, colour: Color = DM.ink, pace: Double? = nil) {
        self.init(segments: [Segment(share: share, colour: colour)], pace: pace)
    }

    init(segments: [Segment], pace: Double? = nil) {
        self.segments = segments.filter { $0.share > 0 }
        self.pace = pace
    }

    var body: some View {
        GeometryReader { proxy in
            // Over the whole, the parts share the full width in proportion.
            let sum = segments.reduce(0) { $0 + $1.share }
            let filled = proxy.size.width * CGFloat(min(sum, 1))
            // Parts too small to see are left out, so they don't add up to a gap at the end.
            let visible = segments.count > 1 ? segments.filter { filled * CGFloat($0.share / sum) >= 1 } : segments
            let total = max(visible.reduce(0) { $0 + $1.share }, .leastNonzeroMagnitude)
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(visible.indices, id: \.self) { index in
                        let width = filled * CGFloat(visible[index].share / total)
                        let gap: CGFloat = index < visible.count - 1 ? min(2, width / 2) : 0
                        Rectangle().fill(visible[index].colour)
                            .frame(width: max(width - gap, 1))
                            .padding(.trailing, gap)
                    }
                    Spacer(minLength: 0)
                }
                .frame(width: proxy.size.width, height: Meter.height, alignment: .leading)
                .background(onCard ? DM.trackOnCard : DM.track)
                .clipShape(RoundedRectangle(cornerRadius: DM.barRadius, style: .continuous))
                if let pace {
                    let x = (proxy.size.width - 2) * CGFloat(min(max(pace, 0), 1))
                    RoundedRectangle(cornerRadius: 1).fill(DM.ink)
                        .frame(width: 2, height: Meter.paceHeight)
                        .padding(.horizontal, 2)
                        .background(onCard ? DM.card : DM.background)
                        // Padding rather than an offset, so it mirrors in right-to-left languages.
                        .padding(.leading, max(x - 2, 0))
                        .fixedSize()
                }
            }
            .frame(width: proxy.size.width, height: Meter.height, alignment: .leading)
        }
        .frame(height: Meter.height)
        .accessibilityHidden(true)
    }
}

/// Amounts over a period: a column a day (or month) on full-height tracks, round amounts down the right, and the
/// average as a dashed line. Hovering says what a column is made of; clicking goes to it. New amounts are drawn at once:
/// whoever shows the chart says which changes its bars move for.
struct PeriodChart: View {
    struct Item: Equatable {
        let value: Double
        /// The part of `value` in the category that's open below, drawn in its colour over the rest.
        var highlight: Double?
        /// The parts of `value` in several picked categories, drawn on top of each other from the bottom.
        var stack: [Double] = []
        var isFuture = false
        var isCurrent = false
        /// Under the column, when there's room for one there.
        let label: String?
        let spokenLabel: String
    }

    let items: [Item]
    var height: CGFloat = 190
    var average: Double?
    var colour: Color = DM.ink
    var pastColour: Color = DM.barPast
    var highlightColour: Color = DM.ink
    var stackColours: [Color] = []
    let currencyCode: String
    /// Said over the empty tracks when there's nothing in the whole period.
    var emptyText = ""
    let onSelect: (Int) -> Void
    let detail: (Int) -> ChartDetail

    @State private var hovered: Int?
    @Environment(\.layoutDirection) private var direction

    private static let axisWidth: CGFloat = 64
    private static let detailWidth: CGFloat = 200

    private var isEmpty: Bool { !items.contains { $0.value != 0 } }

    /// Top and bottom of the chart, and where its lines are.
    private var scale: (top: Double, bottom: Double, ticks: [Double]) {
        // An open category is on the scale of everything, so its share of each day shows.
        let values = items.map(\.value)
        let highest = max(values.max() ?? 0, average ?? 0, 0)
        let lowest = min(values.min() ?? 0, 0)
        let step = ChartScale.ticks(upTo: max(highest, -lowest))[0]
        let up = (highest / step - 0.000_001).rounded(.up)
        let down = (-lowest / step - 0.000_001).rounded(.up)
        let top = max(up, down > 0 ? 0 : 1)
        let lines = Array(stride(from: -max(down, 0), through: top, by: 1))
        return (top * step, -max(down, 0) * step, lines.map { $0 * step })
    }

    var body: some View {
        let scale = self.scale
        HStack(alignment: .top, spacing: 0) {
            GeometryReader { proxy in
                let count = CGFloat(max(items.count, 1))
                let width = max(2, min(items.count > 12 ? 22 : 44, (proxy.size.width / count - 3).rounded(.down)))
                VStack(spacing: 8) {
                    row(width: width) { index in column(items[index], isDimmed: hovered != nil && hovered != index, isHovered: hovered == index, scale: scale) }
                        .frame(height: height)
                        .overlay(alignment: .topLeading) { lines(scale) }
                        .overlay { pointerArea(width: proxy.size.width, bar: width) }
                        .overlay(alignment: .topLeading) { tooltip(width: proxy.size.width, bar: width) }
                        .overlay { if isEmpty, !emptyText.isEmpty { EmptyChartLabel(text: emptyText) } }
                    row(width: width) { index in
                        Text(verbatim: items[index].label ?? "")
                            .dmText(.axis, items[index].isCurrent ? .bold : .medium)
                            .foregroundStyle(items[index].isCurrent || hovered == index ? DM.ink : DM.secondary)
                            .fixedSize()
                            .frame(width: width)
                    }
                    .accessibilityHidden(true)
                }
            }
            .zIndex(1)
            axis(scale).padding(.leading, 6).frame(width: Self.axisWidth, height: height)
        }
        .frame(height: height + 8 + 16)
    }

    /// Spread from edge to edge: the first column starts at the page's margin.
    private func row<Content: View>(width: CGFloat, @ViewBuilder content: @escaping (Int) -> Content) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(items.indices, id: \.self) { index in
                content(index).frame(width: width)
                if index < items.count - 1 { Spacer(minLength: 0) }
            }
        }
    }

    private func y(_ value: Double, _ scale: (top: Double, bottom: Double, ticks: [Double])) -> CGFloat {
        height * CGFloat((scale.top - value) / max(scale.top - scale.bottom, 0.000_001))
    }

    private func column(_ item: Item, isDimmed: Bool, isHovered: Bool, scale: (top: Double, bottom: Double, ticks: [Double])) -> some View {
        let shape = RoundedRectangle(cornerRadius: DM.barRadius, style: .continuous)
        let zero = y(0, scale)
        return ZStack(alignment: .top) {
            shape.fill(item.isFuture ? DM.trackFuture : DM.track)
            // There even at nothing, so it grows and shrinks with the scale instead of fading in and out.
            bar(item.value, zero: zero, scale: scale,
                colour: item.highlight != nil || !item.stack.isEmpty ? DM.tertiary.opacity(0.45) : (isHovered || (item.isCurrent && !isDimmed) ? colour : pastColour))
            if let highlight = item.highlight, highlight > 0 {
                bar(highlight, zero: zero, scale: scale, colour: highlightColour.opacity(isDimmed ? 0.6 : 1))
            }
            if item.stack.contains(where: { $0 > 0 }) { stack(item.stack, zero: zero, scale: scale).opacity(isDimmed ? 0.6 : 1) }
        }
        .frame(height: height, alignment: .top)
        .animation(DMMotion.hover, value: isHovered)
        .accessibilityElement()
        .accessibilityLabel(item.spokenLabel)
        .accessibilityValue(MoneyText.string(item.highlight ?? (item.stack.isEmpty ? item.value : item.stack.reduce(0, +)), currencyCode: currencyCode, sign: item.value < 0 ? .expense : .none))
        .accessibilityHidden(item.isFuture)
    }

    private func bar(_ value: Double, zero: CGFloat, scale: (top: Double, bottom: Double, ticks: [Double]), colour: Color) -> some View {
        // Never so short that the corners swallow it.
        let length = value == 0 ? 0 : max(abs(y(value, scale) - zero), min(DM.barRadius * 2, height))
        return RoundedRectangle(cornerRadius: DM.barRadius, style: .continuous)
            .fill(colour)
            .frame(height: length)
            .padding(.top, max(0, min(value > 0 ? zero - length : zero, height - length)))
    }

    /// The first part at the bottom, with a gap between parts.
    private func stack(_ values: [Double], zero: CGFloat, scale: (top: Double, bottom: Double, ticks: [Double])) -> some View {
        let sum = values.reduce(0, +)
        let length = max(zero - y(sum, scale), min(DM.barRadius * 2, height))
        let shown = values.indices.filter { values[$0] > 0 }
        return VStack(spacing: 0) {
            ForEach(shown.reversed(), id: \.self) { index in
                let part = length * CGFloat(values[index] / sum)
                let gap: CGFloat = index == shown.first ? 0 : min(2, part / 2)
                Rectangle().fill(stackColours.indices.contains(index) ? stackColours[index] : DM.ink)
                    .frame(height: max(part - gap, 0))
                    .padding(.bottom, gap)
            }
        }
        .frame(height: length)
        // The gaps show the track, not the rest of the column behind.
        .background(DM.track)
        .clipShape(RoundedRectangle(cornerRadius: DM.barRadius, style: .continuous))
        .padding(.top, max(0, zero - length))
    }

    @ViewBuilder private func lines(_ scale: (top: Double, bottom: Double, ticks: [Double])) -> some View {
        ZStack(alignment: .top) {
            if scale.bottom < 0 {
                Rectangle().fill(DM.secondary).frame(height: 1).padding(.top, y(0, scale))
            }
            if let average, average > 0 {
                Line().stroke(DM.tertiary, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])).frame(height: 1.5).padding(.top, y(average, scale))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }

    private func axis(_ scale: (top: Double, bottom: Double, ticks: [Double])) -> some View {
        // An empty chart has no scale to speak of.
        let hasValues = !isEmpty
        let averageY = average.flatMap { $0 > 0 ? y($0, scale) : nil }
        return ZStack(alignment: .topTrailing) {
            Color.clear
            ForEach(scale.ticks, id: \.self) { tick in
                let at = y(tick, scale)
                let isClear = averageY.map { abs($0 - at) > 16 } ?? true
                if isClear, hasValues, tick != 0 || scale.bottom < 0 {
                    axisLabel(MoneyText.short(tick, currencyCode: currencyCode), at: at).foregroundStyle(DM.secondary)
                }
            }
            if let average, let averageY {
                axisLabel(String(localized: "avg \(MoneyText.short(average, currencyCode: currencyCode))"), at: averageY).foregroundStyle(DM.ink)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(average.map { String(localized: "Average \(MoneyText.string($0, currencyCode: currencyCode))") } ?? "")
        .accessibilityHidden(average == nil)
    }

    private func axisLabel(_ text: String, at y: CGFloat) -> some View {
        Text(text).dmText(.axis).lineLimit(1).minimumScaleFactor(0.7).padding(.top, min(max(0, y - 7), height - 14))
    }

    // MARK: Pointer

    private func pointerArea(width: CGFloat, bar: CGFloat) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let next = index(at: point, width: width, bar: bar)
                    if next != hovered { hovered = next }
                case .ended:
                    hovered = nil
                }
            }
            // From where the click is: the pointer may not have moved since the chart appeared under it.
            .onTapGesture { point in
                if let index = index(at: point, width: width, bar: bar) { onSelect(index) }
            }
            .accessibilityHidden(true)
    }

    /// The column at a point, if it can be picked.
    private func index(at point: CGPoint, width: CGFloat, bar: CGFloat) -> Int? {
        let x = direction == .rightToLeft ? width - point.x : point.x
        let pitch = (width - bar) / CGFloat(max(items.count - 1, 1))
        let index = Int(((x - bar / 2) / max(pitch, 1)).rounded())
        return !isEmpty && items.indices.contains(index) && !items[index].isFuture ? index : nil
    }

    @ViewBuilder private func tooltip(width: CGFloat, bar: CGFloat) -> some View {
        if let hovered, items.indices.contains(hovered) {
            let x = CGFloat(hovered) * (width - bar) / CGFloat(max(items.count - 1, 1))
            let after = x + bar + 8
            let fits = after + Self.detailWidth <= width + Self.axisWidth
            ChartDetailCard(detail: detail(hovered))
                .frame(width: Self.detailWidth)
                .padding(.leading, fits ? after : max(0, x - 8 - Self.detailWidth))
                .fixedSize()
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }
}

/// What a chart's tooltip says: a name and an amount, and a few lines that make it up.
struct ChartDetail {
    let title: String
    let value: String
    var lines: [(name: String, value: String)] = []
}

private struct ChartDetailCard: View {
    let detail: ChartDetail

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(verbatim: detail.title)
                Spacer(minLength: 0)
                Text(verbatim: detail.value).layoutPriority(1)
            }
            .dmText(.body, .semibold)
            ForEach(detail.lines.indices, id: \.self) { index in
                HStack(spacing: 8) {
                    Text(verbatim: detail.lines[index].name)
                    Spacer(minLength: 0)
                    Text(verbatim: detail.lines[index].value).layoutPriority(1)
                }
                .dmText(.detail)
                .foregroundStyle(DM.secondary)
            }
        }
        .lineLimit(1)
        .foregroundStyle(DM.ink)
        .padding(12)
        .dmCard(floats: true)
    }
}

/// Says a chart has nothing to show, over its empty tracks, as on the iPhone.
struct EmptyChartLabel: View {
    let text: String
    @Environment(\.dmOnCard) private var onCard

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DM.radius, style: .continuous)
        Text(verbatim: text).dmText(.body, .medium).foregroundStyle(DM.secondary).lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(onCard ? DM.card : DM.background, in: shape)
            .overlay(shape.strokeBorder(DM.line, lineWidth: 1))
            .allowsHitTesting(false)
    }
}

/// Money in and out side by side for each period, on full-height tracks. `value` is in, `second` is out.
struct PairChart: View {
    let buckets: [Bucket]
    let current: Int?
    /// What was left at the end of each, under its name. Empty for none.
    var balances: [Double] = []
    var height: CGFloat = 160
    var barWidth: CGFloat = 8
    /// Said over the empty tracks when nothing moved in any of the periods.
    var emptyText = ""
    /// For the balances, which have less room.
    var shortFormat: (Double) -> String = { $0.formatted() }
    let format: (Double) -> String
    @Environment(\.dmOnCard) private var onCard

    private var isEmpty: Bool { !buckets.contains { $0.value > 0 || $0.second > 0 } }

    private var maximum: Double {
        max(buckets.map { max($0.value, $0.second) }.max() ?? 0, 0.01) * 1.05
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(buckets) { bucket in
                let isCurrent = bucket.id == current
                VStack(spacing: 8) {
                    HStack(alignment: .bottom, spacing: 3) {
                        bar(bucket.value, colour: isCurrent ? DM.income : DM.incomePast)
                        bar(bucket.second, colour: isCurrent ? DM.ink : DM.barPast)
                    }
                    .frame(height: height, alignment: .bottom)
                    Text(bucket.label)
                        .dmText(.axis, isCurrent ? .semibold : .regular)
                        .foregroundStyle(isCurrent ? DM.ink : DM.secondary)
                        .lineLimit(1)
                    if balances.indices.contains(bucket.id) {
                        Text(verbatim: shortFormat(balances[bucket.id]))
                            .dmText(.axis, isCurrent ? .semibold : .regular)
                            .foregroundStyle(isCurrent ? DM.ink : DM.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .padding(.top, -4)
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement()
                .accessibilityLabel(bucket.label)
                .accessibilityValue(Text("In \(format(bucket.value)), out \(format(bucket.second))") + balanceText(bucket.id, before: ", "))
                .help(Text("\(bucket.label): in \(format(bucket.value)), out \(format(bucket.second))") + balanceText(bucket.id, before: "\n"))
            }
        }
        .overlay(alignment: .top) {
            if isEmpty, !emptyText.isEmpty { EmptyChartLabel(text: emptyText).frame(height: height) }
        }
    }

    private func balanceText(_ index: Int, before separator: String) -> Text {
        guard balances.indices.contains(index) else { return Text(verbatim: "") }
        return Text(verbatim: separator) + Text("Balance") + Text(verbatim: " " + shortFormat(balances[index]))
    }

    private func bar(_ value: Double, colour: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: DM.barRadius, style: .continuous)
        return ZStack(alignment: .bottom) {
            shape.fill(onCard ? DM.trackOnCard : DM.track)
            if value > 0 { shape.fill(colour).frame(height: max(CGFloat(value / maximum) * height, DM.barRadius * 2)) }
        }
        .frame(width: barWidth, height: height)
    }
}

struct Legend: View {
    let items: [(Color, String)]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(items.indices, id: \.self) { index in
                HStack(spacing: 6) {
                    Circle().fill(items[index].0).frame(width: 8, height: 8)
                    Text(items[index].1).dmText(.detail).foregroundStyle(DM.secondary)
                }
            }
        }
    }
}
