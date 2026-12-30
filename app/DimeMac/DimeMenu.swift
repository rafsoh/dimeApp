//
//  DimeMenu.swift
//  DimeMac
//
//  Dime's own drop-down menu, behind every picker inside the app's windows. It behaves as a Mac menu does: arrows,
//  Home, End, Return, Space and Esc, typing to select, and click to open or press, drag and release to choose. Long
//  lists get a search field. Right-click menus and the menu bar stay the system's.
//

import AppKit
import SwiftUI

/// One line of a menu opened with `popUpMenu`.
struct MenuEntry {
    var title: String
    /// Drawn before the title in a slot of its own, so names line up however wide the emoji is.
    var emoji: String?
    /// An icon in the emoji's slot, for items without one: an account's, or a group's folder.
    var symbol: String?
    var isOn = false
    var kind: Kind = .item
    var action: () -> Void = {}

    enum Kind { case item, header, separator }

    static let separator = MenuEntry(title: "", kind: .separator)
    static func header(_ title: String) -> MenuEntry { MenuEntry(title: title, kind: .header) }
}

/// The NSView a drop-down opens under. With `onPress` it also takes the mouse going down, so a menu opens at once and
/// the same press can carry on to an item.
struct MenuAnchor: NSViewRepresentable {
    @Binding var view: NSView?
    var onPress: ((NSView) -> Void)?

    final class AnchorView: NSView {
        var onPress: ((NSView) -> Void)?
        var onAttach: ((NSView) -> Void)?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { onPress == nil ? nil : super.hitTest(point) }
        override func mouseDown(with event: NSEvent) { onPress?(self) }
        override func isAccessibilityElement() -> Bool { false }
        // SwiftUI can make copies it only measures, and swap this one for another when the window is resized. Only one
        // that's on screen can have a menu under it.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.onAttach?(self)
            }
        }
    }

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.onAttach = { self.view = $0 }
        return view
    }

    func updateNSView(_ nsView: AnchorView, context: Context) {
        nsView.onPress = context.environment.isEnabled ? onPress : nil
    }
}

/// A pop-up menu drawn as a FieldBox: the choice on the left, ⌃⌄ on the right.
struct MenuField<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    /// A heading to put above the option with each of these values, such as a category group's name.
    var headers: [Value: String] = [:]
    /// Emoji to draw before the options with these values, in the menu and in the field.
    var emojis: [Value: String] = [:]
    /// Icons in the emoji's slot for the options with these values.
    var symbols: [Value: String] = [:]
    @State private var anchor: NSView?

    private var title: String { options.first { $0.0 == selection }?.1 ?? "" }

    var body: some View {
        Button {
            if let anchor { open(from: anchor) }
        } label: {
            FieldBox {
                if let emoji = emojis[selection] { EmojiGlyph(emoji: emoji) }
                if let symbol = symbols[selection] { DimeIcon(symbol).foregroundStyle(DM.secondary) }
                Text(title).lineLimit(1).foregroundStyle(DM.ink)
                Spacer(minLength: 4)
                DimeIcon("chevron.down", size: 12).foregroundStyle(DM.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(MenuAnchor(view: $anchor, onPress: open).accessibilityHidden(true))
        .accessibilityValue(title)
        .accessibilityHint(Text("Opens a menu"))
    }

    private func open(from view: NSView) {
        popUpMenu(options.flatMap { option -> [MenuEntry] in
            let item = MenuEntry(title: option.1, emoji: emojis[option.0], symbol: symbols[option.0], isOn: option.0 == selection) { selection = option.0 }
            return headers[option.0].map { [.header($0), item] } ?? [item]
        }, below: view)
    }
}

/// Opens Dime's menu just below `view`, its left edge on the view's, at least as wide as the view.
@MainActor
func popUpMenu(_ entries: [MenuEntry], below view: NSView) {
    MenuController(entries).open(from: view)
}

/// What the menu shows and which item is highlighted.
@MainActor
private final class MenuState: ObservableObject {
    let entries: [MenuEntry]
    let isSearchable: Bool
    @Published var query = "" {
        didSet { if query != oldValue { highlighted = query.isEmpty ? nil : items.first } }
    }
    @Published var highlighted: Int?
    /// Set when the highlight moved by key, so the list scrolls to it; the pointer never scrolls it.
    @Published var scrollTarget: Int?
    /// Where each visible row is, for a press dragged onto the menu.
    var rowFrames: [Int: CGRect] = [:]

    init(_ entries: [MenuEntry]) {
        self.entries = entries
        isSearchable = entries.filter { $0.kind == .item }.count > 15
        highlighted = entries.firstIndex { $0.kind == .item && $0.isOn }
    }

    /// Everything, or just the matching items while searching.
    var shown: [Int] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return Array(entries.indices) }
        return entries.indices.filter { entries[$0].kind == .item && entries[$0].title.localizedStandardContains(query) }
    }

    /// The whole list's height, however much of it fits.
    var contentHeight: CGFloat {
        entries.reduce(2 * DMFloating.inset) { height, entry in
            switch entry.kind {
            case .item: return height + DMFloating.rowHeight
            case .header: return height + DMFloating.headerHeight
            case .separator: return height + DMFloating.separatorHeight
            }
        }
    }

    var items: [Int] { shown.filter { entries[$0].kind == .item } }

    func highlight(_ index: Int?) {
        highlighted = index
        scrollTarget = index
        guard let index else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: entries[index].title, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    func move(by step: Int) {
        let items = items
        guard !items.isEmpty else { return }
        guard let current = highlighted.flatMap({ items.firstIndex(of: $0) }) else {
            highlight(step > 0 ? items.first : items.last)
            return
        }
        highlight(items[min(max(current + step, 0), items.count - 1)])
    }
}

@MainActor
private final class MenuController {
    private let state: MenuState
    private var panel: FloatingPanel?
    private var openedAt = Date()
    private var openedFrom = NSEvent.mouseLocation
    private var isPressing = false
    private var typed = ""
    private var typedAt = Date.distantPast

    init(_ entries: [MenuEntry]) {
        state = MenuState(entries)
    }

    func open(from view: NSView) {
        isPressing = NSEvent.pressedMouseButtons & 1 == 1
        let list = MenuList(state: state, width: width(atLeast: view.bounds.width)) { [weak self] in self?.choose($0) }
        panel = FloatingPanel.show(list, from: view, takesFocus: state.isSearchable)
        // The panel keeps this alive while it's open.
        panel?.handleEvent = { event in self.handle(event) }
    }

    private func width(atLeast minimum: CGFloat) -> CGFloat {
        let widest = state.entries.map {
            ($0.title as NSString).size(withAttributes: [.font: DMFloating.font]).width + ($0.emoji == nil && $0.symbol == nil ? 0 : 16 + 8)
        }.max() ?? 0
        // After the name: 8 pt either side of the row's spacer, then the checkmark. A scroll bar that's always shown
        // takes its room from the rows.
        let scrolls = state.contentHeight > DMFloating.maximumHeight && NSScroller.preferredScrollerStyle == .legacy
        let scrollBar = scrolls ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        return max(minimum, min(DMFloating.maximumWidth, ceil(widest) + 2 + 2 * DMFloating.textInset + 8 + 8 + 12 + scrollBar))
    }

    private func choose(_ index: Int) {
        guard state.entries.indices.contains(index), state.entries[index].kind == .item else { return }
        let action = state.entries[index].action
        panel?.close()
        action()
    }

    private func handle(_ event: NSEvent) -> Bool {
        switch event.type {
        case .keyDown: return handleKey(event)
        case .leftMouseUp where isPressing:
            isPressing = false
            let point = NSEvent.mouseLocation
            let moved = hypot(point.x - openedFrom.x, point.y - openedFrom.y) > 4
            // A quick click leaves the menu open; a press that travelled chooses where it's let go.
            guard moved || Date().timeIntervalSince(openedAt) > 0.4 else { return true }
            if let panel, panel.frame.contains(point) {
                if let index = state.highlighted { choose(index) }
            } else if moved {
                panel?.close()
            }
            return true
        case .leftMouseDragged where isPressing:
            // The press belongs to the control, so the list gets no hover of its own.
            state.highlighted = item(at: NSEvent.mouseLocation)
            return true
        default:
            return false
        }
    }

    private func item(at point: NSPoint) -> Int? {
        guard let panel, panel.frame.contains(point) else { return nil }
        return state.rowFrames.first { $0.value.contains(CGPoint(x: point.x - panel.frame.minX, y: panel.frame.maxY - point.y)) }?.key
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let command = !event.modifierFlags.intersection([.command, .control]).isEmpty
        switch event.keyCode {
        case 53: return false  // Esc: the panel closes itself
        case 125: command ? state.highlight(state.items.last) : state.move(by: 1)
        case 126: command ? state.highlight(state.items.first) : state.move(by: -1)
        case 121: state.move(by: 8)
        case 116: state.move(by: -8)
        case 115: state.highlight(state.items.first)
        case 119: state.highlight(state.items.last)
        case 36, 76:
            // Return may be finishing text being composed in the search field.
            if (event.window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
            if let index = state.highlighted { choose(index) } else { panel?.close() }
        case 48: panel?.close()
        default:
            if state.isSearchable { return false }
            // A shortcut closes the menu and then does its usual thing.
            if command { panel?.close(); return false }
            let now = Date()
            if now.timeIntervalSince(typedAt) > 1 { typed = "" }
            typedAt = now
            if event.keyCode == 49, typed.isEmpty {
                if let index = state.highlighted { choose(index) }
                return true
            }
            typed += event.characters ?? ""
            if let match = state.items.first(where: { MenuTyping.matches(state.entries[$0].title, typed) }) { state.highlight(match) }
        }
        return true
    }
}

enum MenuTyping {
    /// Whether an item starts with what's typed, ignoring an emoji in front, case and accents.
    static func matches(_ title: String, _ typed: String) -> Bool {
        let name = String(title.drop { !$0.isLetter && !$0.isNumber })
        return name.range(of: typed, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
    }
}

private struct RowFrames: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) { value.merge(nextValue()) { $1 } }
}

private struct MenuList: View {
    @ObservedObject var state: MenuState
    let width: CGFloat
    let onChoose: (Int) -> Void
    @FocusState private var searchFocused: Bool

    /// For the whole list, so the menu doesn't shrink under the pointer while searching.
    private var listHeight: CGFloat { min(DMFloating.maximumHeight, state.contentHeight) }

    var body: some View {
        VStack(spacing: 0) {
            if state.isSearchable {
                HStack(spacing: 6) {
                    DimeIcon("magnifyingglass", size: 13).foregroundStyle(DM.secondary)
                    TextField("Search", text: $state.query).textFieldStyle(.plain).dmText(.body).focused($searchFocused)
                }
                .padding(.horizontal, DMFloating.textInset)
                .frame(height: DMFloating.searchHeight)
                Rectangle().fill(DMFloating.border).frame(height: 1)
            }
            ScrollViewReader { scroller in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(state.shown, id: \.self) { index in line(index).id(index) }
                        if state.shown.isEmpty {
                            Text("No Results").dmText(.body).foregroundStyle(DM.secondary).padding(.top, 24)
                        }
                    }
                    .padding(DMFloating.inset)
                }
                .frame(height: listHeight)
                .onAppear {
                    if let index = state.highlighted { scroller.scrollTo(index, anchor: .center) }
                }
                .onChange(of: state.scrollTarget) { _, index in
                    if let index { scroller.scrollTo(index) }
                }
            }
        }
        .frame(width: width)
        .coordinateSpace(name: "menu")
        .onPreferenceChange(RowFrames.self) { [state] frames in state.rowFrames = frames }
        .onAppear { DispatchQueue.main.async { searchFocused = state.isSearchable } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Menu"))
        .accessibilityIdentifier("dimeMenu")
    }

    @ViewBuilder private func line(_ index: Int) -> some View {
        let entry = state.entries[index]
        switch entry.kind {
        case .separator:
            Rectangle().fill(DMFloating.border).frame(height: 1).padding(.horizontal, 5).frame(height: DMFloating.separatorHeight)
        case .header:
            Text(entry.title).dmText(.detail, .semibold).foregroundStyle(DM.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, DMFloating.textInset - DMFloating.inset)
                .frame(height: DMFloating.headerHeight)
                .accessibilityAddTraits(.isHeader)
        case .item:
            Button { onChoose(index) } label: {
                HStack(spacing: 8) {
                    // Starts where the field's own text does, and the checkmark has a slot of its own after it.
                    if let emoji = entry.emoji { EmojiGlyph(emoji: emoji) }
                    if let symbol = entry.symbol { AccountSymbol(symbol: symbol).foregroundStyle(DM.secondary) }
                    Text(entry.title).dmText(.body).foregroundStyle(DM.ink).lineLimit(1)
                    Spacer(minLength: 0)
                    DimeIcon("checkmark", size: 12).foregroundStyle(DM.ink).opacity(entry.isOn ? 1 : 0).frame(width: 12)
                }
                .padding(.horizontal, DMFloating.textInset - DMFloating.inset)
                .frame(height: DMFloating.rowHeight)
                .background(state.highlighted == index ? DMFloating.highlight : .clear,
                            in: RoundedRectangle(cornerRadius: DMFloating.rowRadius, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { inside in
                if inside { state.highlighted = index } else if state.highlighted == index { state.highlighted = nil }
            }
            .background(GeometryReader { proxy in
                Color.clear.preference(key: RowFrames.self, value: [index: proxy.frame(in: .named("menu"))])
            })
            .accessibilityAddTraits(entry.isOn ? .isSelected : [])
            .accessibilityIdentifier("menu-\(entry.title)")
        }
    }
}
