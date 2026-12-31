//
//  Chips.swift
//  DimeMac
//
//  The small filled buttons that hold one property each (category, account, date, repeat), on an open transaction
//  and in New Transaction. Each opens the same menu or calendar as everywhere else.
//

import CoreData
import SwiftUI

/// How every chip looks: an icon or emoji in a fixed slot, then its text, on a fill. A property that isn't set is a
/// quiet label with no fill until the pointer is over it.
struct ChipFace<Icon: View>: View {
    /// From its edge to its contents.
    static var inset: CGFloat { 10 }

    let title: String
    var isSet = true
    /// Keeps its fill while not set: for the first chip in a row, which would look indented without one.
    var keepsFill = false
    var isActive = false
    var maxWidth: CGFloat = 220
    /// Red for one that deletes.
    var colour = DM.ink
    @ViewBuilder let icon: Icon
    @State private var isHovered = false
    @Environment(\.dmOnCard) private var onCard
    @DMMetric private var height = DM.controlHeight

    var body: some View {
        HStack(spacing: 6) {
            icon
            Text(verbatim: title).dmText(.body, .medium).lineLimit(1).truncationMode(.tail)
        }
        .foregroundStyle(isSet || isHovered || isActive ? colour : DM.secondary)
        .padding(.horizontal, Self.inset)
        .frame(height: height)
        .frame(maxWidth: maxWidth, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .background(fill, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
    }

    private var fill: Color {
        if isHovered || isActive { return onCard ? DM.fillHoverOnCard : DM.fillHover }
        return isSet || keepsFill ? (onCard ? DM.fillOnCard : DM.fill) : .clear
    }
}

/// A chip that does something at once, beside ones that open a menu.
struct ActionChip: View {
    let title: String
    let symbol: String
    var isActive = false
    var colour = DM.ink
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ChipFace(title: title, isActive: isActive, colour: colour) { DimeIcon(symbol, size: 16) }
        }
        .buttonStyle(.plain)
        .focusable(false)
    }
}

/// Starts a tag in the name, where the ones in use are then suggested. A quiet label: tags show in the name itself.
struct TagChip: View {
    let form: TransactionForm
    /// Gives the name the keyboard.
    let onStart: () -> Void

    var body: some View {
        Button {
            form.startTag()
            onStart()
        } label: {
            ChipFace(title: String(localized: "Tag"), isSet: false) { DimeIcon("number", size: 16) }
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help("Add a tag")
        .accessibilityLabel("Add a tag")
        .accessibilityIdentifier("addTag")
        .clickProbe("addTag")
    }
}

/// A chip that opens a menu of choices.
struct MenuChip<Icon: View>: View {
    /// What it's for, for VoiceOver: "Category".
    let label: String
    let title: String
    /// What it reads as when that differs from what it shows, such as "Never" on a chip that says Repeat.
    var value: String?
    var isSet = true
    var keepsFill = false
    let entries: () -> [MenuEntry]
    @ViewBuilder let icon: Icon
    @State private var anchor: NSView?

    var body: some View {
        Button { if let anchor { popUpMenu(entries(), below: anchor) } } label: {
            ChipFace(title: title, isSet: isSet, keepsFill: keepsFill) { icon }
        }
        .buttonStyle(.plain)
        .overlay(MenuAnchor(view: $anchor) { popUpMenu(entries(), below: $0) }.accessibilityHidden(true))
        .help(title)
        .accessibilityLabel(label)
        .accessibilityValue(value ?? title)
        .accessibilityHint(Text("Opens a menu"))
    }
}

struct CategoryChip: View {
    @ObservedObject var form: TransactionForm
    /// Adds New Category… to the menu.
    var onCreate: (() -> Void)?
    @EnvironmentObject private var model: MacModel

    var body: some View {
        let categories = form.categories
        let picked = categories.first { $0.objectID == form.draft.categoryID }
        MenuChip(label: String(localized: "Category"), title: picked?.wrappedName ?? String(localized: "Category"), isSet: picked != nil, keepsFill: true) {
            var entries = [MenuEntry(title: String(localized: "None"), isOn: picked == nil) { form.draft.categoryID = nil }]
            entries += model.categoryMenuEntries(income: form.draft.kind == .income, isOn: { $0.objectID == form.draft.categoryID }) {
                form.draft.categoryID = $0.objectID
            }
            if let onCreate { entries += [.separator, MenuEntry(title: String(localized: "New Category"), action: onCreate)] }
            return entries
        } icon: {
            if let picked { EmojiGlyph(emoji: picked.wrappedEmoji) } else { DimeIcon("tag", size: 16) }
        }
    }
}

struct AccountChip: View {
    let label: String
    let accounts: [AccountChoice]
    @Binding var key: String
    /// Adds New Account… to the menu.
    var onCreate: (() -> Void)?

    var body: some View {
        let picked = accounts.first { $0.key == key }
        MenuChip(label: label, title: picked?.name ?? AccountChoice.main.name) {
            var entries = accounts.map { account in MenuEntry(title: account.name, symbol: account.symbol, isOn: account.key == key) { key = account.key } }
            if let onCreate { entries += [.separator, MenuEntry(title: String(localized: "New Account"), action: onCreate)] }
            return entries
        } icon: {
            AccountSymbol(symbol: picked?.symbol ?? AccountChoice.main.symbol)
        }
    }
}

struct DateChip: View {
    @Binding var date: Date
    @State private var showsCalendar = false

    var body: some View {
        Button { showsCalendar.toggle() } label: {
            ChipFace(title: DateField.text(for: date), isActive: showsCalendar) { EmptyView() }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Date")
        .accessibilityValue(DateField.text(for: date))
        .accessibilityIdentifier("date")
        .floatingPanel(isPresented: $showsCalendar) {
            CalendarPicker(date: date, onChange: { date = $0 }, onDone: { showsCalendar = false })
        }
    }
}

struct RepeatChip: View {
    @Binding var type: Int
    @Binding var every: Int
    @State private var showsInterval = false

    static func name(_ type: Int, every: Int = 1) -> String {
        switch (type, every > 1) {
        case (1, false): return String(localized: "Daily")
        case (2, false): return String(localized: "Weekly")
        case (3, false): return String(localized: "Monthly")
        case (1, true): return String(localized: "Every \(every) days")
        case (2, true): return String(localized: "Every \(every) weeks")
        case (3, true): return String(localized: "Every \(every) months")
        default: return String(localized: "Never")
        }
    }

    var body: some View {
        let isCustom = type != 0 && every > 1
        MenuChip(label: String(localized: "Repeat"), title: type == 0 ? String(localized: "Repeat") : Self.name(type, every: every),
                 value: Self.name(type, every: every), isSet: type != 0) {
            (0 ... 3).map { value in
                MenuEntry(title: Self.name(value), isOn: value == type && !isCustom) {
                    type = value
                    every = 1
                }
            } + [
                .separator,
                // Once the menu has gone, or it would take the panel with it.
                MenuEntry(title: String(localized: "Custom Interval"), isOn: isCustom) { DispatchQueue.main.async { showsInterval = true } },
            ]
        } icon: {
            DimeIcon("repeat", size: 16)
        }
        .floatingPanel(isPresented: $showsInterval) {
            RepeatIntervalPanel(type: isCustom ? type : 2, every: isCustom ? every : 2) { newType, newEvery in
                type = newType
                every = newEvery
                showsInterval = false
            }
        }
    }
}

/// Every 2 to 30 days, weeks or months, the iPhone's range. Nothing changes until Set.
private struct RepeatIntervalPanel: View {
    @State var type: Int
    @State var every: Int
    let onSet: (Int, Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                Text("Repeats every").dmText(.body).foregroundStyle(DM.ink)
                Spacer(minLength: 12)
                IconButton(symbol: "minus", help: String(localized: "Decrease interval")) { every -= 1 }
                    .disabled(every <= 2)
                Text(verbatim: String(every)).dmText(.body, .medium).monospacedDigit().foregroundStyle(DM.ink)
                    .frame(width: 28)
                    .accessibilityLabel(Text(verbatim: RepeatChip.name(type, every: every)))
                IconButton(symbol: "plus", help: String(localized: "Increase interval")) { every += 1 }
                    .disabled(every >= 30)
            }
            Segmented(options: [(1, "Days"), (2, "Weeks"), (3, "Months")], selection: $type, fills: true)
            Button { onSet(type, every) } label: { Text("Set").frame(maxWidth: .infinity) }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
        }
        .padding(12)
        .frame(width: 260)
    }
}
