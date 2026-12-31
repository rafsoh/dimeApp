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

/// An agent's own picture where its app is on this Mac, or its first letter.
struct AgentPicture: View {
    let name: String
    var size: CGFloat = 32

    private var icon: NSImage? {
        let bundleID = ["Claude Desktop": "com.anthropic.claudefordesktop", "Cursor": "com.todesktop.230313mzl4w4u92"][name]
        return bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: size / 3.5, style: .continuous).fill(DM.ink)
                    .overlay(Text(verbatim: String(name.prefix(1))).dmFont(size: size * 0.5, weight: .semibold).foregroundStyle(DM.inkReversed))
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
                IconButton(symbol: "arrow.left", help: String(localized: "Back"), action: onBack)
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
            .padding(.horizontal, 40 - DM.rowInset)
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let days = self.days
                    if days.isEmpty { empty.frame(maxWidth: .infinity) }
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

    var body: some View {
        let isGroup = group.lines.count > 1
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button { if isGroup { onOpen() } } label: {
                    HStack(spacing: 12) {
                        if isGroup { SymbolTile(symbol: group.symbol) } else { AgentTile(look: group.lines[0].item.look) }
                        VStack(alignment: .leading, spacing: 0) {
                            // As written, never as formatting: an agent may have chosen these words.
                            Text(verbatim: group.title.isolated).dmText(.body, .medium).foregroundStyle(DM.ink).lineLimit(1)
                            Text(verbatim: about).dmText(.detail).foregroundStyle(DM.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                    }
                    .frame(height: height)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(isGroup)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isGroup ? .isButton : [])
                state(isUndone: group.isUndone, canUndo: group.entries.contains(where: changes.canUndo)) {
                    // Newest first, as they'd be undone by hand.
                    group.entries.forEach { changes.undo($0) }
                }
                .frame(minWidth: 100, alignment: .trailing)
            }
            if isOpen, isGroup { lines }
        }
        .padding(.horizontal, DM.rowInset)
        .background(isHovered && !isOpen && isGroup ? DM.hover : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
        .dmCard(isOn: isOpen && isGroup)
        .padding(.horizontal, -DM.rowInset)
        .padding(.vertical, isOpen && isGroup ? 6 : 0)
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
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
                Button { showsAll = true } label: {
                    Text("\(lines.count - Self.mostShown) more").dmText(.body, .medium).foregroundStyle(DM.secondary).frame(height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, DM.tile + 12)
        .padding(.bottom, 8)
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
        HStack(spacing: 10) {
            AgentTile(look: item.look, size: 20)
            Text(verbatim: item.title.isolated).dmText(.body).foregroundStyle(DM.ink).lineLimit(1).layoutPriority(1)
            Text(verbatim: item.detail).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1)
            Spacer(minLength: 8)
            if let date = item.look.date {
                Text(date.formatted(.dateTime.month(.abbreviated).day())).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1)
            }
            if let amount = item.look.amountText {
                Text(verbatim: amount).dmText(.body, .medium).foregroundStyle(DM.ink).lineLimit(1).frame(minWidth: 90, alignment: .trailing)
            }
            // Beside the whole row's own, one for just this shows only under the pointer.
            ZStack(alignment: .trailing) {
                if item.isUndone == true {
                    Text("Undone").dmText(.detail).foregroundStyle(DM.secondary).lineLimit(1)
                } else if isHovered {
                    state(isUndone: false, canUndo: changes.canUndo(item)) { changes.undo(line.entry, only: line.index) }
                }
            }
            .frame(width: 100, alignment: .trailing)
        }
        .frame(height: 32)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu { if changes.canUndo(item) { Button("Undo") { changes.undo(line.entry, only: line.index) } } }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text("Undo")) { changes.undo(line.entry, only: line.index) }
    }
}
