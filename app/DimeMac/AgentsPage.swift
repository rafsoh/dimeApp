//
//  AgentsPage.swift
//  DimeMac
//
//  The Agents page: each connected agent with how far it can go, and everything they changed, by day. What an agent did in
//  one go is one row that opens in place, like a transaction in the Log, with Undo for all of it or for one thing in it.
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
        let lines = lines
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
        let lines = lines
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

// MARK: - Page

struct AgentsPage: View {
    @ObservedObject private var changes = AgentChanges.shared
    @ObservedObject private var list = AgentList.shared
    @EnvironmentObject private var model: MacModel
    @State private var search = ""
    @State private var shownAgent: UUID?
    @State private var opened: UUID?
    @State private var isConnecting = false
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
            PageBar {
                PageTitle(title: "Agents")
            } trailing: {
                if agentsInHistory.count > 1 {
                    IconButton(symbol: "line.3.horizontal.decrease", help: String(localized: "Filter"), isOn: shownAgent != nil) { if let filterAnchor { showFilter(from: filterAnchor) } }
                        .background(MenuAnchor(view: $filterAnchor))
                }
                if !changes.history.isEmpty { SearchButton(text: $search, focus: $searchFocused).onExitCommand { search = "" } }
                Button { isConnecting = true } label: {
                    HStack(spacing: 5) {
                        DimeIcon("plus", size: 13)
                        Text("Connect")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .fixedSize()
                .accessibilityIdentifier("connectAgent")
            }
            GeometryReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12)], spacing: 12) {
                            ForEach(list.agents) { AgentCard(agent: $0) }
                        }
                        .padding(.horizontal, -DM.rowInset)
                        let days = days
                        if days.isEmpty { empty }
                        ForEach(days, id: \.day) { day in
                            heading(day.day)
                            ForEach(day.groups) { group in
                                AgentChangeRowView(group: group, search: search.trimmingCharacters(in: .whitespaces), isOpen: opened == group.id, width: proxy.size.width - DM.pageMargin * 2) {
                                    withAnimation(DMMotion.open) { opened = opened == group.id ? nil : group.id }
                                }
                            }
                        }
                    }
                    .padding(.top, 8)
                    .padding(.horizontal, DM.pageMargin)
                    .padding(.bottom, 32)
                }
            }
        }
        .sheet(isPresented: $isConnecting) { ConnectAgentSheet() }
        // An agent's connector notes each use from its own process.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in list.refresh() }
        #if DEBUG
        .onAppear {
            changes.fillDemo()
            if CommandLine.arguments.contains("-demoOpenChange") { opened = AgentChangeGroup.groups(of: changes.history).first { $0.lines.count > 1 }?.id }
            if CommandLine.arguments.contains("-demoConnectSheet") { isConnecting = true }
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
        .padding(.top, 24)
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
    let width: CGFloat
    let onOpen: () -> Void
    @ObservedObject private var changes = AgentChanges.shared
    @State private var isHovered = false
    @State private var showsAll = false
    @DMMetric private var height = DM.row
    private static let mostShown = 8

    var body: some View {
        let isGroup = group.lines.count > 1
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button { if isGroup { onOpen() } } label: {
                    HStack(spacing: 12) {
                        if isGroup { SymbolTile(symbol: group.symbol) } else { AgentTile(look: group.lines[0].item.look) }
                        // As written, never as formatting: an agent may have chosen these words.
                        Text(verbatim: group.title.isolated).dmText(.body, .medium).foregroundStyle(DM.ink).lineLimit(1).layoutPriority(1)
                        Text(verbatim: group.detail).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1)
                        Spacer(minLength: 8)
                        if width >= 620 { Text(verbatim: group.newest.agent).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1).frame(width: 110, alignment: .leading) }
                        if width >= 520 {
                            Text(group.newest.date.formatted(date: .omitted, time: .shortened)).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1).frame(width: 76, alignment: .leading)
                        }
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

    private var lines: some View {
        let found = search.isEmpty ? group.lines : group.lines.filter { $0.item.matches(search) }
        // Found by its title or agent rather than by one of these.
        let lines = found.isEmpty ? group.lines : found
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(showsAll ? lines : Array(lines.prefix(Self.mostShown))) { line in
                AgentChangeLine(line: line, showsDate: width >= 520)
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
    let showsDate: Bool
    @ObservedObject private var changes = AgentChanges.shared
    @State private var isHovered = false

    var body: some View {
        let item = line.item
        HStack(spacing: 10) {
            AgentTile(look: item.look, size: 20)
            Text(verbatim: item.title.isolated).dmText(.body).foregroundStyle(DM.ink).lineLimit(1).layoutPriority(1)
            Text(verbatim: item.detail).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1)
            Spacer(minLength: 8)
            if showsDate, let date = item.look.date {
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

// MARK: - Agents

private struct AgentCard: View {
    let agent: ConnectedAgent
    @State private var showsLevels = false

    var body: some View {
        HStack(spacing: 12) {
            AgentPicture(name: agent.name)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: agent.name).dmText(.body, .medium).foregroundStyle(DM.ink).lineLimit(1)
                Text(verbatim: AgentAccess.lastUsed(agent).map { String(localized: "Last used \($0.formatted(.relative(presentation: .named)))") } ?? String(localized: "Not used yet"))
                    .dmText(.detail).foregroundStyle(DM.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { showsLevels = true } label: {
                HStack(spacing: 6) {
                    Text(verbatim: agent.level.name)
                    DimeIcon("chevron.down", size: 12).foregroundStyle(DM.secondary)
                }
            }
            .buttonStyle(SecondaryButtonStyle())
            .fixedSize()
            .floatingPanel(isPresented: $showsLevels, alignsTrailing: true) { AgentLevels(agent: agent) { showsLevels = false } }
            .accessibilityIdentifier("agentLevel-\(agent.name)")
        }
        .padding(DM.panelInset)
        .background(DM.panel, in: RoundedRectangle(cornerRadius: DM.panelRadius, style: .continuous))
        #if DEBUG
        .onAppear {
            if CommandLine.arguments.contains("-demoLevels"), agent.name == "Claude Code" { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { showsLevels = true } }
        }
        #endif
    }
}

private struct AgentLevels: View {
    let agent: ConnectedAgent
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(AgentLevel.allCases, id: \.self) { level in
                AgentLevelRow(title: level.name, detail: level.explanation, isOn: agent.level == level) {
                    AgentAccess.setLevel(level, for: agent)
                    onDone()
                }
            }
            Rectangle().fill(DM.line).frame(height: 1).padding(.horizontal, 8).padding(.vertical, 5)
            AgentLevelRow(title: String(localized: "Disconnect"), detail: nil, isOn: false, colour: DM.over) {
                AgentAccess.remove(agent)
                onDone()
            }
        }
        .padding(6)
        .frame(width: 320)
    }
}

private struct AgentLevelRow: View {
    let title: String
    let detail: String?
    let isOn: Bool
    var colour = DM.ink
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                DimeIcon("checkmark", size: 14).foregroundStyle(DM.ink).opacity(isOn ? 1 : 0).padding(.top, 3)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: title).dmText(.body, .medium).foregroundStyle(colour)
                    if let detail { Text(verbatim: detail).dmText(.detail).foregroundStyle(DM.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(isHovered ? DMFloating.highlight : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Connecting

struct ConnectAgentSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Connect an Agent").dmText(.heading)
            ConnectAgents().padding(.top, 4)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
            }
            .padding(.top, 12)
        }
        .dmSheet(width: 460)
    }
}

/// The apps Dime can be added to, on the sheet and in Settings.
struct ConnectAgents: View {
    @ObservedObject private var list = AgentList.shared
    @State private var copied: String?
    @State private var failed: AgentApp?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("A connected agent can read your data. What it reads goes to the company that makes it.")
                .dmText(.detail).foregroundStyle(DM.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 8)
            if AgentSetup.isInTemporaryPlace {
                Text("Move Dime to your Applications folder first, so agents can find it.").dmText(.body).padding(.vertical, 8)
            } else {
                ForEach(AgentApp.allCases.filter(\.isOffered)) { app in
                    let isConnected = list.agents.contains { $0.name == app.rawValue }
                    row(app.rawValue, detail: failed == app ? String(localized: "Dime couldn’t change its settings file. Copy them and add them yourself.")
                        : (isConnected ? String(localized: "Connected. Start a new session to use it.") : nil)) {
                        if failed == app || copied == app.rawValue {
                            let hasCommand = app.command(key: "") != nil
                            Button(copied == app.rawValue ? "Copied" : (hasCommand ? "Copy Command" : "Copy Settings")) {
                                copy(app.rawValue) { app.command(key: $0) ?? AgentSetup.settings(key: $0) }
                            }
                            .buttonStyle(SecondaryButtonStyle())
                        } else if isConnected {
                            DimeIcon("checkmark", size: 16).foregroundStyle(DM.secondary)
                        } else {
                            Button("Connect") { connect(app) }.buttonStyle(SecondaryButtonStyle())
                                .accessibilityIdentifier("connect-\(app.rawValue)")
                        }
                    }
                }
                let other = String(localized: "Other app")
                row(other, detail: String(localized: "For apps that take MCP settings as JSON, such as Claude Desktop.")) {
                    Button(copied == other ? "Copied" : "Copy Settings") { copy(other) { AgentSetup.settings(key: $0) } }.buttonStyle(SecondaryButtonStyle())
                }
            }
        }
        #if DEBUG
        .task {
            guard CommandLine.arguments.contains("-demoConnect") else { return }
            try? await Task.sleep(for: .seconds(3))
            connect(.claudeCode)
            print("DEMO CONNECT failed \(failed?.rawValue ?? "none")")
            fflush(stdout)
        }
        #endif
    }

    private func row(_ name: String, detail: String?, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: 12) {
            AgentPicture(name: name)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: name).dmText(.body, .medium).foregroundStyle(DM.ink)
                if let detail { Text(verbatim: detail).dmText(.detail).foregroundStyle(DM.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            button().fixedSize()
        }
        .frame(minHeight: 48)
    }

    private func connect(_ app: AgentApp) {
        failed = nil
        guard app.file != nil else {
            let key = AgentAccess.makeKey()
            guard let link = AgentSetup.cursorLink(key: key), NSWorkspace.shared.open(link) else { return failed = app }
            AgentAccess.connect(app.rawValue, key: key)
            return
        }
        do { _ = try AgentSetupFile.connect(app) } catch { failed = app }
    }

    private func copy(_ name: String, _ text: (String) -> String) {
        let key = AgentAccess.makeKey()
        AgentAccess.connect(name, key: key)
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text(key), forType: .string)
        // It has a key in it: clipboard managers that know this type don't keep it.
        board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        copied = name
        failed = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if copied == name { copied = nil } }
    }
}
