import Foundation

/// How the AI programs are told about Baruch's saved calls (`baruch-mcp`), so that the user's own sessions with them can read those.
/// It goes through each program's own commands: Baruch never writes in their settings itself.
package struct AgentSetup: Sendable {
    /// What the program says of a server with Baruch's name.
    package enum State: Equatable, Sendable {
        case off, connected
        /// It is there, but the user turned it off in the program.
        case disabled
        /// Another copy of Baruch, or one that was moved.
        case elsewhere
        /// The user has another server with that name.
        case nameTaken
    }

    package static let name = "baruch", program = "baruch-mcp"
    let cli: ClaudeCLI
    package init(_ cli: ClaudeCLI) { self.cli = cli }

    package func state(server: URL) async throws -> State {
        let (code, text) = try await cli.answer(to: Self.look(cli.provider))
        return try Self.state(of: cli.provider, code: code, text, server: server)
    }

    static func state(of provider: ClaudeCLI.Provider, code: Int32, _ text: String, server: URL) throws -> State {
        guard code == 0 else {
            // Damaged settings end with the same code, and then nothing is known.
            if text.contains("No MCP server") || text.contains("\"\(name)\" not found") { return .off }
            throw ClaudeError.failed(String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)))
        }
        guard let (command, isOn) = entry(of: provider, text) else {
            if provider == .agy { return .off }  // It lists all servers, and Baruch's isn't among them.
            throw ClaudeError.failed(String(localized: "it answered in a way Baruch doesn't know."))
        }
        // A server on the web can end in the same name, and isn't Baruch's.
        // This one lists a command and its arguments as one text, so what another program is given could look like Baruch's.
        if provider == .agy, command != server.path, command.contains(" /") || !command.hasSuffix(".app/Contents/MacOS/" + program) { return .nameTaken }
        if command != server.path, !command.hasPrefix("/") || URL(filePath: command).lastPathComponent != program { return .nameTaken }
        if !isOn { return .disabled }
        return command == server.path ? .connected : .elsewhere
    }

    /// The command of the server with Baruch's name, whole, and whether it is turned on.
    private static func entry(of provider: ClaudeCLI.Provider, _ text: String) -> (command: String, isOn: Bool)? {
        let lines = text.split(whereSeparator: \.isNewline)
        switch provider {
        case .claude:
            guard lines.contains(where: { $0.trimmingCharacters(in: .whitespaces) == name + ":" }) else { return nil }
            // One on the web has a URL instead.
            let command = lines.lazy.compactMap { $0.trimmingCharacters(in: .whitespaces).wholeMatch(of: /(?:Command|URL): (.+)/) }.first
            return (command.map { String($0.1) } ?? "", true)
        case .agy:
            // NAME, TYPE, STATUS, COMMAND/URL
            return lines.lazy.compactMap { $0.wholeMatch(of: /(\S+)\s+\S+\s+(\S+)\s+(.+?)\s*/) }.first { $0.1 == name }.map { (String($0.3), $0.2 != "disabled") }
        case .codex, .copilot:
            guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"),
                  let all = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? [String: Any],
                  let it = provider == .codex ? all : all[name] as? [String: Any] else { return nil }
            let place = provider == .codex ? it["transport"] as? [String: Any] : it
            return (place?["command"] as? String ?? "", it["enabled"] as? Bool != false)
        }
    }

    package func connect(server: URL) async throws {
        switch try await state(server: server) {
        case .connected: return
        case .nameTaken: throw ClaudeError.failed(String(localized: "it already has another MCP server called baruch."))
        case .elsewhere, .disabled: try await change(Self.remove(cli.provider))
        case .off: break
        }
        try await change(Self.add(cli.provider, server: server))
        guard try await state(server: server) == .connected else { throw ClaudeError.failed(String(localized: "it didn't keep the setting.")) }
    }

    /// Leaves a server that isn't Baruch's.
    package func disconnect(server: URL) async throws {
        guard [.connected, .elsewhere, .disabled].contains(try await state(server: server)) else { return }
        try await change(Self.remove(cli.provider))
    }

    private func change(_ arguments: [String]) async throws {
        let (code, text) = try await cli.answer(to: arguments)
        guard code == 0 else { throw ClaudeError.failed(String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))) }
    }

    // Checked with claude 2.1.358, codex 0.180, agy and copilot in December 2026.
    static func look(_ provider: ClaudeCLI.Provider) -> [String] {
        switch provider {
        case .claude: ["mcp", "get", name]
        case .codex, .copilot: ["mcp", "get", name, "--json"]
        case .agy: ["mcp", "list"]
        }
    }

    static func add(_ provider: ClaudeCLI.Provider, server: URL) -> [String] {
        switch provider {
        case .claude: ["mcp", "add", "--scope", "user", name, "--", server.path]
        case .codex, .copilot, .agy: ["mcp", "add", name, "--", server.path]
        }
    }

    static func remove(_ provider: ClaudeCLI.Provider) -> [String] {
        ["mcp", "remove"] + (provider == .claude ? ["--scope", "user"] : []) + [name]
    }

    /// Whether this is one of the three commands above and nothing more. They ask no model anything, so they need no lock.
    static func isSetup(_ arguments: [String], of provider: ClaudeCLI.Provider) -> Bool {
        if arguments == look(provider) || arguments == remove(provider) { return true }
        guard let path = arguments.last, path.hasPrefix("/"), path.hasSuffix("/" + program) else { return false }
        return arguments == add(provider, server: URL(filePath: path))
    }

    /// For every other agent: the settings most of them take.
    package static func settings(server: URL) -> String {
        let all = ["mcpServers": [name: ["command": server.path, "args": [String]()] as [String: Any]]]
        return String(decoding: try! JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
    }
}

extension ClaudeCLI {
    /// In the environment of what Baruch starts itself. `baruch-mcp` then offers nothing: what those runs may read of earlier calls,
    /// Baruch gives them. Only for Claude Code: the others get no tools, and Antigravity CLI may keep a server running for the user too.
    package static let ownRunMark = "BARUCH_RUN"

    /// Everything a short command wrote, and how it ended.
    fileprivate func answer(to arguments: [String]) async throws -> (code: Int32, text: String) {
        var lines: [String] = [], end: (Int32, String)?
        for try await item in try launch(arguments, timeout: .seconds(20), directory: FileManager.default.temporaryDirectory) {
            switch item {
            case .line(let line): lines.append(line)
            case .exit(let code, let errorText): end = (code, errorText)
            }
        }
        try Task.checkCancellation()
        guard let end else { throw ClaudeError.failed(String(localized: "it didn't answer.")) }
        return (end.0, (lines + [end.1]).joined(separator: "\n"))
    }
}
