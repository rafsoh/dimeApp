//
//  AgentAccess.swift
//  DimeMac
//
//  Which AI agents may read Dime, and which may add and edit too. Each gets its own key, made in Settings and kept in that agent's settings, so one can
//  be removed without the others. Dime keeps only the key's hash, on this Mac only.
//

import CryptoKit
import Foundation

struct ConnectedAgent: Codable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let keyHash: String
    /// Whether it can add and edit. Not until the person says so.
    var canWrite: Bool?
}

enum AgentAccess {
    /// The environment variable an agent passes its key in: unlike an argument, it isn't in every list of processes.
    static let keyVariable = "DIME_KEY"
    static let agentsKey = "macAgents"
    private static let lastUsedPrefix = "macAgentLastUsed."

    /// The agents as saved. Never from a launch argument: UserDefaults puts those first, so whoever starts the connector
    /// could otherwise bring a list of its own. Read again each time, so removing one works at once.
    static var agents: [ConnectedAgent] {
        if MacDemo.isRequested { return demo.filter { _ in CommandLine.arguments.contains("-demoAgents") } }
        guard let bundleID = Bundle.main.bundleIdentifier else { return [] }
        CFPreferencesAppSynchronize(bundleID as CFString)
        let saved = CFPreferencesCopyValue(agentsKey as CFString, bundleID as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return (saved as? Data).flatMap { try? JSONDecoder().decode([ConnectedAgent].self, from: $0) } ?? []
    }

    private static func save(_ agents: [ConnectedAgent]) {
        guard !MacDemo.isRequested else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(agents), forKey: agentsKey)
    }

    private static let demo = [ConnectedAgent(id: UUID(), name: "Codex", keyHash: "demo"), ConnectedAgent(id: UUID(), name: "Claude Code", keyHash: "demo-write", canWrite: true)]

    static func agent(withKey key: String) -> ConnectedAgent? {
        guard !key.isEmpty else { return nil }
        // The demo has only made-up data, in memory.
        if MacDemo.isRequested, key == "demo" || key == "demo-write" { return demo[key == "demo-write" ? 1 : 0] }
        let hash = hash(key)
        return agents.first { $0.keyHash == hash }
    }

    /// Lets an agent in and returns its key, which can't be read again. One already connected under this name is
    /// replaced, so its old key stops working.
    static func connect(_ name: String) -> String {
        let key = "dime_" + SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.map { String(format: "%02x", $0) }.joined()
        let replaced = agents.filter { $0.name == name }
        replaced.forEach(forgetUse)
        save(agents.filter { $0.name != name } + [ConnectedAgent(id: UUID(), name: name, keyHash: hash(key))])
        return key
    }

    static func setCanWrite(_ canWrite: Bool, for agent: ConnectedAgent) {
        save(agents.map { saved in
            var saved = saved
            if saved.id == agent.id { saved.canWrite = canWrite }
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
        UserDefaults.standard.object(forKey: lastUsedPrefix + agent.id.uuidString) as? Date
    }

    private static func forgetUse(_ agent: ConnectedAgent) {
        UserDefaults.standard.removeObject(forKey: lastUsedPrefix + agent.id.uuidString)
    }
}

/// How each agent is told about Dime.
enum AgentSetup {
    /// This app's executable, started with `--mcp`.
    private static var executable: String { Bundle.main.executablePath ?? "/Applications/Dime.app/Contents/MacOS/Dime" }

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

    private static func server(key: String) -> [String: Any] {
        ["command": executable, "args": [AgentConnector.argument], "env": [AgentAccess.keyVariable: key]]
    }

    private static func json(_ object: [String: Any], options: JSONSerialization.WritingOptions) -> String? {
        (try? JSONSerialization.data(withJSONObject: object, options: options)).map { String(decoding: $0, as: UTF8.self) }
    }

    private static func quoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
