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
    let title: String
    var isSet = true
    /// Keeps its fill while not set: for the first chip in a row, which would look indented without one.
    var keepsFill = false
    var isActive = false
    var maxWidth: CGFloat = 220
    @ViewBuilder let icon: Icon
    @State private var isHovered = false
    @Environment(\.dmOnCard) private var onCard
    @DMMetric private var height = DM.controlHeight

    var body: some View {
        HStack(spacing: 6) {
            icon
            Text(verbatim: title).dmText(.body, .medium).lineLimit(1).truncationMode(.tail)
        }
        .foregroundStyle(isSet || isHovered || isActive ? DM.ink : DM.secondary)
        .padding(.horizontal, 10)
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

    var body: some View {
        let categories = form.categories
        let picked = categories.first { $0.objectID == form.draft.categoryID }
        MenuChip(label: String(localized: "Category"), title: picked?.wrappedName ?? String(localized: "Category"), isSet: picked != nil, keepsFill: true) {
            var entries = [MenuEntry(title: String(localized: "None"), isOn: picked == nil) { form.draft.categoryID = nil }]
            for category in categories {
                entries.append(MenuEntry(title: category.wrappedName, emoji: category.wrappedEmoji, isOn: category.objectID == form.draft.categoryID) {
                    form.draft.categoryID = category.objectID
                })
            }
            if let onCreate { entries += [.separator, MenuEntry(title: String(localized: "New Category…"), action: onCreate)] }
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
            var entries = accounts.map { account in MenuEntry(title: account.name, isOn: account.key == key) { key = account.key } }
            if let onCreate { entries += [.separator, MenuEntry(title: String(localized: "New Account…"), action: onCreate)] }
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
    /// "Every 2 weeks", for one set up on an iPhone, while it's unchanged.
    var custom: String?

    static func name(_ type: Int) -> String {
        switch type {
        case 1: return String(localized: "Daily")
        case 2: return String(localized: "Weekly")
        case 3: return String(localized: "Monthly")
        default: return String(localized: "Never")
        }
    }

    var body: some View {
        MenuChip(label: String(localized: "Repeat"), title: type == 0 ? String(localized: "Repeat") : custom ?? Self.name(type),
                 value: custom ?? Self.name(type), isSet: type != 0) {
            (0 ... 3).map { value in MenuEntry(title: Self.name(value), isOn: value == type && (custom == nil || value == 0)) { type = value } }
        } icon: {
            DimeIcon("repeat", size: 16)
        }
    }
}

/// A filter that's on, with a cross to take it off.
struct FilterChip: View {
    let title: String
    let onRemove: () -> Void

    var body: some View {
        Button(action: onRemove) {
            HStack(spacing: 6) {
                Text(verbatim: title).dmText(.detail, .medium).lineLimit(1)
                DimeIcon("xmark", size: 10)
            }
            .foregroundStyle(DM.ink)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .frame(maxWidth: 160)
            .fixedSize(horizontal: true, vertical: false)
            .background(DM.fill, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help("Remove Filter")
        .accessibilityLabel("Remove filter: \(title)")
    }
}
