import Foundation
import Synchronization
@testable import BaruchNotes

/// An AI in the test's hands: each run, and each listing of the tools, waits for its answer.
final class WaitingLookups: Assistant {
    enum Kind: String, Codable { case choice, check, list, files, accounts, web, sideAgent, aboutWeb, answer, other }

    final class Asked: Sendable {
        let number: Int, kind: Kind, request: AssistantRequest?, timeout: Duration
        fileprivate let answer: AsyncThrowingStream<AssistantReply, any Error>.Continuation
        fileprivate let state = Mutex((isOpen: true, wasCancelled: false))

        fileprivate init(_ number: Int, _ kind: Kind, _ request: AssistantRequest?, _ timeout: Duration, _ answer: AsyncThrowingStream<AssistantReply, any Error>.Continuation) {
            (self.number, self.kind, self.request, self.timeout, self.answer) = (number, kind, request, timeout, answer)
        }

        var isOpen: Bool { state.withLock { $0.isOpen } }
        var wasCancelled: Bool { state.withLock { $0.wasCancelled } }
        var prompt: String { request?.prompt ?? "" }

        /// Also when nobody waits any more.
        func reply(_ text: String = "") { end { $0.yield(AssistantReply(text: text, usage: ClaudeUsage(calls: 1))); $0.finish() } }
        func fail(_ error: any Error = ClaudeError.failed("Overloaded", .overloaded)) { end { $0.finish(throwing: error) } }
        private func end(_ work: (AsyncThrowingStream<AssistantReply, any Error>.Continuation) -> Void) {
            state.withLock { $0.isOpen = false }
            work(answer)
        }
    }

    let lookups: Set<LookupKind>
    let canLookUp = true
    let translatesLines = true
    private let all = Mutex<[Asked]>([])
    init(_ lookups: Set<LookupKind> = [.accounts, .web]) { self.lookups = lookups }

    func asked(_ kind: Kind? = nil) -> [Asked] { all.withLock { $0.filter { kind == nil || $0.kind == kind } } }

    /// The next one of its kind, once it is there.
    @MainActor func next(_ kind: Kind, _ number: Int = 1) async throws -> Asked {
        guard await eventually({ asked(kind).count >= number }) else { throw ClaudeError.failed("There was no request \(number) for \(kind).") }
        return asked(kind)[number - 1]
    }

    private static func kind(_ request: AssistantRequest) -> Kind {
        switch (request.job, request.tools) {
        case (.lookupChoice, .none): .choice
        case (.topicCheck, .none): .check
        case (.lookup, .none): .files
        case (.lookup, .accounts): .accounts
        case (.lookup, .web): .web
        case (.topic, .sideAgent(_, searchesWeb: false)): .sideAgent
        case (.topic, .web): .aboutWeb
        case (.answer, .none): .answer
        default: .other
        }
    }

    private func ask(_ kind: Kind, _ request: AssistantRequest?, _ timeout: Duration) -> AsyncThrowingStream<AssistantReply, any Error> {
        AsyncThrowingStream { continuation in
            let one = all.withLock { all in
                let one = Asked(all.count, kind, request, timeout, continuation)
                all.append(one)
                return one
            }
            continuation.onTermination = { _ in one.state.withLock { if $0.isOpen { $0 = (false, true) } } }
        }
    }

    func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
        let answers = ask(Self.kind(request), request, request.timeout)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await answer in answers { continuation.yield(.reply(answer)) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp {
        for try await _ in ask(.list, nil, timeout) { return .init(tools: ["mcp__mail__search_messages"]) }
        throw CancellationError()
    }

    func account() async throws -> ClaudeAccount { ClaudeAccount(isLoggedIn: true, email: nil, organization: nil, plan: nil) }
    func prepare(_ request: AssistantRequest) {}
    func stopWaiting() {}
}
