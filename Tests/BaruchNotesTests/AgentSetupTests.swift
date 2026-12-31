@testable import BaruchNotes
import Foundation
import Testing

struct AgentSetupTests {
    private let server = URL(filePath: "/Applications/My App.app/Contents/MacOS/baruch-mcp")

    private func state(_ provider: ClaudeCLI.Provider, _ code: Int32, _ text: String) throws -> AgentSetup.State { try AgentSetup.state(of: provider, code: code, text, server: server) }
    /// What each program says of a server with this command.
    private func said(_ provider: ClaudeCLI.Provider, _ command: String, isOn: Bool = true) -> String {
        switch provider {
        case .claude: "baruch:\n  Scope: User config\n  Type: stdio\n  Command: \(command)\n\nTo remove this server, run: claude mcp remove baruch -s user"
        case .codex: #"{"name": "baruch", "enabled": \#(isOn), "transport": {"type": "stdio", "command": "\#(command)", "args": []}}"#
        case .copilot: #"{"baruch": {"command": "\#(command)", "args": [], "enabled": \#(isOn)}}"#
        case .agy: "NAME      TYPE   STATUS    COMMAND/URL\nbaruch-x  stdio  enabled   /x\nbaruch    stdio  \(isOn ? "enabled " : "disabled")  \(command)"
        }
    }

    @Test(arguments: [ClaudeCLI.Provider.claude, .codex, .agy, .copilot]) func readsWhatEachProgramSays(provider: ClaudeCLI.Provider) throws {
        #expect(try state(provider, 0, said(provider, server.path)) == .connected)
        // The end of the path is the same, or the whole of it is part of the other.
        for other in ["/old/Baruch.app/Contents/MacOS/baruch-mcp", "/Users/x" + server.path] { #expect(try state(provider, 0, said(provider, other)) == .elsewhere) }
        for other in ["/usr/bin/other", "/Users/x/src/baruch-mcp-tools/index.js", server.path + "-2", "https://example.com/baruch-mcp"] { #expect(try state(provider, 0, said(provider, other)) == .nameTaken) }
        if provider != .claude { #expect(try state(provider, 0, said(provider, server.path, isOn: false)) == .disabled) }
        // Not taken for "there is none", or an uninstall would leave it without a word.
        #expect(throws: ClaudeError.self) { try state(provider, 1, "Error: the settings can't be parsed at line 3") }
    }

    @Test func agyListsArgumentsWithTheCommand() throws {
        for other in ["/usr/local/bin/node /opt/x/baruch-mcp", "/usr/bin/node x/baruch-mcp", "/usr/bin/open /Applications/Baruch.app/Contents/MacOS/baruch-mcp"] {
            #expect(try state(.agy, 0, said(.agy, other)) == .nameTaken)
        }
        #expect(try state(.agy, 0, said(.agy, "/Users/x/My Apps/Baruch.app/Contents/MacOS/baruch-mcp")) == .elsewhere)
    }

    @Test func knowsWhenThereIsNone() throws {
        #expect(try state(.claude, 1, "No MCP server named \"baruch\". Run `claude mcp add` to add one.") == .off)
        #expect(try state(.codex, 1, "Error: No MCP server named 'baruch' found.") == .off)
        #expect(try state(.copilot, 1, "Error: Server \"baruch\" not found.\n\nAvailable servers:\n  computer-use") == .off)
        #expect(try state(.agy, 0, "No MCP servers configured.") == .off)
        #expect(try state(.agy, 0, "NAME    TYPE   STATUS   COMMAND/URL\nbaruch-x  stdio  enabled  \(server.path)") == .off)
    }

    @Test func settingsForOthersAreJSON() throws {
        let all = try JSONSerialization.jsonObject(with: Data(AgentSetup.settings(server: server).utf8)) as? [String: [String: [String: Any]]]
        #expect(all?["mcpServers"]?["baruch"]?["command"] as? String == server.path)
    }

    /// Baruch's runs have the user's servers. Without this, the side agent could read the call in progress through ours.
    @Test(arguments: [false, true]) func baruchsOwnRunsAreRefusedIt(isUnlocked: Bool) throws {
        let tools = ["mcp__baruch__search_calls", "mcp__baruch__read_transcript", "mcp__claude_ai_Slack__slack_read_channel"]
        var lookUp = isUnlocked ? ClaudeCLI.LookUp(mcpTools: tools) : ClaudeCLI.LookUp(tools: tools)
        lookUp.isUnlocked = isUnlocked
        for isSideAgent in [false, true] {
            let arguments = lookUp.arguments(searchesWeb: false, isSideAgent: isSideAgent)
            func list(_ option: String) throws -> [String] { try arguments[#require(arguments.firstIndex(of: option)) + 1].components(separatedBy: ",") }
            #expect(try !list("--allowedTools").contains { $0.contains("baruch") } && list("--allowedTools").contains(tools[2]))
            #expect(try list("--disallowedTools").contains("mcp__baruch"))
        }
    }

    /// They go without the lock, so nothing else may pass for one.
    @Test(arguments: [ClaudeCLI.Provider.claude, .codex, .agy, .copilot]) func onlyTheseCommandsNeedNoLock(provider: ClaudeCLI.Provider) {
        let add = AgentSetup.add(provider, server: server)
        for arguments in [AgentSetup.look(provider), AgentSetup.remove(provider), add] { #expect(AgentSetup.isSetup(arguments, of: provider)) }
        for arguments in [[], ["-p"], ["mcp"], ["mcp", "serve"], ["mcp", "get", "other"], add + ["-p"], ["-p"] + add, add.dropLast() + ["/bin/sh"],
                          add.dropLast() + ["baruch-mcp"], ["mcp", "add", "other", "--", server.path], ["-p", "hello", server.path]] {
            #expect(!AgentSetup.isSetup(arguments, of: provider), "\(arguments)")
// With -p first, Claude Code gets the lock like any other request.
            guard provider != .claude || arguments.first != "-p" else { continue }
            #expect(throws: ClaudeError.self) { try ClaudeCLI(executable: URL(filePath: "/bin/echo"), provider: provider, environment: [:]).start(arguments) }
        }
    }

    @Test func onlyClaudesRunsAreMarked() {
        for provider in [ClaudeCLI.Provider.claude, .codex, .agy, .copilot] {
            let cli = ClaudeCLI(executable: URL(filePath: "/bin/echo"), provider: provider, environment: [:])
            #expect((cli.environment[ClaudeCLI.ownRunMark] != nil) == (provider == .claude))
        }
    }

    /// With the real programs, in settings folders of their own: BARUCH_AGENT_SETUP=1 swift test --filter AgentSetupTests
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BARUCH_AGENT_SETUP"] != nil), arguments: ["claude", "codex", "agy", "copilot"])
    func connectsAndDisconnects(name: String) async throws {
        let provider = ClaudeCLI.Provider(rawValue: name)!, folder = FileManager.default.temporaryDirectory.appending(path: "BaruchAgentSetup-\(UUID().uuidString)")
        let app = folder.appending(path: "My App.app/Contents/MacOS"), server = app.appending(path: "baruch-mcp"), other = folder.appending(path: "Other.app/Contents/MacOS/baruch-mcp")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var environment = ProcessInfo.processInfo.environment
        for key in ["CLAUDE_CONFIG_DIR", "CODEX_HOME", "COPILOT_HOME", "HOME"] { environment[key] = folder.path }
        let setup = AgentSetup(ClaudeCLI(executable: try await ClaudeCLI.find(provider: provider).executable, provider: provider, environment: environment))
        #expect(try await setup.state(server: server) == .off)
        try await setup.disconnect(server: server)
        try await setup.connect(server: other)
        #expect(try await setup.state(server: server) == .elsewhere)
        try await setup.connect(server: server)
        try await setup.connect(server: server)
        #expect(try await setup.state(server: server) == .connected)
        if [.agy, .copilot].contains(provider) {  // The others have no command for it.
            let off = Process()
            (off.executableURL, off.arguments, off.environment) = (setup.cli.executable, ["mcp", "disable", "baruch"], setup.cli.environment)
            (off.standardOutput, off.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
            try off.run()
            off.waitUntilExit()
            #expect(try await setup.state(server: server) == .disabled)
            try await setup.connect(server: server)
            #expect(try await setup.state(server: server) == .connected)
        }
        try await setup.disconnect(server: server)
        #expect(try await setup.state(server: server) == .off)
    }
}
