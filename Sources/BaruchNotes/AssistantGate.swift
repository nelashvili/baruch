import Foundation
import Synchronization

/// The way to an AI for one call. Once it is closed, because the user made the call private, nothing gets to the AI any more, whoever
/// still holds the assistant: what is on its way is cancelled, and everything after it is refused.
package final class AssistantGate: Sendable {
    private struct State {
        var isClosed = false
        var open: [UUID: @Sendable () -> Void] = [:]
        var stopWaiting: [@Sendable () -> Void] = []
    }
    private let state = Mutex(State())
    /// The one that a request came through, also deep inside of it: `ChildProcess` looks here right before it hands a program its words.
    @TaskLocal static var current: AssistantGate?

    package init() {}
    package var isClosed: Bool { state.withLock { $0.isClosed } }

    package static var closed: ClaudeError { .failed(String(localized: "this call is private.")) }

    /// The assistant, for as long as the gate is open.
    package func guarding(_ assistant: any Assistant) -> any Assistant {
        state.withLock { $0.stopWaiting.append { assistant.stopWaiting() } }
        return GatedAssistant(assistant: assistant, gate: self)
    }

    package func close() {
        let (open, waiting) = state.withLock {
            defer { $0 = State(isClosed: true) }
            return (Array($0.open.values), $0.stopWaiting)
        }
        open.forEach { $0() }
        waiting.forEach { $0() }
    }

    /// Nil if it is closed. It can't be closed while `work` runs, so what that starts is known by then.
    fileprivate func ifOpen<T>(_ work: () -> T) -> T? {
        state.withLock { $0.isClosed ? nil : work() }
    }
    fileprivate func add(_ id: UUID, _ cancel: @escaping @Sendable () -> Void) {
        let isClosed = state.withLock {
            if !$0.isClosed { $0.open[id] = cancel }
            return $0.isClosed
        }
        if isClosed { cancel() }
    }
    fileprivate func remove(_ id: UUID) { _ = state.withLock { $0.open.removeValue(forKey: id) } }
}

private struct GatedAssistant: Assistant {
    let assistant: any Assistant
    let gate: AssistantGate

    func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
        guard let parts = gate.ifOpen({ AssistantGate.$current.withValue(gate) { assistant.stream(request) } }) else { return AsyncThrowingStream { $0.finish(throwing: AssistantGate.closed) } }
        let id = UUID()
        return AsyncThrowingStream { [gate] continuation in
            let task = Task {
                do {
                    for try await part in parts {
                        if gate.isClosed { throw AssistantGate.closed }
                        continuation.yield(part)
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            gate.add(id) {
                continuation.finish(throwing: AssistantGate.closed)  // First, or the end of the task is the end of the stream, as if all was said.
                task.cancel()
            }
            continuation.onTermination = { _ in
                task.cancel()
                gate.remove(id)
            }
        }
    }

    private func check() throws { if gate.isClosed { throw AssistantGate.closed } }
    func account() async throws -> ClaudeAccount {
        try check()
        return try await AssistantGate.$current.withValue(gate) { try await assistant.account() }
    }
    func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp {
        try check()
        return try await AssistantGate.$current.withValue(gate) { try await assistant.lookUpTools(timeout: timeout) }
    }
    func prepare(_ request: AssistantRequest) { _ = gate.ifOpen { assistant.prepare(request) } }
    func prepareOnce(_ request: AssistantRequest) { _ = gate.ifOpen { assistant.prepareOnce(request) } }
    func letGo(of job: RequestJob) { assistant.letGo(of: job) }
    func leaveAlone(_ jobs: Set<RequestJob>) { assistant.leaveAlone(jobs) }
    func stopWaiting() { assistant.stopWaiting() }
    var lookups: Set<LookupKind> { assistant.lookups }
    var translatesLines: Bool { assistant.translatesLines }
    var canLookUp: Bool { assistant.canLookUp }
    func modelName(for request: AssistantRequest) -> String? { assistant.modelName(for: request) }
}
