import Foundation
import Synchronization
@testable import BaruchNotes

/// An AI in the test's hands: every request waits until the test answers it, so nothing depends on how fast this Mac is.
final class HeldAssistant: Assistant {
    final class Asked: Sendable {
        let request: AssistantRequest
        private let continuation: AsyncThrowingStream<AssistantPart, any Error>.Continuation
        private let state = Mutex((isOpen: true, wasCancelled: false))

        fileprivate init(_ request: AssistantRequest, _ continuation: AsyncThrowingStream<AssistantPart, any Error>.Continuation) {
            (self.request, self.continuation) = (request, continuation)
        }

        var isOpen: Bool { state.withLock { $0.isOpen } }
        /// Whoever asked stopped waiting before there was a reply.
        var wasCancelled: Bool { state.withLock { $0.wasCancelled } }

        func write(_ text: String) { continuation.yield(.text(text)) }

        /// Also once nobody waits any more, for a reply that comes too late.
        func reply(_ text: String = "", json: String? = nil) {
            state.withLock { $0.isOpen = false }
            continuation.yield(.reply(AssistantReply(text: text, json: json.map { Data($0.utf8) }, usage: ClaudeUsage(calls: 1))))
            continuation.finish()
        }

        func fail(_ error: any Error = ClaudeError.failed("Overloaded", .overloaded)) {
            state.withLock { $0.isOpen = false }
            continuation.finish(throwing: error)
        }

        fileprivate func ended() { state.withLock { if $0.isOpen { $0 = (false, true) } } }
    }

    private let all = Mutex<[Asked]>([])
    let prepared = Mutex<[RequestJob]>([])
    /// What it was last told to leave alone.
    let left = Mutex<Set<RequestJob>>([])
    let lookups: Set<LookupKind>
    let model: String?
    let canLookUp = true

    init(_ lookups: Set<LookupKind> = [], model: String? = nil) { (self.lookups, self.model) = (lookups, model) }

    /// Every request so far, or those of one kind.
    func asked(_ job: RequestJob? = nil) -> [Asked] { all.withLock { $0.filter { job == nil || $0.request.job == job } } }
    /// The last one of its kind that is still waiting for an answer.
    func open(_ job: RequestJob) -> Asked? { asked(job).last { $0.isOpen } }

    /// The next one of its kind, once it is there.
    @MainActor func next(_ job: RequestJob, _ number: Int = 1) async throws -> Asked {
        guard await eventually({ asked(job).count >= number }) else { throw ClaudeError.failed("There was no request \(number) for \(job).") }
        return asked(job)[number - 1]
    }

    func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
        AsyncThrowingStream { continuation in
            let one = Asked(request, continuation)
            all.withLock { $0.append(one) }
            continuation.onTermination = { _ in one.ended() }
        }
    }

    func account() async throws -> ClaudeAccount { ClaudeAccount(isLoggedIn: true, email: nil, organization: nil, plan: nil) }
    func prepare(_ request: AssistantRequest) { prepared.withLock { $0.append(request.job) } }
    func leaveAlone(_ jobs: Set<RequestJob>) { left.withLock { $0 = jobs } }
    func stopWaiting() {}
    func modelName(for request: AssistantRequest) -> String? { model }
    func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { .init() }
}

extension CallNotes {
    /// No time passes any more, so what is said next follows at once.
    func stopTheClock() {
        let now = ContinuousClock.now
        clock = { now }
    }
}
