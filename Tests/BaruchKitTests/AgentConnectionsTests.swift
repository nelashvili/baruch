@testable import BaruchKit
@testable import BaruchNotes
import BaruchUI
import Foundation
import Testing

@MainActor struct AgentConnectionsTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "BaruchAgents-\(UUID().uuidString)")
    private let server = URL(filePath: "/Applications/Baruch.app/Contents/MacOS/baruch-mcp")

    /// Keeps the path it was given in a file, as `claude mcp` does in its settings.
    private func fake(refuses: Bool = false) throws -> ClaudeCLI {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let program = folder.appending(path: "claude"), kept = folder.appending(path: "kept").path
        let script = """
            #!/bin/sh
            case "$2" in
            get) [ -f '\(kept)' ] || { echo 'No MCP server named "baruch".' >&2; exit 1; }; echo "baruch:"; echo "  Command: $(cat '\(kept)')" ;;
            add) \(refuses ? "echo 'Settings are managed by your organization.' >&2; exit 1" : "for last; do :; done; echo \"$last\" > '\(kept)'") ;;
            remove) rm '\(kept)' ;;
            esac
            """
        try Data(script.utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
        return ClaudeCLI(executable: program, environment: [:])
    }

    @Test func showsOnlyWhatIsInstalledAndConnectsIt() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let cli = try fake(), agents = AgentConnections(server: server) { $0 == .claude ? cli : nil }
        await agents.look()
        #expect(agents.agents == [.init(id: .claude, state: .off)])
        await agents.connect(.claude)
        #expect(agents.agents == [.init(id: .claude, state: .connected)])
        let moved = AgentConnections(server: URL(filePath: "/Users/x/Baruch.app/Contents/MacOS/baruch-mcp")) { $0 == .claude ? cli : nil }
        await moved.look()
        #expect(moved.agents == [.init(id: .claude, state: .elsewhere)])
        await agents.disconnect(.claude)
        #expect(agents.agents == [.init(id: .claude, state: .off)])
        await agents.connect(.codex)
        #expect(agents.agents.map(\.id) == [.claude])
    }

    /// As when Baruch is removed: it waits, but not for one that hangs.
    @Test func disconnectsAllBeforeBaruchGoes() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let cli = try fake(), agents = AgentConnections(server: server) { $0 == .claude ? cli : nil }
        await agents.connect(.claude)
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "kept").path))
        let hangs = folder.appending(path: "agy")
        try Data("#!/bin/sh\nexec sleep 8\n".utf8).write(to: hangs)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: hangs.path)
        let slow = ClaudeCLI(executable: hangs, provider: .agy, environment: [:]), start = ContinuousClock.now
        AgentConnections.disconnectAll(from: server, within: 3) { $0 == .claude ? cli : $0 == .agy ? slow : nil }
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "kept").path))
    }

    @Test func saysWhyItDidntWork() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let cli = try fake(refuses: true), agents = AgentConnections(server: server) { $0 == .claude ? cli : nil }
        await agents.connect(.claude)
        guard case .failed(let why) = agents.agents.first?.state else { Issue.record("It worked."); return }
        #expect(why.contains("managed by your organization"))
    }

    /// macOS runs a downloaded app from a place that is gone the next time.
    @Test func offersNothingFromAPlaceThatGoesAway() async {
        let agents = AgentConnections(server: URL(filePath: "/private/var/folders/x/AppTranslocation/1/d/Baruch.app/Contents/MacOS/baruch-mcp")) { _ in nil }
        #expect(agents.server == nil && agents.settingsForOthers == nil)
        await agents.look()
        #expect(agents.agents.isEmpty)
    }
}
