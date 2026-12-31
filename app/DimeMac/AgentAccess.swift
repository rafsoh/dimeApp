//
//  AgentAccess.swift
//  DimeMac
//
//  Which AI agents may read Dime, and which may add and edit too. Each gets its own key, made in Settings and kept in that agent's settings, so one can
//  be removed without the others. Dime keeps only the key's hash, on this Mac only.
//

import AppKit
import Combine
import CryptoKit
import Foundation

/// How far an agent can go. Only the person changes it, in Dime.
enum AgentLevel: CaseIterable {
    case read
    /// Small changes happen straight away. Bigger ones wait for a yes.
    case ask
    /// Never asks.
    case full

    var name: String {
        switch self {
        case .read: return String(localized: "Read Only")
        case .ask: return String(localized: "Ask First")
        case .full: return String(localized: "Full Access")
        }
    }

    var explanation: String {
        switch self {
        case .read: return String(localized: "Can look, but can’t change anything.")
        case .ask: return String(localized: "Makes small changes on its own. Asks you before deleting, budgets or many changes at once.")
        case .full: return String(localized: "Works on its own and never asks. You can undo what it changes.")
        }
    }
}

struct ConnectedAgent: Codable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let keyHash: String
    /// Whether it can make changes. Not until the person says so.
    var canWrite: Bool?
    /// Whether bigger changes happen without a yes too.
    var neverAsks: Bool?

    var level: AgentLevel {
        get { canWrite != true ? .read : (neverAsks == true ? .full : .ask) }
        set {
            canWrite = newValue != .read
            neverAsks = newValue == .full
        }
    }
}

/// The agents as the app's windows show them.
@MainActor
final class AgentList: ObservableObject {
    static let shared = AgentList()
    @Published private(set) var agents = AgentAccess.agents

    func refresh() { agents = AgentAccess.agents }
}

enum AgentAccess {
    /// The environment variable an agent passes its key in: unlike an argument, it isn't in every list of processes.
    static let keyVariable = "DIME_KEY"
    static let agentsKey = "macAgents"
    private static let lastUsedPrefix = "macAgentLastUsed."

    /// The agents as saved. Never from a launch argument: UserDefaults puts those first, so whoever starts the connector
    /// could otherwise bring a list of its own. Read again each time, so removing one works at once.
    static var agents: [ConnectedAgent] {
        if MacDemo.isRequested { return CommandLine.arguments.contains("-demoAgents") ? demo : [] }
        guard let bundleID = Bundle.main.bundleIdentifier else { return [] }
        CFPreferencesAppSynchronize(bundleID as CFString)
        let saved = CFPreferencesCopyValue(agentsKey as CFString, bundleID as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return (saved as? Data).flatMap { try? JSONDecoder().decode([ConnectedAgent].self, from: $0) } ?? []
    }

    private static func save(_ agents: [ConnectedAgent]) {
        if MacDemo.isRequested { demo = agents } else { UserDefaults.standard.set(try? JSONEncoder().encode(agents), forKey: agentsKey) }
        DispatchQueue.main.async { AgentList.shared.refresh() }
    }

    nonisolated(unsafe) private static var demo = [
        ConnectedAgent(id: UUID(), name: "Claude Code", keyHash: "demo-write", canWrite: true), ConnectedAgent(id: UUID(), name: "Codex", keyHash: "demo-full", canWrite: true, neverAsks: true),
        ConnectedAgent(id: UUID(), name: "Cursor", keyHash: "demo"),
    ].filter { $0.name != "Claude Code" || !CommandLine.arguments.contains("-demoConnect") }

    static func agent(withKey key: String) -> ConnectedAgent? {
        guard !key.isEmpty else { return nil }
        // The demo has only made-up data, in memory.
        if MacDemo.isRequested { return demo.first { $0.keyHash == key } }
        let hash = hash(key)
        return agents.first { $0.keyHash == hash }
    }

    static func makeKey() -> String {
        "dime_" + SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.map { String(format: "%02x", $0) }.joined()
    }

    /// Lets an agent in with this key, which can't be read again. One already connected under this name is replaced, so
    /// its old key stops working, but keeps how far it can go.
    static func connect(_ name: String, key: String) {
        let replaced = agents.filter { $0.name == name }
        replaced.forEach(forgetUse)
        var agent = ConnectedAgent(id: UUID(), name: name, keyHash: hash(key))
        agent.level = replaced.first?.level ?? .ask
        save(agents.filter { $0.name != name } + [agent])
    }

    static func setLevel(_ level: AgentLevel, for agent: ConnectedAgent) {
        save(agents.map { saved in
            var saved = saved
            if saved.id == agent.id { saved.level = level }
            return saved
        })
    }

    static func remove(_ agent: ConnectedAgent) {
        forgetUse(agent)
        save(agents.filter { $0.id != agent.id })
    }

    private static func hash(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Last used

    // Kept apart from the list, so the connector never writes who has access.
    static func noteUse(by agent: ConnectedAgent) {
        guard !MacDemo.isRequested else { return }
        UserDefaults.standard.set(Date.now, forKey: lastUsedPrefix + agent.id.uuidString)
    }

    static func lastUsed(_ agent: ConnectedAgent) -> Date? {
        if MacDemo.isRequested { return agent.canWrite == true ? .now.addingTimeInterval(-150) : nil }
        return UserDefaults.standard.object(forKey: lastUsedPrefix + agent.id.uuidString) as? Date
    }

    private static func forgetUse(_ agent: ConnectedAgent) {
        UserDefaults.standard.removeObject(forKey: lastUsedPrefix + agent.id.uuidString)
    }
}

/// How each agent is told about Dime.
enum AgentSetup {
    /// This app's executable, started with `--mcp`.
    static var executable: String { Bundle.main.executablePath ?? "/Applications/Dime.app/Contents/MacOS/Dime" }

    /// Opened straight from a download, macOS runs Dime from a temporary place that's gone after it quits.
    static var isInTemporaryPlace: Bool { Bundle.main.bundlePath.contains("/AppTranslocation/") }

    /// Removing first replaces an earlier key; it says so when there was none, which is hidden.
    static func claudeCommand(key: String) -> String {
        "claude mcp remove --scope user dime >/dev/null 2>&1; claude mcp add --env \(AgentAccess.keyVariable)=\(key) --scope user dime -- \(quoted(executable)) \(AgentConnector.argument)"
    }

    static func codexCommand(key: String) -> String {
        "codex mcp remove dime >/dev/null 2>&1; codex mcp add dime --env \(AgentAccess.keyVariable)=\(key) -- \(quoted(executable)) \(AgentConnector.argument)"
    }

    /// Cursor's own link for adding a server, which it asks about before adding.
    static func cursorLink(key: String) -> URL? {
        guard let config = json(server(key: key), options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        var components = URLComponents()
        components.scheme = "cursor"
        components.host = "anysphere.cursor-deeplink"
        components.path = "/mcp/install"
        components.queryItems = [URLQueryItem(name: "name", value: "dime"), URLQueryItem(name: "config", value: Data(config.utf8).base64EncodedString())]
        // A plus would be read as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    static func settings(key: String) -> String {
        json(["mcpServers": ["dime": server(key: key)]], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) ?? ""
    }

    static func server(key: String) -> [String: Any] {
        ["command": executable, "args": [AgentConnector.argument], "env": [AgentAccess.keyVariable: key]]
    }

    static func json(_ object: [String: Any], options: JSONSerialization.WritingOptions) -> String? {
        (try? JSONSerialization.data(withJSONObject: object, options: options)).map { String(decoding: $0, as: UTF8.self) }
    }

    private static func quoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
