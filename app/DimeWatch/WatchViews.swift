import SwiftUI

struct PrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(.white, in: Capsule())
            .opacity(configuration.isPressed ? 0.65 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

private extension WatchSummary {
    func money(_ value: Double) -> String {
        value.formatted(.currency(code: currency).precision(.fractionLength(value.rounded() == value ? 0 : digits)))
    }

    func category(_ id: UUID?) -> String {
        guard let item = categories.first(where: { $0.id == id }) else { return "No Category" }
        return "\(item.emoji)  \(item.name)"
    }
}

struct TodayView: View {
    let summary: WatchSummary
    let add: () -> Void

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
    }

    private var content: some View {
        VStack(spacing: 6) {
            if let budget = summary.budget {
                BudgetArc(summary: summary, budget: budget)
                Text("\(summary.money(summary.spent)) spent today")
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1).minimumScaleFactor(0.65)
            } else {
                Text("Spent today").foregroundStyle(.secondary)
                Text(summary.money(summary.spent))
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.45)
                if summary.spent > 0 {
                    SpendingBar(segments: summary.segments)
                }
                Text(summary.count == 1 ? "1 expense" : "\(summary.count) expenses")
                    .foregroundStyle(.secondary).font(.footnote)
            }
            if summary.missingRates {
                Text("Missing rates · Partial totals").font(.caption2).foregroundStyle(.orange)
            } else if summary.approximate {
                Text("Estimated totals").font(.caption2).foregroundStyle(.secondary)
            }
            Button(action: add) { Label("Expense", systemImage: "plus") }
                .buttonStyle(PrimaryButton())
        }
        .padding(.horizontal, 4)
    }
}

private struct BudgetArc: View {
    let summary: WatchSummary
    let budget: WatchSummary.Budget

    private var caption: String {
        let period: String
        switch budget.period {
        case 1: period = "today"
        case 2: period = "this week"
        case 4: period = "this year"
        default: period = "this month"
        }
        return budget.remaining < 0 ? "over " + period : "left " + period
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { geometry in
                let radius = min(geometry.size.width / 2 - 6, geometry.size.height - 7)
                let arc = Path { path in
                    path.addArc(center: CGPoint(x: geometry.size.width / 2, y: radius + 5),
                                radius: radius, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
                }
                let stroke = StrokeStyle(lineWidth: 9, lineCap: .round)
                arc.stroke(.white.opacity(0.18), style: stroke)
                arc.trimmedPath(from: 0, to: max(0, budget.spentShare))
                    .stroke(budget.remaining < 0 ? Color.orange : Color.white, style: stroke)
            }
            VStack(spacing: 0) {
                Text(summary.money(abs(budget.remaining)))
                    .font(.system(size: 29, weight: .bold, design: .rounded))
                    .frame(maxWidth: 105)
                Text(caption).font(.footnote).foregroundStyle(.secondary)
            }
            .lineLimit(1).minimumScaleFactor(0.45)
            .padding(.horizontal, 16)
        }
        .frame(height: 82)
        .accessibilityElement(children: .combine)
    }
}

private struct SpendingBar: View {
    let segments: [WatchSummary.Segment]

    var body: some View {
        GeometryReader { proxy in
            let total = segments.reduce(0) { $0 + $1.amount }
            HStack(spacing: 0) {
                ForEach(segments, id: \.hex) { segment in
                    let rgb = Int(segment.hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")).prefix(6), radix: 16) ?? 0x888888
                    Color(red: Double(rgb >> 16 & 255) / 255,
                          green: Double(rgb >> 8 & 255) / 255,
                          blue: Double(rgb & 255) / 255)
                        .frame(width: proxy.size.width * segment.amount / total)
                }
            }
        }
        .frame(height: 9)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}

struct Keypad: View {
    @ObservedObject var model: WatchModel
    let summary: WatchSummary

    private var separator: String { Locale.current.decimalSeparator ?? "." }

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Text(summary.currency).font(.caption2).foregroundStyle(.secondary)
                Text(model.amount.text.isEmpty ? "0" : model.amount.text.replacingOccurrences(of: ".", with: separator))
                    .font(.title3.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity)
                Button { model.amount.delete() } label: {
                    Image(systemName: "delete.left").frame(width: 38, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete")
            }
            ForEach(0..<4) { row in
                HStack(spacing: 3) {
                    ForEach(0..<3) { column in
                        key(row * 3 + column)
                    }
                }
            }
        }
        .padding(.horizontal, 2)
        .navigationTitle("Amount")
    }

    private func key(_ index: Int) -> some View {
        let label = ["1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "→"][index]
        let next = index == 11
        let disabled = next ? model.amount.value(digits: summary.digits) == nil : label == "." && summary.digits == 0
        return Button {
            if next {
                model.path.append(.review)
            } else {
                model.amount.enter(label, digits: summary.digits)
            }
        } label: {
            Text(label == "." ? separator : label)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundStyle(next ? .black : .white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(next ? Color.white : Color(white: 0.16), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(next ? "Review expense" : label == "." ? "Decimal separator" : label)
        .disabled(disabled)
    }
}

struct Review: View {
    @ObservedObject var model: WatchModel
    let summary: WatchSummary

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .navigationTitle("Expense")
    }

    private var content: some View {
        VStack(spacing: 7) {
            Text(summary.money(model.amount.value(digits: summary.digits) ?? 0))
                .font(.system(size: 38, weight: .bold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.4)
            Button {
                model.path.append(.categories)
            } label: {
                HStack {
                    Text(summary.category(model.selectedID)).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer()
                    Image(systemName: "chevron.down").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Button(model.pending == nil ? "Save" : "Saving…", action: model.save)
                .buttonStyle(PrimaryButton())
        }
    }
}

struct Categories: View {
    @ObservedObject var model: WatchModel
    let summary: WatchSummary

    var body: some View {
        List {
            ForEach(summary.categories) { item in row(item.id) }
            row(nil)
        }
        .navigationTitle("Category")
    }

    private func row(_ id: UUID?) -> some View {
        Button {
            model.selectedID = id
            model.path.removeLast()
        } label: {
            HStack {
                Text(summary.category(id))
                Spacer()
                if id == model.selectedID { Image(systemName: "checkmark") }
            }
        }
    }
}

struct SavedView: View {
    @ObservedObject var model: WatchModel
    let summary: WatchSummary
    let expense: WatchExpense

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
    }

    private var content: some View {
        VStack(spacing: 5) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 38))
            Text("\(summary.money(expense.amount.value(digits: summary.digits) ?? 0)) saved")
                .font(.headline).lineLimit(1).minimumScaleFactor(0.5)
            Text(summary.category(expense.categoryID))
                .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            HStack {
                TimelineView(.explicit([Date(), model.undoUntil].sorted())) { timeline in
                    if timeline.date < model.undoUntil {
                        Button {
                            model.send(.undo(expense))
                        } label: {
                            if model.pending == nil { Text("Undo") } else { ProgressView() }
                        }
                    }
                }
                Button("Done", action: model.finish).buttonStyle(PrimaryButton())
            }
        }
    }
}
