import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// One shape for every control in the logging flow: keys, pickers, the type selector and buttons.
enum Tile {
    static let radius: CGFloat = 14
    static let fill = Color(white: 0.17)
    static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
}

/// White on black for the main action, grey for the one beside it. Both the same height.
struct PrimaryButton: ButtonStyle {
    var secondary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(secondary ? Color.white : Color.black)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(secondary ? Tile.fill : Color.white, in: Tile.shape)
            .opacity(configuration.isPressed ? 0.65 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

private extension WatchSummary {
    func money(_ value: Double) -> String {
        value.formatted(.currency(code: currency).precision(.fractionLength(value.rounded() == value ? 0 : digits)))
    }

    func category(_ id: UUID?) -> String {
        guard let item = (categories + incomeCategories).first(where: { $0.id == id }) else { return "No Category" }
        return "\(item.emoji)  \(item.name)"
    }

    func categoryItem(_ id: UUID?) -> Category? {
        (categories + incomeCategories).first { $0.id == id }
    }

    func account(_ key: String?) -> Account? {
        accounts.first { $0.id == key }
    }

    func categories(for kind: WatchKind) -> [Category] {
        kind == .income ? incomeCategories : categories
    }
}

/// The same leading slot for a category's emoji and an account's symbol, so rows line up whichever they show.
private struct RowIcon: View {
    var emoji: String?
    var symbol: String?

    var body: some View {
        Group {
            if let emoji, !emoji.isEmpty {
                Text(emoji).font(.system(size: 19))
            } else {
                Image(systemName: resolvedSymbol).font(.system(size: 16, weight: .medium))
            }
        }
        .frame(width: 26, height: 26)
    }

    /// An account's SF Symbol, or a wallet where this watchOS lacks the one picked on the phone. A tag for no category.
    private var resolvedSymbol: String {
        guard let symbol else { return "tag" }
        #if canImport(UIKit)
        return UIImage(systemName: symbol) == nil ? "wallet.bifold" : symbol
        #else
        return symbol
        #endif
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
            Button(action: add) { Label("Add", systemImage: "plus") }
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
                let radius = min(geometry.size.width / 2 - 7, geometry.size.height - 8)
                let arc = Path { path in
                    path.addArc(center: CGPoint(x: geometry.size.width / 2, y: radius + 6),
                                radius: radius, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
                }
                let stroke = StrokeStyle(lineWidth: 11, lineCap: .round)
                arc.stroke(.white.opacity(0.18), style: stroke)
                arc.trimmedPath(from: 0, to: max(0, budget.spentShare))
                    .stroke(budget.remaining < 0 ? Color.orange : Color.white, style: stroke)
            }
            VStack(spacing: 0) {
                Text(summary.money(abs(budget.remaining)))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .frame(maxWidth: 120)
                Text(caption).font(.footnote).foregroundStyle(.secondary)
            }
            .lineLimit(1).minimumScaleFactor(0.45)
            .padding(.horizontal, 16)
        }
        .frame(height: 98)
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

/// Edge to edge: the system back button and a ✓ share the top row with the clock, so the keys get the rest.
struct Keypad: View {
    @ObservedObject var model: WatchModel
    let summary: WatchSummary

    private var separator: String { Locale.current.decimalSeparator ?? "." }

    private var symbol: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = summary.currency
        return formatter.currencySymbol ?? summary.currency
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(symbol).font(.system(size: 17, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                Text(model.amount.text.isEmpty ? "0" : model.amount.text.replacingOccurrences(of: ".", with: separator))
                    .font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(model.amount.text.isEmpty ? .secondary : .primary)
            }
            .lineLimit(1).minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity)
            // Up into the empty middle of the top bar, under the clock, to give the keys that height.
            .padding(.top, -14)
            .accessibilityElement(children: .combine)
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                ForEach(0..<4) { row in
                    GridRow {
                        ForEach(0..<3) { column in key(row * 3 + column) }
                    }
                }
            }
        }
        .padding(.horizontal, 2)
        // The bottom corner keys are bare glyphs, so the rounded screen corners can't clip a key's shape.
        .ignoresSafeArea(edges: .bottom)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.path.append(.review)
                } label: {
                    Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(.black)
                }
                .accessibilityLabel("Continue")
                .disabled(model.amount.value(digits: summary.digits) == nil)
            }
        }
    }

    private func key(_ index: Int) -> some View {
        let label = ["1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "⌫"][index]
        let bare = label == "." || label == "⌫"
        return Button {
            if label == "⌫" {
                model.amount.delete()
            } else {
                model.amount.enter(label, digits: summary.digits)
            }
        } label: {
            Group {
                if label == "⌫" {
                    Image(systemName: "delete.left").font(.system(size: 20, weight: .semibold))
                } else {
                    Text(label == "." ? separator : label)
                        .font(.system(size: label == "." ? 30 : 24, weight: .semibold, design: .rounded))
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(bare ? Color.clear : Tile.fill, in: Tile.shape)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label == "⌫" ? "Delete" : label == "." ? "Decimal separator" : label)
        .disabled(label == "." && summary.digits == 0)
    }
}

/// Expense, Income or Transfer. Transfer only shows once there is a second account to move money to.
private struct KindPicker: View {
    @ObservedObject var model: WatchModel
    let summary: WatchSummary

    private var kinds: [WatchKind] {
        summary.accounts.count > 1 ? WatchKind.allCases : [.expense, .income]
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(kinds, id: \.self) { kind in
                let selected = model.kind == kind
                Button { model.choose(kind) } label: {
                    Text(title(kind))
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(selected ? Color.black : Color.white)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(selected ? Color.white : Tile.fill, in: Tile.shape)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4)
    }

    private func title(_ kind: WatchKind) -> String {
        switch kind {
        case .expense: return "Expense"
        case .income: return "Income"
        case .transfer: return "Transfer"
        }
    }
}

/// A row that opens a picker: a small caption over what's picked.
private struct PickerRow<Icon: View>: View {
    let caption: String
    let title: String
    @ViewBuilder let icon: Icon
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                icon
                VStack(alignment: .leading, spacing: 1) {
                    Text(caption).font(.caption2).foregroundStyle(.secondary)
                    Text(title).font(.system(size: 16, weight: .semibold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            .background(Tile.fill, in: Tile.shape)
            .contentShape(Tile.shape)
        }
        .buttonStyle(.plain)
    }
}

struct Review: View {
    @ObservedObject var model: WatchModel
    let summary: WatchSummary

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text(summary.money(model.amount.value(digits: summary.digits) ?? 0))
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .foregroundStyle(model.kind == .income ? Color.green : Color.white)
                    .lineLimit(1).minimumScaleFactor(0.4)
                KindPicker(model: model, summary: summary)
                if model.kind == .transfer {
                    accountRow("From", key: model.account, destination: false)
                    accountRow("To", key: model.toAccount, destination: true)
                } else {
                    let category = summary.categoryItem(model.selectedID)
                    PickerRow(caption: "Category", title: category?.name ?? "No Category",
                              icon: { RowIcon(emoji: category?.emoji) }) {
                        model.path.append(.categories)
                    }
                    if summary.accounts.count > 1 {
                        accountRow("Account", key: model.account, destination: false)
                    }
                }
                Button(model.pending == nil ? "Save" : "Saving…", action: model.save)
                    .buttonStyle(PrimaryButton())
                    .disabled(!model.canSave)
                    .padding(.top, 2)
            }
        }
        // Save without scrolling past the pickers. The button below stays for the full width tap.
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: model.save) {
                    Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(.black)
                }
                .accessibilityLabel("Save")
                .disabled(!model.canSave || model.pending != nil)
            }
        }
    }

    private func accountRow(_ caption: String, key: String?, destination: Bool) -> some View {
        let account = summary.account(key)
        return PickerRow(caption: caption, title: account?.name ?? "Choose", icon: { RowIcon(symbol: account?.symbol ?? "wallet.bifold") }) {
            model.path.append(.accounts(destination: destination))
        }
    }
}

struct Categories: View {
    @ObservedObject var model: WatchModel
    let summary: WatchSummary

    var body: some View {
        List {
            ForEach(summary.categories(for: model.kind)) { item in row(item.id) }
            row(nil)
        }
        .navigationTitle("Category")
    }

    private func row(_ id: UUID?) -> some View {
        Button {
            model.selectedID = id
            model.path.removeLast()
        } label: {
            let category = summary.categoryItem(id)
            HStack(spacing: 8) {
                RowIcon(emoji: category?.emoji)
                Text(category?.name ?? "No Category").lineLimit(1)
                Spacer()
                if id == model.selectedID { Image(systemName: "checkmark") }
            }
        }
    }
}

struct Accounts: View {
    @ObservedObject var model: WatchModel
    let summary: WatchSummary
    let destination: Bool

    private var selected: String? { destination ? model.toAccount : model.account }

    var body: some View {
        List(summary.accounts) { account in
            Button {
                model.pick(account: account.id, destination: destination)
                model.path.removeLast()
            } label: {
                HStack(spacing: 8) {
                    RowIcon(symbol: account.symbol)
                    Text(account.name).lineLimit(1)
                    Spacer()
                    if account.id == selected { Image(systemName: "checkmark") }
                }
            }
        }
        .navigationTitle(destination ? "To" : model.kind == .transfer ? "From" : "Account")
    }
}

struct SavedView: View {
    @ObservedObject var model: WatchModel
    let summary: WatchSummary
    let expense: WatchEntry

    private var detail: String {
        let from = summary.account(expense.account)?.name ?? ""
        switch expense.kind {
        case .transfer:
            return "\(from) → \(summary.account(expense.toAccount)?.name ?? "")"
        case .expense, .income:
            let category = summary.category(expense.categoryID)
            return summary.accounts.count > 1 ? "\(category) · \(from)" : category
        }
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
    }

    private var content: some View {
        VStack(spacing: 5) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 40))
            Text(summary.money(expense.amount.value(digits: summary.digits) ?? 0))
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(expense.kind == .income ? Color.green : Color.white)
                .lineLimit(1).minimumScaleFactor(0.5)
            Text(detail)
                .font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                TimelineView(.explicit([Date(), model.undoUntil].sorted())) { timeline in
                    if timeline.date < model.undoUntil {
                        Button {
                            model.send(.undo(expense))
                        } label: {
                            if model.pending == nil { Text("Undo") } else { ProgressView() }
                        }
                        .buttonStyle(PrimaryButton(secondary: true))
                    }
                }
                Button("Done", action: model.finish).buttonStyle(PrimaryButton())
            }
        }
    }
}
