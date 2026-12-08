//
//  InsightsStyle.swift
//  dime
//

import Foundation
import SwiftUI

struct InsightsFormatter {
    let layout: CurrencyLayout
    let showCents: Bool

    static var current: InsightsFormatter {
        let formatter = BudgetFormatter.current
        return InsightsFormatter(layout: formatter.layout, showCents: formatter.showCents)
    }

    func number(_ amount: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let digits = showCents && amount < 10000 ? 2 : 0
        formatter.minimumFractionDigits = digits
        formatter.maximumFractionDigits = digits
        return formatter.string(from: NSNumber(value: amount)) ?? "0"
    }

    func string(_ amount: Double) -> String {
        layout.string(number(amount))
    }

    func rounded(_ amount: Double) -> String {
        layout.string(roundedNumber(amount))
    }

    /// The whole number, without the currency symbol.
    func roundedNumber(_ amount: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: amount.rounded())) ?? "0"
    }

    /// Short enough for a chart label. Compact notation and the currency-symbol position follow the locale.
    func compact(_ amount: Double) -> String {
        let magnitude = abs(amount)
        // Compact notation has no "plain" case, so smaller amounts skip it.
        let number = magnitude >= 1000
            ? magnitude.formatted(.number.notation(.compactName).precision(.fractionLength(magnitude < 10_000 ? 1 : 0)))
            : magnitude.formatted(.number.precision(.fractionLength(0)))
        return layout.string(number, sign: amount < 0 ? "-" : "")
    }

    /// A bar's amount: no currency symbol and three digits at most, "456", "1.23K", "12.3K" (the locale's own
    /// compact form; English writes a capital K).
    func bar(_ amount: Double) -> String {
        let magnitude = abs(amount).rounded()
        let number = magnitude >= 1000
            ? magnitude.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
            : magnitude.formatted(.number.precision(.fractionLength(0)))
        return (amount < 0 ? "-" : "") + number
    }
}

extension CurrencyLayout {
    /// An amount as one Text, with the sign and symbol in a quieter colour than the number: "$12", "12 €".
    func text(_ number: String, sign: String = "", symbolColour: Color = Color.SubtitleText, numberColour: Color = Color.PrimaryText) -> Text {
        Text(verbatim: sign + prefix).foregroundColor(symbolColour)
            + Text(verbatim: number).foregroundColor(numberColour)
            + Text(verbatim: suffix).foregroundColor(symbolColour)
    }
}

struct InsightsCardTitle: View {
    let title: Text

    init(_ title: LocalizedStringKey) {
        self.title = Text(title)
    }

    init(verbatim title: String) {
        self.title = Text(title)
    }

    var body: some View {
        title
            .font(.app(.subheadline, weight: .semibold))
            .foregroundColor(Color.SubtitleText)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }
}

struct InsightsAmountText: View {
    let amount: Double
    var sign: String = ""
    let formatter: InsightsFormatter
    let font: Font
    var colour: Color = .PrimaryText

    var body: some View {
        formatter.layout.text(formatter.number(amount), sign: sign, numberColour: colour)
            .font(font)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityLabel(sign + formatter.string(amount))
    }
}

// MARK: - Line chart

/// Net and Balance's line in Insights, and in the account widgets beside their figures.
struct InsightsLineChart: View {
    /// Points before the period, drawn faded: the second half of the last period, early in this one. Its last
    /// point is where this period starts.
    var lead: [Double] = []
    /// This period's short name, over the line where it starts after a lead: "Dec", "W49", "2026".
    var start: String?
    let values: [Double]
    let previous: [Double]
    let slots: Int
    /// Net keeps zero in view, with a dashed line at it; a balance far from zero would flatten against it.
    let includesZero: Bool
    /// Off in widgets: a widget is a still snapshot, drawn before `revealed` could flip.
    var animates = true
    /// Around the last point: the card's background, so the dot stands off the line.
    var ringColour: Color = .SettingsBackground

    @AppStorage("animated", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var animated: Bool = true
    @State private var revealed = false
    @State private var startWidth: CGFloat = 32
    @ScaledMetric(relativeTo: .caption2) private var startHeight: CGFloat = 18

    private let pad: CGFloat = 8
    private let inset: CGFloat = 7

    private var shown: Bool {
        revealed || !animated || !animates
    }

    private var hasLead: Bool {
        lead.count > 1
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let all: [Double] = lead + values + previous + (includesZero ? [0.0] : [])
            let rawHigh = all.max() ?? 0
            let rawLow = all.min() ?? 0
            // A balance's line spans at least a third of its size, so a small move isn't drawn as a cliff; a flat
            // line sits in the middle.
            let least = includesZero ? 0 : max(abs(rawHigh), abs(rawLow)) / 3
            let widen = max(least - (rawHigh - rawLow), rawHigh > rawLow ? 0 : 2) / 2
            let high = rawHigh + widen
            let low = rawLow - widen
            let offset = max(lead.count - 1, 0)
            let count = max(offset + max(slots, values.count, previous.count), 2)

            let x = { (index: Int) -> CGFloat in
                inset + CGFloat(index) / CGFloat(count - 1) * (size.width - inset * 2)
            }
            // The period's name takes the top, so the line keeps clear of it.
            let top = hasLead && start != nil ? startHeight + 6 : pad
            let y = { (value: Double) -> CGFloat in
                top + CGFloat((high - value) / (high - low)) * (size.height - top - pad)
            }
            let zeroY = min(max(y(0), 0), size.height)
            let showsZero = includesZero || (low < 0 && high > 0)
            // Red below zero, only where zero is drawn: a balance that's always below it isn't alarming. A line
            // lying on zero stays in the text colour.
            let redFrom: CGFloat = showsZero ? min(zeroY + 1.5, size.height) : size.height
            let line = polyline(values, from: offset, x: x, y: y)
            let lastValue = values.last ?? 0
            let lastPoint = CGPoint(x: x(offset + max(values.count - 1, 0)), y: y(lastValue))

            ZStack(alignment: .topLeading) {
                if showsZero {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: zeroY))
                        path.addLine(to: CGPoint(x: size.width, y: zeroY))
                    }
                    .stroke(Color.SubtitleText.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }

                if hasLead {
                    // Where this period starts, under its name.
                    Path { path in
                        path.move(to: CGPoint(x: x(offset), y: start == nil ? 0 : startHeight + 2))
                        path.addLine(to: CGPoint(x: x(offset), y: size.height))
                    }
                    .stroke(Color.SubtitleText.opacity(0.45), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [2, 3]))

                    // The lead runs on to where this period's line starts, if it doesn't end there already.
                    leadPath(offset: offset, x: x, y: y)
                        .stroke(Color.PrimaryText.opacity(0.22), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                    if let start {
                        Text(verbatim: start)
                            .font(.app(.caption2, weight: .semibold))
                            .foregroundColor(Color.SubtitleText)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 7)
                            .frame(height: startHeight)
                            .background(Color.PrimaryText.opacity(0.06), in: Capsule())
                            .background {
                                GeometryReader { proxy in
                                    Color.clear
                                        .onAppear { startWidth = proxy.size.width }
                                        .onChange(of: proxy.size.width) { startWidth = $0 }
                                }
                            }
                            .position(x: min(max(x(offset), startWidth / 2), size.width - startWidth / 2), y: startHeight / 2)
                    }
                }

                if previous.count > 1 {
                    polyline(previous, from: offset, x: x, y: y)
                        .stroke(Color.SubtitleText.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round, dash: [1, 4]))
                }

                if values.count > 1 {
                    // A soft fill down to zero, or to the bottom for a balance that doesn't show it.
                    Path { path in
                        path.addPath(line)
                        path.addLine(to: CGPoint(x: lastPoint.x, y: showsZero ? zeroY : size.height))
                        path.addLine(to: CGPoint(x: x(offset), y: showsZero ? zeroY : size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [Color.PrimaryText.opacity(0.12), Color.PrimaryText.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .mask(alignment: .top) {
                        Rectangle().frame(height: showsZero ? zeroY : size.height)
                    }
                    .opacity(shown ? 1 : 0)
                    .animation(animated ? .easeOut(duration: 0.4).delay(0.3) : nil, value: revealed)

                    ZStack {
                        line
                            .trim(from: 0, to: shown ? 1 : 0)
                            .stroke(Color.PrimaryText, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                            .mask(alignment: .top) {
                                Rectangle().frame(height: redFrom)
                            }

                        line
                            .trim(from: 0, to: shown ? 1 : 0)
                            .stroke(Color.AlertRed, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                            .mask(alignment: .bottom) {
                                Rectangle().frame(height: max(size.height - redFrom, 0))
                            }
                    }
                    .animation(animated ? .easeOut(duration: 0.6) : nil, value: revealed)
                }

                if !values.isEmpty {
                    Circle()
                        .fill(lastValue < -0.005 && showsZero ? Color.AlertRed : Color.PrimaryText)
                        .overlay(Circle().stroke(ringColour, lineWidth: 2.5))
                        .frame(width: 9, height: 9)
                        .position(lastPoint)
                        .opacity(shown ? 1 : 0)
                        .animation(animated ? .easeOut(duration: 0.2).delay(0.5) : nil, value: revealed)
                }
            }
        }
        // Waits a tick for the first layout to settle, as in InsightsBarChart.
        .onAppear {
            DispatchQueue.main.async {
                revealed = true
            }
        }
    }

    func leadPath(offset: Int, x: (Int) -> CGFloat, y: (Double) -> CGFloat) -> Path {
        var path = polyline(lead, from: 0, x: x, y: y)
        if let first = values.first, let last = lead.last, abs(first - last) >= 0.005 {
            path.addLine(to: CGPoint(x: x(offset), y: y(first)))
        }
        return path
    }

    func polyline(_ series: [Double], from start: Int, x: (Int) -> CGFloat, y: (Double) -> CGFloat) -> Path {
        Path { path in
            for (index, value) in series.enumerated() {
                let point = CGPoint(x: x(start + index), y: y(value))
                if index == 0 {
                    path.move(to: point)
                } else {
                    path.addLine(to: point)
                }
            }
        }
    }
}
