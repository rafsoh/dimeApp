//
//  AgentSettings.swift
//  DimeMac
//
//  Settings > Agents: each connected agent with how far it can go, one row that opens what they changed, and connecting
//  another.
//

import AppKit
import SwiftUI

struct AgentSettings: View {
    @ObservedObject private var changes = AgentChanges.shared
    @ObservedObject private var list = AgentList.shared
    @State private var showsActivity = false
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        ZStack(alignment: .top) {
            if showsActivity {
                AgentActivity { show(activity: false) }.transition(slide(from: 1))
            } else {
                SettingsPage {
                    if !list.agents.isEmpty || !changes.history.isEmpty {
                        SettingsGroup(title: "Agents") {
                            // Rows of 48 have 10 pt around their pictures. With the panel's own 6, less 4 is 12 at every edge.
                            VStack(spacing: 0) {
                                ForEach(list.agents) { AgentRow(agent: $0) }
                                if !changes.history.isEmpty {
                                    // This one is 40, so 4 above it keeps the pictures the same distance apart.
                                    ActivityRow(count: changes.history.reduce(0) { $0 + $1.items.count }) { show(activity: true) }.padding(.top, 4)
                                }
                            }
                            .padding(.top, -4)
                            .padding(.bottom, changes.history.isEmpty ? -4 : 0)
                        }
                    }
                    SettingsGroup(title: "Connect an Agent") { ConnectAgents().padding(.top, 6).padding(.bottom, -4) }
                }
                .transition(slide(from: -1))
            }
        }
        // An agent's connector notes each use from its own process.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in list.refresh() }
        #if DEBUG
        .onAppear {
            changes.fillDemo()
            let arguments = CommandLine.arguments
            if arguments.contains("-demoActivity") { showsActivity = true }
            // Settings opens behind the main window, and these are pictures of the whole screen.
            guard ["-demoLevels", "-demoConnect", "-demoFront"].contains(where: arguments.contains) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                NSApp.windows.first { $0.isVisible && $0.frame.width == 700 }?.makeKeyAndOrderFront(nil)
            }
        }
        #endif
    }

    private func show(activity: Bool) { withAnimation(DMMotion.popover) { showsActivity = activity } }

    /// The log comes in from the end and the tab from the start, a little way each.
    private func slide(from side: CGFloat) -> AnyTransition {
        let distance: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 16
        return .offset(x: side * distance * (direction == .rightToLeft ? -1 : 1)).combined(with: .opacity)
    }
}

/// Opens everything agents changed.
private struct ActivityRow: View {
    let count: Int
    let action: () -> Void
    @DMMetric private var height = DM.row
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                SymbolTile(symbol: "clock", size: 28)
                Text("Activity").dmText(.body, .medium).foregroundStyle(DM.ink)
                Spacer(minLength: 8)
                Text(count, format: .number).dmText(.body).foregroundStyle(DM.secondary)
                DimeIcon("chevron.right", size: 14).foregroundStyle(DM.secondary)
            }
            .frame(height: height)
            // 6 pt around the picture on every side, and as much from there to the panel's edge.
            .padding(.horizontal, 6)
            .background(isHovered ? DM.ink.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .contentShape(Rectangle())
            .padding(.horizontal, -6)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .accessibilityIdentifier("agentActivity")
    }
}

private struct AgentRow: View {
    let agent: ConnectedAgent
    @State private var showsLevels = false

    var body: some View {
        HStack(spacing: 12) {
            AgentPicture(name: agent.name, size: 28)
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
        .frame(minHeight: 48)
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
        .animation(DMMotion.hover, value: isHovered)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Connecting

/// The apps Dime can be added to. One that's connected is in the list above instead, once its last step has been read here.
private struct ConnectAgents: View {
    @ObservedObject private var list = AgentList.shared
    @State private var copied: String?
    @State private var failed: AgentApp?
    @State private var connectedHere: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("A connected agent can read your data. What it reads goes to the company that makes it.")
                .dmText(.detail).foregroundStyle(DM.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 8)
            if AgentSetup.isInTemporaryPlace {
                Text("Move Dime to your Applications folder first, so agents can find it.").dmText(.body).padding(.vertical, 8)
            } else {
                ForEach(AgentApp.allCases.filter { $0.isOffered && (connectedHere.contains($0.rawValue) || !isConnected($0)) }) { app in
                    let isConnected = self.isConnected(app)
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

    private func isConnected(_ app: AgentApp) -> Bool { list.agents.contains { $0.name == app.rawValue } }

    private func row(_ name: String, detail: String?, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: 12) {
            AgentPicture(name: name, size: 28)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: name).dmText(.body, .medium).foregroundStyle(DM.ink)
                if let detail { Text(verbatim: detail).dmText(.detail).foregroundStyle(DM.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.vertical, 6)
            Spacer(minLength: 8)
            button().fixedSize()
        }
        .frame(minHeight: 48)
    }

    private func connect(_ app: AgentApp) {
        connectedHere.insert(app.rawValue)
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
        connectedHere.insert(name)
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
