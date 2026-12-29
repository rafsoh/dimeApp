//
//  Charts.swift
//  DimeMac
//
//  The app has two bars and no others: a column for amounts over time, and a 12 pt meter for a share of a whole.
//  Both have 4 pt corners and stand on a track. Black (white in dark mode) is all spending; a category's colour is
//  that category; grey is earlier.
//

import SwiftUI

/// One column, standing on its track. The parent decides the width.
struct ColumnBar: View {
    /// Of the full height, 0 to 1.
    let share: Double
    let height: CGFloat
    var colour: Color = DM.ink
    var isFuture = false
    @Environment(\.dmOnCard) private var onCard

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DM.barRadius, style: .continuous)
        ZStack(alignment: .bottom) {
            shape.fill(isFuture ? DM.trackFuture : (onCard ? DM.trackOnCard : DM.track))
            if share > 0 {
                // Never so short that the corners swallow it.
                shape.fill(colour).frame(height: max(height * CGFloat(min(share, 1)), DM.barRadius * 2))
            }
        }
        .frame(height: height)
    }
}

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
            let total = max(segments.reduce(0) { $0 + $1.share }, 1)
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(segments.indices, id: \.self) { index in
                        let width = proxy.size.width * CGFloat(segments[index].share / total)
                        let gap: CGFloat = index < segments.count - 1 ? min(2, width / 2) : 0
                        Rectangle().fill(segments[index].colour)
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

struct ColumnChart: View {
    let buckets: [Bucket]
    let current: Int?
    var height: CGFloat = 210
    var spacing: CGFloat = 12
    var radius: CGFloat = DM.barRadius
    var average: Double?
    var averageLabel = ""
    var format: (Double) -> String = { String(format: "%.2f", $0) }

    @State private var hovered: Int?

    private var maximum: Double {
        max(buckets.map(\.value).max() ?? 0, average ?? 0, 0.01) * 1.08
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(buckets) { bucket in
                    column(bucket)
                }
            }
            .frame(height: height)
            .overlay(alignment: .topLeading) { averageLine }

            HStack(spacing: spacing) {
                ForEach(buckets) { bucket in
                    Text(bucket.label)
                        .font(.system(size: 11, weight: bucket.id == current ? .semibold : .regular))
                        .foregroundStyle(bucket.id == current ? DM.ink : DM.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func column(_ bucket: Bucket) -> some View {
        let barHeight = bucket.value > 0 ? max(CGFloat(bucket.value / maximum) * height, radius * 2) : 0
        let dims = hovered != nil && hovered != bucket.id
        return ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(DM.track)
            if barHeight > 0 {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(bucket.id == current ? DM.ink : DM.barPast)
                    .frame(height: barHeight)
                    .opacity(dims ? 0.45 : 1)
            }
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) {
            if hovered == bucket.id, bucket.value > 0 {
                Text("\(bucket.label) · \(format(bucket.value))")
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .dmCard(floats: true)
                    .offset(y: -barHeight - 8)
                    .zIndex(2)
            }
        }
        .contentShape(Rectangle())
        .onHover { inside in hovered = inside ? bucket.id : (hovered == bucket.id ? nil : hovered) }
        .accessibilityElement()
        .accessibilityLabel("\(bucket.label), \(format(bucket.value))")
    }

    @ViewBuilder private var averageLine: some View {
        if let average, average > 0 {
            let y = height - CGFloat(average / maximum) * height
            ZStack(alignment: .topTrailing) {
                Path { path in
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: 4000, y: 0))
                }
                .stroke(DM.tertiary, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .frame(height: 1)
                .clipped()
                Text(averageLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(DM.secondary)
                    .padding(.leading, 6)
                    .background(DM.background)
                    .offset(y: -18)
            }
            .offset(y: y)
            .allowsHitTesting(false)
        }
    }
}

/// Money in and out side by side for each period. `value` is in, `second` is out.
struct PairChart: View {
    let buckets: [Bucket]
    let current: Int?
    var height: CGFloat = 160
    var barWidth: CGFloat = 8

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
                        .font(.system(size: 11, weight: isCurrent ? .semibold : .regular))
                        .foregroundStyle(isCurrent ? DM.ink : DM.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement()
                .accessibilityLabel("\(bucket.label): in \(Int(bucket.value)), out \(Int(bucket.second))")
            }
        }
    }

    private func bar(_ value: Double, colour: Color) -> some View {
        RoundedRectangle(cornerRadius: DM.barRadius, style: .continuous)
            .fill(value > 0 ? colour : DM.track)
            .frame(width: barWidth, height: value > 0 ? max(CGFloat(value / maximum) * height, DM.barRadius * 2) : DM.barRadius * 2)
    }
}

struct Legend: View {
    let items: [(Color, String)]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(items.indices, id: \.self) { index in
                HStack(spacing: 6) {
                    Circle().fill(items[index].0).frame(width: 8, height: 8)
                    Text(items[index].1).font(.system(size: 12)).foregroundStyle(DM.secondary)
                }
            }
        }
    }
}

/// A panel with a label, a big number, a chart, and a footer, as on Insights and Accounts.
struct ChartPanel<Chart: View, Trailing: View>: View {
    let label: String
    let value: AnyView
    var footLeading = ""
    var footTrailing: AnyView = AnyView(EmptyView())
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var chart: Chart

    var body: some View {
        Panel {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.system(size: 12)).foregroundStyle(DM.secondary)
                    value
                }
                Spacer()
                trailing
            }
            chart.padding(.top, 16)
            HStack {
                Text(footLeading)
                Spacer()
                footTrailing
            }
            .font(.system(size: 12))
            .foregroundStyle(DM.secondary)
            .padding(.top, 14)
        }
    }
}
