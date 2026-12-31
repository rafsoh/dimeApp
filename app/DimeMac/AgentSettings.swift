//
//  AgentSettings.swift
//  DimeMac
//
//  Settings > Agents: which AI agents can use Dime, what each may do, connecting another, and what they changed.
//

import AppKit
import SwiftUI

struct AgentSettings: View {
    @ObservedObject private var changes = AgentChanges.shared
    @State private var agents = AgentAccess.agents
    /// The row whose text was just copied.
    @State private var copied: String?

    private static let claude = "Claude Code"
    private static let codex = "Codex"
    private static let cursor = "Cursor"

    private var hasCursor: Bool {
        URL(string: "cursor://").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) } != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            SettingsGroup(title: "Connected agents") {
                Text("Agents read your transactions, accounts and budgets. The ones you allow can also make changes. Dime asks you first about bigger ones, such as deleting. What they read goes to the company behind the agent.")
                    .dmText(.detail).foregroundStyle(DM.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                if agents.isEmpty {
                    SettingsRow(title: "No agents yet") { EmptyView() }
                }
                ForEach(agents) { agent in
                    SettingsRow(title: agent.name, detail: use(of: agent)) {
                        HStack(spacing: 8) {
                            MenuField(options: [(false, String(localized: "Can read")), (true, String(localized: "Can read and edit"))],
                                      selection: Binding(get: { agent.canWrite == true }, set: {
                                          AgentAccess.setCanWrite($0, for: agent)
                                          agents = AgentAccess.agents
                                      }))
                                .fixedSize()
                            Button("Remove") {
                                AgentAccess.remove(agent)
                                agents = AgentAccess.agents
                            }
                            .buttonStyle(SecondaryButtonStyle(destructive: true))
                            // Otherwise a long permission cuts it off.
                            .fixedSize()
                        }
                    }
                }
            }
            SettingsGroup(title: "Connect an agent") {
                if AgentSetup.isInTemporaryPlace {
                    SettingsRow(title: "Move Dime to your Applications folder first, so agents can find it.") { EmptyView() }
                } else {
                    let terminal = String(localized: "Paste it in Terminal, then start a new session.")
                    row(Self.claude, detail: terminal, button: "Copy Command") { copy(AgentSetup.claudeCommand(key: $0)) }
                    row(Self.codex, detail: terminal, button: "Copy Command") { copy(AgentSetup.codexCommand(key: $0)) }
                    if hasCursor {
                        SettingsRow(title: Self.cursor) {
                            Button("Add to Cursor") {
                                if let link = AgentSetup.cursorLink(key: connect(Self.cursor)) { NSWorkspace.shared.open(link) }
                            }
                            .buttonStyle(SecondaryButtonStyle())
                        }
                    }
                    row(String(localized: "Other app"), detail: String(localized: "For apps that take MCP settings as JSON, such as Claude Desktop."), button: "Copy Settings") {
                        copy(AgentSetup.settings(key: $0))
                    }
                }
            }
            if !changes.history.isEmpty {
                SettingsGroup(title: "Changes by agents") {
                    ForEach(changes.history.prefix(30)) { change($0) }
                }
            }
        }
        #if DEBUG
        .onAppear { changes.fillDemo() }
        #endif
        // The connector notes each use from its own process.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in agents = AgentAccess.agents }
    }

    private func change(_ entry: AgentHistoryEntry) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                // As written, never as formatting: an agent chose these words.
                ForEach(entry.items.prefix(10), id: \.transaction) { item in
                    Text(verbatim: "\(item.title.isolated)  \(item.detail)").dmText(.body).lineLimit(2)
                }
                if entry.items.count > 10 {
                    Text("\(entry.items.count - 10) more").dmText(.detail).foregroundStyle(DM.secondary)
                }
                let action = name(of: entry)
                Text(verbatim: "\(entry.agent) · \(action) · \(entry.date.formatted(.relative(presentation: .named)))")
                    .dmText(.detail).foregroundStyle(DM.secondary)
            }
            .padding(.vertical, 8)
            Spacer(minLength: 16)
            if entry.isUndone {
                Text("Undone").dmText(.detail).foregroundStyle(DM.secondary)
            } else if changes.canUndo(entry) {
                Button("Undo") { changes.undo(entry) }.buttonStyle(SecondaryButtonStyle())
            } else {
                Text("Changed since").dmText(.detail).foregroundStyle(DM.secondary)
            }
        }
        .frame(minHeight: DM.row)
    }

    private func name(of entry: AgentHistoryEntry) -> String {
        switch entry.action {
        case .add: return String(localized: "Added")
        case .delete, .deleteBudget: return String(localized: "Deleted")
        case .stop: return String(localized: "Stop Recurring")
        case .edit: return String(localized: "Edited")
        case .setBudget, .setGoal, .setDebt:
            return entry.items.contains { $0.kept?.contains { $0.before == nil } == true } ? String(localized: "Added") : String(localized: "Edited")
        }
    }

    private func row(_ name: String, detail: String, button: LocalizedStringKey, copyWithKey: @escaping (String) -> Void) -> some View {
        SettingsRow(title: name, detail: detail) {
            Button(copied == name ? "Copied" : button) {
                copyWithKey(connect(name))
                copied = name
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if copied == name { copied = nil } }
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    private func connect(_ name: String) -> String {
        let key = AgentAccess.connect(name)
        agents = AgentAccess.agents
        return key
    }

    private func use(of agent: ConnectedAgent) -> String {
        guard let date = AgentAccess.lastUsed(agent) else { return String(localized: "Not used yet") }
        return String(localized: "Last used \(date.formatted(.relative(presentation: .named)))")
    }

    private func copy(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        // It has a key in it: clipboard managers that know this type don't keep it.
        board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
    }
}
