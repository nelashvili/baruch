import BaruchNotes
import BaruchUI
import Foundation
import Observation

/// Whether agents may read private calls. The app sets it and `baruch-mcp` reads it, each time it is asked for something.
public enum AgentAccess {
    static let key = "agentsReadPrivateCalls"

    /// Only what is written in the settings of the app with this ID counts, not what a program was started with. False when that can't be read.
    public static func readsPrivateCalls(of appID: String?) -> Bool {
        guard let appID else { return false }
        CFPreferencesSynchronize(appID as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let value = CFPreferencesCopyValue(key as CFString, appID as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return value.map { CFGetTypeID($0) == CFBooleanGetTypeID() && CFBooleanGetValue(($0 as! CFBoolean)) } ?? false
    }
}

/// The AI agents on this Mac and whether they can read the saved calls, for Settings.
@MainActor @Observable
public final class AgentConnections {
    public private(set) var agents: [ConnectedAgent] = []
    /// Nil where the app doesn't have the program, as with `swift run`, or is where macOS will move it away from.
    public let server: URL?
    @ObservationIgnored private let find: @Sendable (ClaudeCLI.Provider) async -> ClaudeCLI?
    private static let all: [AssistantProvider] = [.claude, .codex, .agy, .copilot]

    public convenience init() {
        self.init(server: Bundle.main.url(forAuxiliaryExecutable: AgentSetup.program)) { try? await ClaudeCLI.find(provider: $0) }
    }

    init(server: URL?, find: @escaping @Sendable (ClaudeCLI.Provider) async -> ClaudeCLI?) {
        self.server = server.flatMap { $0.path.contains("/AppTranslocation/") ? nil : $0 }
        self.find = find
        readsPrivateCalls = HostSettings.defaults.bool(forKey: AgentAccess.key)
    }

    public var readsPrivateCalls: Bool {
        didSet { HostSettings.defaults.set(readsPrivateCalls, forKey: AgentAccess.key) }
    }

    public var settingsForOthers: String? { server.map(AgentSetup.settings) }

    /// Asks each program. Those that aren't installed aren't shown.
    public func look() async {
        guard let server else { return }
        await withTaskGroup(of: (AssistantProvider, ConnectedAgent.State?).self) { group in
            for provider in Self.all where !isChanging(provider) {
                group.addTask { [find] in
                    guard let command = provider.command, let cli = await find(command) else { return (provider, nil) }
                    do { return (provider, .init(try await AgentSetup(cli).state(server: server))) } catch { return (provider, .failed(error.localizedDescription)) }
                }
            }
            for await (provider, state) in group where !isChanging(provider) { show(provider, state) }
        }
    }

    public func connect(_ provider: AssistantProvider) async { await change(provider) { try await $0.connect(server: $1) } }
    public func disconnect(_ provider: AssistantProvider) async { await change(provider) { try await $0.disconnect(server: $1) } }

    private func isChanging(_ provider: AssistantProvider) -> Bool { agents.contains { $0.id == provider && $0.state == .changing } }

    private func change(_ provider: AssistantProvider, _ work: @Sendable (AgentSetup, URL) async throws -> Void) async {
        guard let server, !isChanging(provider) else { return }
        show(provider, .changing)
        guard let command = provider.command, let cli = await find(command) else { return show(provider, nil) }
        let setup = AgentSetup(cli)
        do {
            try await work(setup, server)
            show(provider, .init(try await setup.state(server: server)))
        } catch { show(provider, .failed(error.localizedDescription)) }
    }

    private func show(_ provider: AssistantProvider, _ state: ConnectedAgent.State?) {
        agents.removeAll { $0.id == provider }
        if let state { agents.append(ConnectedAgent(id: provider, state: state)) }
        agents.sort { Self.all.firstIndex(of: $0.id)! < Self.all.firstIndex(of: $1.id)! }
    }

    /// When Baruch is removed, so that no agent goes on looking for it. Waits for at most this long: Baruch is ending.
    public nonisolated static func disconnectAll() {
        guard let server = Bundle.main.url(forAuxiliaryExecutable: AgentSetup.program) else { return }
        disconnectAll(from: server, within: 15) { try? await ClaudeCLI.find(provider: $0) }
    }

    nonisolated static func disconnectAll(from server: URL, within seconds: Double, find: @escaping @Sendable (ClaudeCLI.Provider) async -> ClaudeCLI?) {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            await withTaskGroup(of: Void.self) { group in
                for provider in [ClaudeCLI.Provider.claude, .codex, .agy, .copilot] {
                    group.addTask { if let cli = await find(provider) { try? await AgentSetup(cli).disconnect(server: server) } }
                }
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + seconds)
    }
}

extension ConnectedAgent.State {
    init(_ state: AgentSetup.State) {
        self = switch state {
        case .off: .off
        case .connected: .connected
        case .elsewhere: .elsewhere
        case .disabled: .disabled
        case .nameTaken: .failed(String(localized: "It already has another MCP server called baruch."))
        }
    }
}
