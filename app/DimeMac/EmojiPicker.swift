//
//  EmojiPicker.swift
//  DimeMac
//
//  Dime's own emoji picker, in a popover under a tile: search, the system's groups, recents, and full keyboard
//  control. Used wherever the Mac app sets a category's emoji, so nobody has to type one. The system Character
//  Viewer floats in its own window and can insert symbols or several characters; this picks exactly one emoji.
//

import AppKit
import SwiftUI

struct Emoji: Identifiable, Hashable {
    let character: String
    let group: EmojiGroup
    let keywords: String
    var id: String { character }
}

enum EmojiGroup: String, CaseIterable, Identifiable {
    case recents, smileys, people, nature, food, activities, travel, objects, symbols, flags

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recents: return String(localized: "Frequently Used")
        case .smileys: return String(localized: "Smileys & Emotion")
        case .people: return String(localized: "People & Body")
        case .nature: return String(localized: "Animals & Nature")
        case .food: return String(localized: "Food & Drink")
        case .activities: return String(localized: "Activities")
        case .travel: return String(localized: "Travel & Places")
        case .objects: return String(localized: "Objects")
        case .symbols: return String(localized: "Symbols")
        case .flags: return String(localized: "Flags")
        }
    }

    /// The tab's icon: an emoji from the group, drawn small and grey-free like the system picker's.
    var icon: String {
        switch self {
        case .recents: return "🕘"
        case .smileys: return "😀"
        case .people: return "👋"
        case .nature: return "🐻"
        case .food: return "🍔"
        case .activities: return "⚽️"
        case .travel: return "🚗"
        case .objects: return "💡"
        case .symbols: return "🔣"
        case .flags: return "🏳️"
        }
    }
}

enum EmojiCatalog {
    static let all: [Emoji] = EmojiData.table.split(separator: "\n").compactMap { line in
        let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, let group = EmojiGroup(rawValue: String(parts[0])) else { return nil }
        return Emoji(character: String(parts[1]), group: group, keywords: String(parts[2]))
    }

    static let byCharacter: [String: Emoji] = Dictionary(all.map { ($0.character, $0) }, uniquingKeysWith: { first, _ in first })

    private static let recentsKey = "macRecentEmojis"

    static var recents: [Emoji] {
        (UserDefaults.standard.stringArray(forKey: recentsKey) ?? []).compactMap { byCharacter[$0] }
    }

    static func remember(_ emoji: String) {
        var list = UserDefaults.standard.stringArray(forKey: recentsKey) ?? []
        list.removeAll { $0 == emoji }
        list.insert(emoji, at: 0)
        UserDefaults.standard.set(Array(list.prefix(18)), forKey: recentsKey)
    }

    /// Emojis whose words start with every word of the query, so "ice" finds ice cream and "car" finds cars,
    /// not "scarf".
    static func search(_ query: String) -> [Emoji] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        return all.filter { emoji in
            let keywords = emoji.keywords.split(separator: " ")
            return words.allSatisfy { word in keywords.contains { $0.hasPrefix(word) } }
        }
    }
}

/// A square tile showing the emoji, or a dashed smiley when there's none; clicking it opens the picker.
struct EmojiTileButton: View {
    @Binding var emoji: String
    var size: CGFloat = 56
    var colour: Color = DM.track
    @State private var showsPicker = false
    @State private var isHovering = false

    var body: some View {
        Button { showsPicker = true } label: {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(colour)
                if emoji.isEmpty {
                    Image(systemName: "face.smiling").font(.system(size: size * 0.42)).foregroundStyle(DM.tertiary)
                } else {
                    Text(emoji).font(.system(size: size * 0.52))
                }
            }
            .frame(width: size, height: size)
            .overlay(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .strokeBorder(showsPicker || isHovering ? DM.tertiary : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("Choose Emoji")
        .accessibilityLabel(emoji.isEmpty ? Text("Choose Emoji") : Text("Emoji, \(emoji)"))
        .floatingPanel(isPresented: $showsPicker) {
            EmojiPicker { picked in
                emoji = picked
                showsPicker = false
            }
        }
    }
}

/// The picker itself: a search field, group tabs, and a grid. ↑↓ move by a row and ←→ by one (while the search is
/// empty), Return picks, Esc closes.
struct EmojiPicker: View {
    let onPick: (String) -> Void
    @State private var query = ""
    @State private var highlighted: String?
    @FocusState private var searchFocused: Bool

    private static let columns = 9
    private static let cell: CGFloat = 32
    /// Scroll bars that are always shown take room of their own, which would cut off the last column.
    private static var scrollBar: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }

    private struct Section: Identifiable {
        let group: EmojiGroup
        let emojis: [Emoji]
        var id: EmojiGroup { group }
    }

    private var sections: [Section] {
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            return [Section(group: .smileys, emojis: EmojiCatalog.search(query))]
        }
        var result: [Section] = []
        let recents = EmojiCatalog.recents
        if !recents.isEmpty { result.append(Section(group: .recents, emojis: recents)) }
        let grouped = Dictionary(grouping: EmojiCatalog.all, by: \.group)
        for group in EmojiGroup.allCases where group != .recents {
            if let emojis = grouped[group] { result.append(Section(group: group, emojis: emojis)) }
        }
        return result
    }

    private static func key(_ group: EmojiGroup, _ emoji: Emoji) -> String { "\(group.rawValue)/\(emoji.character)" }

    var body: some View {
        let sections = sections
        let flat = sections.flatMap { section in section.emojis.map { Self.key(section.group, $0) } }
        ScrollViewReader { scroller in
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    DimeIcon("magnifyingglass", size: 13).foregroundStyle(DM.secondary)
                    TextField("Search", text: $query)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        // Worked out now, not when the field was last drawn: that can be before the search changed.
                        .onSubmit {
                            let keys = self.sections.flatMap { section in section.emojis.map { Self.key(section.group, $0) } }
                            pick(highlighted.flatMap { keys.contains($0) ? $0 : nil } ?? keys.first)
                        }
                }
                .dmText(.body)
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(DM.track, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                .padding(10)

                if query.isEmpty {
                    HStack(spacing: 0) {
                        ForEach(sections) { section in
                            Button {
                                scroller.scrollTo(section.group, anchor: .top)
                            } label: {
                                Text(section.group.icon).font(.system(size: 14)).frame(maxWidth: .infinity, minHeight: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(section.group.title)
                            .accessibilityLabel(section.group.title)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
                    .overlay(alignment: .bottom) { Rectangle().fill(DM.line).frame(height: 1) }
                }

                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        if flat.isEmpty {
                            Text("No Emoji Found").dmText(.body).foregroundStyle(DM.secondary)
                                .frame(maxWidth: .infinity).padding(.top, 40)
                        }
                        ForEach(sections) { section in
                            SwiftUI.Section {
                                LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.cell), spacing: 0), count: Self.columns), spacing: 0) {
                                    ForEach(section.emojis) { emoji in
                                        cell(emoji, key: Self.key(section.group, emoji))
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.bottom, 8)
                            } header: {
                                if query.isEmpty {
                                    Text(section.group.title)
                                        .dmText(.detail, .semibold)
                                        .foregroundStyle(DM.secondary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .background(DMFloating.surface)
                                }
                            }
                            .id(section.group)
                        }
                    }
                }
            }
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
                let step: Int
                switch press.key {
                case .upArrow: step = -Self.columns
                case .downArrow: step = Self.columns
                case .leftArrow where query.isEmpty: step = -1
                case .rightArrow where query.isEmpty: step = 1
                default: return .ignored
                }
                // Changed after the key handler: SwiftUI calls it during a view update.
                DispatchQueue.main.async {
                    move(by: step, in: flat)
                    if let highlighted { scroller.scrollTo(highlighted) }
                }
                return .handled
            }
        }
        .frame(width: CGFloat(Self.columns) * Self.cell + 20 + Self.scrollBar, height: 360)
        .background(DMFloating.surface)
        .onAppear { DispatchQueue.main.async { searchFocused = true } }
        .onChange(of: query) { highlighted = nil }
    }

    private func cell(_ emoji: Emoji, key: String) -> some View {
        Button { pick(key) } label: {
            Text(emoji.character).font(.system(size: 22))
                .frame(width: Self.cell, height: Self.cell)
                .background(highlighted == key ? DM.selection : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(key)
        .onHover { if $0 { highlighted = key } }
        .accessibilityLabel(emoji.keywords)
    }

    private func move(by step: Int, in flat: [String]) {
        guard !flat.isEmpty else { return }
        let current = highlighted.flatMap { flat.firstIndex(of: $0) }
        let next = current.map { min(max($0 + step, 0), flat.count - 1) } ?? 0
        highlighted = flat[next]
    }

    private func pick(_ key: String?) {
        guard let key, let character = key.split(separator: "/", maxSplits: 1).last.map(String.init) else { return }
        EmojiCatalog.remember(character)
        onPick(character)
    }
}
