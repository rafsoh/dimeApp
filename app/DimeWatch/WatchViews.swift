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

extension View {
    /// Double Tap, on watches that have it, presses the screen's main button: Continue, Save, then Done.
    @ViewBuilder func doubleTapAction() -> some View {
        if #available(watchOS 11.0, *) {
            handGestureShortcut(.primaryAction)
        } else {
            self
        }
    }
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
    /// In the currency of the account it comes from.
    func money(_ value: Double, account: String) -> String {
        let places = digits(of: account)
        return value.formatted(.currency(code: currency(of: account)).precision(.fractionLength(value.rounded() == value ? 0 : places)))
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

/// The home screen, like the phone's Log: an Add button, then the latest transactions, newest first.
struct LogHome: View {
    let summary: WatchSummary
    let add: () -> Void

    var body: some View {
        List {
            Button(action: add) { Label("Add", systemImage: "plus") }
                .buttonStyle(PrimaryButton())
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
            if summary.recent.isEmpty {
                Text("No transactions yet")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
            ForEach(summary.recent.sorted { $0.date > $1.date }) { LogRow(item: $0) }
        }
    }
}

/// One transaction: icon, title over when it happened, and the amount in its own currency. Incomes get a plus.
private struct LogRow: View {
    let item: WatchSummary.Item

    private var amount: String {
        let fraction = item.amount.rounded() == item.amount ? 0 : item.fractionDigits
        let text = item.amount.formatted(.currency(code: item.currency).precision(.fractionLength(fraction)))
        return item.income ? "+" + text : text
    }

    /// "Today, 9:12", "Yesterday, 18:40", "Mon 14 Dec, 18:40", with the year only when it isn't this one.
    /// Today uses the iPhone's "Today, %@" string. Yesterday comes from the locale.
    private var when: String {
        let calendar = Calendar.current
        let time = item.date.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(item.date) {
            return String(format: String(localized: "Today, %@"), time)
        }
        let day: String
        if calendar.isDateInYesterday(item.date) {
            let formatter = DateFormatter()
            formatter.locale = .autoupdatingCurrent
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            formatter.doesRelativeDateFormatting = true
            day = formatter.string(from: item.date)
        } else if calendar.isDate(item.date, equalTo: Date(), toGranularity: .year) {
            day = item.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        } else {
            day = item.date.formatted(.dateTime.day().month(.abbreviated).year())
        }
        return day + ", " + time
    }

    var body: some View {
        HStack(spacing: 8) {
            if item.transfer {
                RowIcon(symbol: "arrow.left.arrow.right")
            } else {
                RowIcon(emoji: item.emoji)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .lineLimit(1)
                Text(when)
                    .font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            Text(amount)
                .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(item.transfer ? .secondary : .primary)
                .lineLimit(1).minimumScaleFactor(0.6)
                .layoutPriority(1)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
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
        formatter.currencyCode = summary.currency(of: model.account)
        return formatter.currencySymbol ?? summary.currency(of: model.account)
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
                .disabled(model.amount.value(digits: summary.digits(of: model.account)) == nil)
                .doubleTapAction()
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
                model.amount.enter(label, digits: summary.digits(of: model.account))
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
        .disabled(label == "." && summary.digits(of: model.account) == 0)
    }
}

extension WatchKind {
    var title: String {
        switch self {
        case .expense: return "Expense"
        case .income: return "Income"
        case .transfer: return "Transfer"
        }
    }

    var symbol: String {
        switch self {
        case .expense: return "arrow.up.right"
        case .income: return "arrow.down.left"
        case .transfer: return "arrow.left.arrow.right"
        }
    }
}

/// Expense, Income or Transfer, picked like a category. Transfer only shows once there is a second account.
struct Kinds: View {
    @ObservedObject var model: WatchModel
    let summary: WatchSummary

    var body: some View {
        List(summary.accounts.count > 1 ? WatchKind.allCases : [.expense, .income], id: \.self) { kind in
            Button {
                model.choose(kind)
                model.path.removeLast()
            } label: {
                HStack(spacing: 8) {
                    RowIcon(symbol: kind.symbol)
                    Text(kind.title)
                    Spacer()
                    if kind == model.kind { Image(systemName: "checkmark") }
                }
            }
        }
        .navigationTitle("Type")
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
                Text(summary.money(model.amount.value(digits: summary.digits(of: model.account)) ?? 0, account: model.account))
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.4)
                PickerRow(caption: "Type", title: model.kind.title, icon: { RowIcon(symbol: model.kind.symbol) }) {
                    model.path.append(.kinds)
                }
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
                    .doubleTapAction()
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
        let all = summary.categories(for: model.kind)
        List {
            Section {
                ForEach(all.filter { $0.group == nil }) { item in row(item.id) }
                row(nil)
            }
            ForEach(groupKeys(in: all), id: \.self) { key in
                let members = all.filter { $0.group != nil && ($0.groupID?.uuidString ?? $0.group) == key }
                Section {
                    ForEach(members) { item in row(item.id) }
                } header: {
                    Label(members.first?.group ?? "", systemImage: "folder.fill")
                }
            }
        }
        .navigationTitle("Category")
    }

    /// Each group once, by id (by name from a phone that sent none), in the order the phone sent them.
    private func groupKeys(in categories: [WatchSummary.Category]) -> [String] {
        var seen = Set<String>()
        return categories.compactMap { $0.group == nil ? nil : ($0.groupID?.uuidString ?? $0.group) }.filter { seen.insert($0).inserted }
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
            Text(summary.money(expense.amount.value(digits: summary.digits(of: expense.account)) ?? 0, account: expense.account))
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.5)
            Text(detail)
                .font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                TimelineView(.explicit([Date(), model.undoUntil].sorted())) { timeline in
                    if timeline.date < model.undoUntil {
                        Button {
                            model.undo()
                        } label: {
                            if model.pending == nil { Text("Undo") } else { ProgressView() }
                        }
                        .buttonStyle(PrimaryButton(secondary: true))
                    }
                }
                Button("Done", action: model.finish).buttonStyle(PrimaryButton()).doubleTapAction()
            }
        }
    }
}

#if DEBUG
/// Every complication on sample totals, drawn roughly as the watch face and Smart Stack show them, for screenshots.
/// The corner style only draws on a real face.
struct GlanceGallery: View {
    let glance: WatchGlance

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                section("Spending") { SpendingGlanceView(glance: glance, date: Date(), family: $0) }
                section("Overall Budget") { BudgetGlanceView(glance: glance, date: Date(), family: $0) }
                section("New Transaction", inline: false) { AddGlanceView(glance: glance, date: Date(), family: $0) }
            }
        }
    }

    private func section<Face: View>(_ title: String, inline: Bool = true,
                                     @ViewBuilder face: @escaping (GlanceFamily) -> Face) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                face(.circular)
                    .frame(width: 50, height: 50)
                    .background(Circle().fill(Color(white: 0.12)))
                    .clipShape(Circle())
                if inline {
                    face(.inline).font(.footnote).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            face(.rectangular)
                .padding(10)
                .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
                .background(Tile.fill, in: Tile.shape)
        }
    }
}
#endif
