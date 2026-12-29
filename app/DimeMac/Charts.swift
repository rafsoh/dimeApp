//
//  Charts.swift
//  DimeMac
//
//  The two chart shapes, as in the approved design: wide rounded columns on light tracks, and rounded in/out
//  pairs. The current period is black (white in dark mode); earlier ones are grey.
//

import SwiftUI

struct ColumnChart: View {
    let buckets: [Bucket]
    let current: Int?
    var height: CGFloat = 210
    var spacing: CGFloat = 12
    var radius: CGFloat = 10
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
                    .background(DM.control, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .shadow(color: .black.opacity(0.15), radius: 4, y: 1)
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
        Capsule()
            .fill(value > 0 ? colour : DM.track)
            .frame(width: barWidth, height: value > 0 ? max(CGFloat(value / maximum) * height, barWidth) : barWidth)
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
