//
//  AgentActivity.swift
//  DimeMac
//
//  Settings > Agents > Activity: everything agents changed, by day. What an agent did in one go is one row that opens in
//  place, with Undo for all of it or for one thing in it.
//

import AppKit
import SwiftUI

/// What an agent did in one go: a request, or several alike within minutes of each other.
struct AgentChangeGroup: Identifiable {
    struct Line: Identifiable {
        let entry: AgentHistoryEntry
        let index: Int
        var id: String { "\(entry.id)-\(index)" }
        var item: AgentHistoryEntry.Item { entry.items[index] }
    }

    /// Newest first.
    var entries: [AgentHistoryEntry]
    /// The oldest one's, so an open row stays open as more join it.
    var id: UUID { entries[entries.count - 1].id }
    var newest: AgentHistoryEntry { entries[0] }
    var lines: [Line] { entries.flatMap { entry in entry.items.indices.map { Line(entry: entry, index: $0) } } }
    var isUndone: Bool { entries.allSatisfy(\.isUndone) }

    static func groups(of history: [AgentHistoryEntry]) -> [AgentChangeGroup] {
        let joined: Set<AgentRequest.Action> = [.add, .edit, .delete, .stop]
        var groups: [AgentChangeGroup] = []
        for entry in history {
            if let last = groups.last?.entries.last, last.agentID == entry.agentID, last.action == entry.action, joined.contains(entry.action), last.movedTo == entry.movedTo,
               last.isUndone == entry.isUndone, last.date.timeIntervalSince(entry.date) < 600, Calendar.current.isDate(last.date, inSameDayAs: entry.date) {
                groups[groups.count - 1].entries.append(entry)
            } else {
                groups.append(AgentChangeGroup(entries: [entry]))
            }
        }
        return groups
    }

    // MARK: Words

    var title: String {
        let lines = self.lines
        guard lines.count > 1 else { return newest.action == .stop ? String(localized: "Stopped \(lines[0].item.title.isolated)") : lines[0].item.title }
        let count = String(localized: "\(lines.count) transactions")
        switch newest.action {
        case .add: return String(localized: "Added \(count)")
        case .delete: return String(localized: "Deleted \(count)")
        case .stop: return String(localized: "Stopped \(count)")
        default: return newest.movedTo.map { String(localized: "Moved \(count) to \($0.isolated)") } ?? String(localized: "Edited \(count)")
        }
    }

    var detail: String {
        let lines = self.lines
        guard lines.count > 1 else {
            let item = lines[0].item
            let verb: String?
            switch newest.action {
            case .add: verb = String(localized: "Added")
            case .delete, .deleteBudget: verb = String(localized: "Deleted")
            case .edit, .stop: verb = nil
            case .setBudget, .setGoal, .setDebt: verb = item.kept?.contains { $0.before == nil } == true ? String(localized: "Added") : nil
            }
            return [verb, newest.action == .edit ? nil : item.look.amountText, item.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return AgentLook.summary(of: lines.map(\.item.look)).joined(separator: " · ")
    }

    var symbol: String {
        switch newest.action {
        case .add: return "plus"
        case .delete, .deleteBudget: return "trash"
        case .stop: return "repeat"
        case .edit: return newest.movedTo == nil ? "pencil" : "tag"
        case .setBudget, .setGoal, .setDebt: return "target"
        }
    }

    func matches(_ search: String) -> Bool {
        search.isEmpty || [title, newest.agent].contains { $0.localizedCaseInsensitiveContains(search) } || lines.contains { $0.item.matches(search) }
    }
}

extension AgentHistoryEntry.Item {
    func matches(_ search: String) -> Bool {
        title.localizedCaseInsensitiveContains(search) || detail.localizedCaseInsensitiveContains(search)
    }
}

extension AgentLook {
    var amountText: String? {
        guard let amount, let currency else { return nil }
        return MoneyText.string(abs(amount), currencyCode: currency, sign: amount < 0 ? .expense : .none)
    }

    /// The days they cover and what they come to, when that's one currency.
    static func summary(of looks: [AgentLook]) -> [String] {
        var parts: [String] = []
        let days = looks.compactMap(\.date)
        if let first = days.min(), let last = days.max() {
            parts.append(Calendar.current.isDate(first, inSameDayAs: last)
                ? last.formatted(.dateTime.month(.abbreviated).day())
                : (first ..< last).formatted(.interval.month(.abbreviated).day()))
        }
        let counted = looks.filter { !$0.isTransfer && $0.amount != nil }
        if let currency = counted.first?.currency, counted.allSatisfy({ $0.currency == currency }) {
            let total = counted.reduce(0) { $0 + ($1.amount ?? 0) }
            if let text = AgentLook(amount: total, currency: currency).amountText { parts.append(text) }
        }
        return parts
    }
}

struct AgentTile: View {
    let look: AgentLook
    var size: CGFloat = DM.tile

    var body: some View {
        if let emoji = look.emoji, let colour = look.colour {
            EmojiTile(emoji: emoji, colour: colour, size: size)
        } else {
            SymbolTile(symbol: look.symbol ?? "bolt", size: size)
        }
    }
}

/// An agent's own picture where its app is on this Mac. Otherwise a tile that tells it from the others, never a logo that
/// isn't Dime's to use.
struct AgentPicture: View {
    let name: String
    var size: CGFloat = 32

    private var icon: NSImage? {
        let bundleID = ["Claude Desktop": "com.anthropic.claudefordesktop", "Cursor": "com.todesktop.230313mzl4w4u92"][name]
        return bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    private var tile: (symbol: String, fill: Color, ink: Color) {
        switch name {
        case AgentApp.claudeCode.rawValue, AgentApp.claudeDesktop.rawValue: return ("terminal", Color(light: 0xD97757, dark: 0xD97757), .white)
        case AgentApp.codex.rawValue: return ("chevron.left.forwardslash.chevron.right", DM.ink, DM.inkReversed)
        case AgentApp.cursor.rawValue: return ("cursorarrow", DM.secondary, DM.background)
        default: return ("plus", DM.ink.opacity(0.09), DM.secondary)
        }
    }

    var body: some View {
        Group {
            if let icon {
                // macOS leaves a tenth clear on each side of an app's icon; without it, they'd look smaller than the tiles.
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: size * 1.22, height: size * 1.22)
            } else {
                let tile = self.tile
                RoundedRectangle(cornerRadius: size / 3.5, style: .continuous).fill(tile.fill)
                    .overlay(DimeIcon(tile.symbol, size: (size * 0.58).rounded()).fontWeight(.semibold).foregroundStyle(tile.ink))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Activity

struct AgentActivity: View {
    let onBack: () -> Void
    @ObservedObject private var changes = AgentChanges.shared
    @State private var search = ""
    @State private var shownAgent: UUID?
    @State private var opened: UUID?
    @State private var filterAnchor: NSView?
    @FocusState private var searchFocused: Bool

    private var days: [(day: Date, groups: [AgentChangeGroup])] {
        let text = search.trimmingCharacters(in: .whitespaces)
        let groups = AgentChangeGroup.groups(of: changes.history.filter { shownAgent == nil || $0.agentID == shownAgent }).filter { $0.matches(text) }
        var days: [(day: Date, groups: [AgentChangeGroup])] = []
        for group in groups {
            let day = Calendar.current.startOfDay(for: group.newest.date)
            if days.last?.day == day { days[days.count - 1].groups.append(group) } else { days.append((day, [group])) }
        }
        return days
    }

    /// Every agent in the history, also ones that were disconnected since.
    private var agentsInHistory: [(id: UUID, name: String)] {
        var seen = Set<UUID>()
        return changes.history.filter { seen.insert($0.agentID).inserted }.map { ($0.agentID, $0.agent) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                IconButton(symbol: "arrow.left", help: String(localized: "Back") + " (⌘[)", action: onBack)
                    .keyboardShortcut("[", modifiers: .command)
                    .accessibilityIdentifier("agentActivityBack")
                Text("Activity").dmText(.heading).foregroundStyle(DM.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if agentsInHistory.count > 1 {
                    IconButton(symbol: "line.3.horizontal.decrease", help: String(localized: "Filter"), isOn: shownAgent != nil) { if let filterAnchor { showFilter(from: filterAnchor) } }
                        .background(MenuAnchor(view: $filterAnchor))
                }
                SearchButton(text: $search, focus: $searchFocused).onExitCommand { search = "" }
            }
            .frame(height: DM.row)
            // The icons have 6 pt around them, and it's the icons that line up with the page.
            .padding(.horizontal, 40 - 6)
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let days = self.days
                    if days.isEmpty { empty.frame(maxWidth: .infinity).padding(.top, 120) }
                    ForEach(days, id: \.day) { day in
                        heading(day.day)
                        ForEach(day.groups) { group in
                            AgentChangeRowView(group: group, search: search.trimmingCharacters(in: .whitespaces), isOpen: opened == group.id) {
                                withAnimation(DMMotion.open) { opened = opened == group.id ? nil : group.id }
                            }
                        }
                    }
                }
                .padding(.horizontal, 40)
                .padding(.bottom, 24)
            }
            .dmScrollEdge()
        }
        #if DEBUG
        .onAppear {
            if CommandLine.arguments.contains("-demoOpenChange") { opened = AgentChangeGroup.groups(of: changes.history).first { $0.lines.count > 1 }?.id }
        }
        #endif
    }

    @ViewBuilder private var empty: some View {
        if search.isEmpty {
            EmptyState(symbol: "bolt", title: String(localized: "No changes yet"), message: String(localized: "What your agents change shows up here, and you can undo it.")) { EmptyView() }
        } else {
            EmptyState(symbol: "magnifyingglass", title: String(localized: "No results for “\(search)”"), message: "") { EmptyView() }
        }
    }

    private func heading(_ day: Date) -> some View {
        let calendar = Calendar.current
        let name = calendar.isDateInToday(day) ? String(localized: "Today") : (calendar.isDateInYesterday(day) ? String(localized: "Yesterday")
            : day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()).sentenceCased)
        return VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: name).dmText(.heading).foregroundStyle(DM.ink).accessibilityAddTraits(.isHeader)
            Rectangle().fill(DM.line).frame(height: 1)
        }
        .padding(.top, 16)
        .padding(.bottom, 4)
    }

    private func showFilter(from view: NSView) {
        popUpMenu([MenuEntry(title: String(localized: "All agents"), isOn: shownAgent == nil) { shownAgent = nil }, .separator]
            + agentsInHistory.map { agent in MenuEntry(title: agent.name, isOn: shownAgent == agent.id) { shownAgent = agent.id } }, below: view)
    }
}

private struct AgentChangeRowView: View {
    let group: AgentChangeGroup
    let search: String
    let isOpen: Bool
    let onOpen: () -> Void
    @ObservedObject private var changes = AgentChanges.shared
    @State private var isHovered = false
    @State private var showsAll = false
    @DMMetric private var height: CGFloat = 48
    private static let mostShown = 8
    /// A picture and a button of 28 in a row of 48 leave 10 above and below, so the row has as much at the sides.
    private static let inset: CGFloat = 10
    static let picture: CGFloat = 28

    var body: some View {
        let isGroup = group.lines.count > 1
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button { if isGroup { onOpen() } } label: {
                    HStack(spacing: 12) {
                        if isGroup { SymbolTile(symbol: group.symbol, size: Self.picture) } else { AgentTile(look: group.lines[0].item.look, size: Self.picture) }
                        VStack(alignment: .leading, spacing: 0) {
                            // As written, never as formatting: an agent may have chosen these words.
                            Text(verbatim: group.title.isolated).dmText(.body, .medium).foregroundStyle(DM.ink).lineLimit(1)
                            Text(verbatim: about).dmText(.detail).foregroundStyle(DM.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if isGroup {
                            DimeIcon("chevron.down", size: 12).foregroundStyle(DM.secondary).rotationEffect(.degrees(isOpen ? 180 : 0))
                                .opacity(isHovered || isOpen ? 1 : 0)
                        }
                    }
                    .frame(height: height)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(isGroup)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isGroup ? .isButton : [])
                .accessibilityValue(isGroup ? (isOpen ? Text("Open") : Text("Closed")) : Text(verbatim: ""))
                state(isUndone: group.isUndone, canUndo: group.entries.contains(where: changes.canUndo)) {
                    // Newest first, as they'd be undone by hand.
                    group.entries.forEach { changes.undo($0) }
                }
            }
            if isOpen, isGroup { lines }
        }
        .padding(.horizontal, Self.inset)
        .background(isHovered && !isOpen && isGroup ? DM.hover : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
        .dmCard(isOn: isOpen && isGroup)
        .padding(.horizontal, -Self.inset)
        .padding(.vertical, isOpen && isGroup ? 6 : 0)
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .onChange(of: isOpen) { _, isOpen in if !isOpen { showsAll = false } }
    }

    private var about: String {
        [group.newest.agent.isolated, group.newest.date.formatted(date: .omitted, time: .shortened), group.detail].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var lines: some View {
        let found = search.isEmpty ? group.lines : group.lines.filter { $0.item.matches(search) }
        // Found by its title or agent rather than by one of these.
        let lines = found.isEmpty ? group.lines : found
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(showsAll ? lines : Array(lines.prefix(Self.mostShown))) { line in
                AgentChangeLine(line: line)
            }
            if !showsAll, lines.count > Self.mostShown {
                MoreButton(count: lines.count - Self.mostShown) { withAnimation(DMMotion.open) { showsAll = true } }
            }
        }
        .padding(.leading, Self.picture + 12)
        // A line has 6 pt under its picture already.
        .padding(.bottom, Self.inset - 6)
    }
}

private struct MoreButton: View {
    let count: Int
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text("\(count) more").dmText(.body, .medium).foregroundStyle(isHovered ? DM.ink : DM.secondary).frame(height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
    }
}

/// Undo, or why not.
@MainActor @ViewBuilder
private func state(isUndone: Bool, canUndo: Bool, undo: @escaping () -> Void) -> some View {
    if isUndone {
        Text("Undone").dmText(.body).foregroundStyle(DM.secondary).lineLimit(1)
    } else if canUndo {
        Button("Undo", action: undo).buttonStyle(SecondaryButtonStyle()).fixedSize()
    } else {
        Text("Changed since").dmText(.body).foregroundStyle(DM.secondary).lineLimit(1)
    }
}

private struct AgentChangeLine: View {
    let line: AgentChangeGroup.Line
    @ObservedObject private var changes = AgentChanges.shared
    @State private var isHovered = false

    var body: some View {
        let item = line.item
        let isUndone = item.isUndone == true
        let offersUndo = !isUndone && changes.canUndo(item)
        HStack(spacing: 10) {
            AgentTile(look: item.look, size: 20)
            Text(verbatim: item.title.isolated).dmText(.body).foregroundStyle(DM.ink).lineLimit(1).layoutPriority(1)
            Text(verbatim: item.detail).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1)
            Spacer(minLength: 8)
            // Undo for just this one takes the date's place under the pointer, so nothing moves.
            ZStack(alignment: .trailing) {
                Group {
                    if isUndone {
                        Text("Undone")
                    } else if let date = item.look.date {
                        Text(date.formatted(.dateTime.month(.abbreviated).day()))
                    }
                }
                .dmText(.body).foregroundStyle(DM.secondary).lineLimit(1).fixedSize()
                .opacity(offersUndo && isHovered ? 0 : 1)
                if offersUndo {
                    Button("Undo") { changes.undo(line.entry, only: line.index) }.buttonStyle(SecondaryButtonStyle()).fixedSize()
                        .opacity(isHovered ? 1 : 0)
                        .allowsHitTesting(isHovered)
                }
            }
            if let amount = item.look.amountText {
                Text(verbatim: amount).dmText(.body, .medium).foregroundStyle(DM.ink).lineLimit(1).fixedSize().frame(minWidth: 84, alignment: .trailing)
            }
        }
        .frame(height: 32)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .contextMenu { if offersUndo { Button("Undo") { changes.undo(line.entry, only: line.index) } } }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text("Undo")) { changes.undo(line.entry, only: line.index) }
    }
}
