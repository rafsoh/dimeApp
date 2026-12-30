//
//  AgentSettings.swift
//  DimeMac
//
//  Settings > Agents: which AI agents can read Dime, and connecting another.
//

import AppKit
import SwiftUI

struct AgentSettings: View {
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
                Text("Agents on this Mac can read your transactions, accounts and budgets, but not change them. What they read goes to the company behind the agent.")
                    .dmText(.detail).foregroundStyle(DM.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                if agents.isEmpty {
                    SettingsRow(title: "No agents yet") { EmptyView() }
                }
                ForEach(agents) { agent in
                    SettingsRow(title: agent.name, detail: use(of: agent)) {
                        Button("Remove") {
                            AgentAccess.remove(agent)
                            agents = AgentAccess.agents
                        }
                        .buttonStyle(SecondaryButtonStyle(destructive: true))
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
        }
        // The connector notes each use from its own process.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in agents = AgentAccess.agents }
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
