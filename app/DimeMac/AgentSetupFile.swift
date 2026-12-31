//
//  AgentSetupFile.swift
//  DimeMac
//
//  Connects an agent by adding Dime to that agent's own settings file, so nothing has to be copied. Dime is sandboxed: it
//  can only open the file the person picks, so macOS shows it, already chosen, and they click Connect. Only Dime's own
//  entry is added or replaced; everything else in the file stays exactly as it is, down to the spaces.
//

import AppKit
import Foundation

enum AgentApp: String, CaseIterable, Identifiable {
    case claudeCode = "Claude Code"
    case codex = "Codex"
    case cursor = "Cursor"
    case claudeDesktop = "Claude Desktop"

    var id: String { rawValue }

    /// Nil for one that adds Dime through a link.
    var file: String? {
        switch self {
        case .claudeCode: return ".claude.json"
        case .codex: return ".codex/config.toml"
        case .claudeDesktop: return "Library/Application Support/Claude/claude_desktop_config.json"
        case .cursor: return nil
        }
    }

    /// The command that does the same.
    func command(key: String) -> String? {
        switch self {
        case .claudeCode: return AgentSetup.claudeCommand(key: key)
        case .codex: return AgentSetup.codexCommand(key: key)
        case .cursor, .claudeDesktop: return nil
        }
    }

    /// Command line tools can't be looked for from the sandbox, so those are always offered.
    @MainActor var isOffered: Bool {
        switch self {
        case .claudeCode, .codex: return true
        case .cursor: return URL(string: "cursor://").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) } != nil
        case .claudeDesktop: return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") != nil
        }
    }
}

enum AgentSetupFile {
    struct Problem: Error {}

    /// The person's home folder. The one the sandbox gives is Dime's own.
    static var home: URL {
        guard let entry = getpwuid(getuid()), let path = entry.pointee.pw_dir else { return FileManager.default.homeDirectoryForCurrentUser }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }

    /// Shows the file and adds Dime to it. False when the person changed their mind.
    @MainActor static func connect(_ app: AgentApp) throws -> Bool {
        guard let path = app.file else { return false }
        let file = home.appendingPathComponent(path)
        let panel = NSOpenPanel()
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true
        panel.directoryURL = file
        panel.message = String(localized: "Click Connect to add Dime to \(app.rawValue)’s settings.")
        panel.prompt = String(localized: "Connect")
        let only = OnlyFile(name: file.lastPathComponent)
        panel.delegate = only
        #if DEBUG
        // `-demoConnect` clicks it, for the check on a Mac no one is at.
        if CommandLine.arguments.contains("-demoConnect") { DispatchQueue.main.asyncAfter(deadline: .now() + 8) { panel.ok(nil) } }
        #endif
        let answer = withExtendedLifetime(only) { panel.runModal() }
        guard answer == .OK, let chosen = panel.url else { return false }

        let isScoped = chosen.startAccessingSecurityScopedResource()
        defer { if isScoped { chosen.stopAccessingSecurityScopedResource() } }
        let key = AgentAccess.makeKey()
        guard let text = String(data: try Data(contentsOf: chosen), encoding: .utf8) else { throw Problem() }
        let edited = Data(try (app == .codex ? toml(text, key: key) : json(text, key: key)).utf8)
        // Into the file itself, so what links to it, and who may read it, stay as they are.
        let handle = try FileHandle(forUpdating: chosen)
        defer { try? handle.close() }
        try handle.write(contentsOf: edited)
        try handle.truncate(atOffset: UInt64(edited.count))
        AgentAccess.connect(app.rawValue, key: key)
        return true
    }

    private final class OnlyFile: NSObject, NSOpenSavePanelDelegate {
        let name: String
        init(name: String) { self.name = name }

        func panel(_ sender: Any, shouldEnable url: URL) -> Bool { url.hasDirectoryPath || url.lastPathComponent == name }
    }

    // MARK: JSON

    /// `text` with Dime among its `mcpServers`.
    static func json(_ text: String, key: String) throws -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{}" : text
        let server = AgentSetup.server(key: key)
        guard var wanted = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let entry = AgentSetup.json(server, options: [.sortedKeys, .withoutEscapingSlashes]) else { throw Problem() }
        var servers: [String: Any] = [:]
        if let present = wanted["mcpServers"] {
            guard let present = present as? [String: Any] else { throw Problem() }
            servers = present
        }
        servers["dime"] = server
        wanted["mcpServers"] = servers

        var bytes = Array(text.utf8)
        guard let start = bytes.firstIndex(of: UInt8(ascii: "{")) else { throw Problem() }
        let top = try members(of: bytes, at: start)
        if let list = top.last(where: { $0.key == "mcpServers" })?.value {
            let present = try members(of: bytes, at: list.lowerBound)
            if let dime = present.last(where: { $0.key == "dime" })?.value {
                bytes.replaceSubrange(dime, with: Array(entry.utf8))
            } else {
                bytes.insert(contentsOf: Array("\n    \"dime\": \(entry)\(present.isEmpty ? "\n  " : ",")".utf8), at: list.lowerBound + 1)
            }
        } else {
            bytes.insert(contentsOf: Array("\n  \"mcpServers\": {\n    \"dime\": \(entry)\n  }\(top.isEmpty ? "\n" : ",")".utf8), at: start + 1)
        }

        // Nothing is written unless the result says exactly what was meant.
        guard let made = try JSONSerialization.jsonObject(with: Data(bytes)) as? NSDictionary, made.isEqual(wanted as NSDictionary) else { throw Problem() }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Each key of the object that starts at `start`, and where its value is. The text is known to be valid JSON.
    private static func members(of bytes: [UInt8], at start: Int) throws -> [(key: String, value: Range<Int>)] {
        var found: [(key: String, value: Range<Int>)] = []
        var index = start + 1

        func skipSpace() { while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 } }
        func skipString() {
            index += 1
            while index < bytes.count, bytes[index] != UInt8(ascii: "\"") { index += bytes[index] == UInt8(ascii: "\\") ? 2 : 1 }
            index += 1
        }
        func skipValue() {
            var depth = 0
            while index < bytes.count {
                switch bytes[index] {
                case UInt8(ascii: "\""): skipString(); continue
                case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    if depth == 0 { return }
                    depth -= 1
                case UInt8(ascii: ",") where depth == 0: return
                default: break
                }
                index += 1
            }
        }

        while true {
            skipSpace()
            guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { return found }
            let keyStart = index
            skipString()
            guard index <= bytes.count, let key = try JSONSerialization.jsonObject(with: Data(bytes[keyStart ..< index]), options: .fragmentsAllowed) as? String else { throw Problem() }
            skipSpace()
            index += 1
            skipSpace()
            let valueStart = index
            skipValue()
            var end = index
            while end > valueStart, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[end - 1]) { end -= 1 }
            found.append((key, valueStart ..< end))
            guard index < bytes.count, bytes[index] == UInt8(ascii: ",") else { return found }
            index += 1
        }
    }

    // MARK: TOML

    /// `text` with a table for Dime at its end, in place of an earlier one.
    static func toml(_ text: String, key: String) throws -> String {
        var kept: [Substring] = []
        var isDime = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let bare = line.filter { !$0.isWhitespace && $0 != "\"" && $0 != "'" }
            // Written another way, a table of its own would clash with it.
            if bare.hasPrefix("mcp_servers=") || bare.hasPrefix("mcp_servers.") { throw Problem() }
            if bare.hasPrefix("[") { isDime = bare.hasPrefix("[mcp_servers.dime]") || bare.hasPrefix("[mcp_servers.dime.") }
            if !isDime { kept.append(line) }
        }
        while kept.last?.allSatisfy(\.isWhitespace) == true { kept.removeLast() }
        let before = kept.isEmpty ? "" : kept.joined(separator: "\n") + "\n\n"
        return before + """
        [mcp_servers.dime]
        command = \(quoted(AgentSetup.executable))
        args = [\(quoted(AgentConnector.argument))]
        env = { \(AgentAccess.keyVariable) = \(quoted(key)) }

        """
    }

    private static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
