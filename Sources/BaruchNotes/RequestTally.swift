import Foundation
import Synchronization

/// What the requests to an assistant came to, by what each was for.
///
/// Every request counts from the moment it is sent, also one that then fails or is cancelled. What those used isn't known,
/// because the tokens and price only come with a reply, so the real use is at least what `usage` says. `usage.calls` is how
/// many did reply. An assistant that doesn't tell its tokens or price leaves them at 0.
public struct RequestTally: Equatable, Sendable {
    public struct Count: Equatable, Sendable {
        public var requests = 0
        /// Ended with an error before the reply. One that was cancelled isn't among them, and neither is a reply that Baruch couldn't use.
        public var failures = 0
        public var usage = ClaudeUsage()
    }
    /// Only jobs that something was asked for.
    public internal(set) var jobs: [RequestJob: Count] = [:]

    public init() {}

    public subscript(job: RequestJob) -> Count { jobs[job] ?? Count() }

    public var total: Count {
        jobs.values.reduce(into: Count()) {
            $0.requests += $1.requests
            $0.failures += $1.failures
            $0.usage += $1.usage
        }
    }
}

/// Keeps the tally of one call. From any thread.
public final class RequestCounter: Sendable {
    private let counts = Mutex(RequestTally())
    public init() {}
    public var tally: RequestTally { counts.withLock { $0 } }

    fileprivate func change(_ job: RequestJob, _ change: (inout RequestTally.Count) -> Void) {
        counts.withLock { change(&$0.jobs[job, default: .init()]) }
    }
}

/// Counts whatever goes through it, and changes nothing else. Give it to everything that asks for one call: the notes and
/// lookups, the names, the translation and the briefing.
public struct CountingAssistant: Assistant {
    /// The one that does the work.
    public let assistant: any Assistant
    private let counter: RequestCounter

    public init(_ assistant: any Assistant, in counter: RequestCounter) { (self.assistant, self.counter) = (assistant, counter) }

    public func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
        let job = request.job
        counter.change(job) { $0.requests += 1 }
        let parts = assistant.stream(request)
        return AsyncThrowingStream { [counter] continuation in
            let task = Task {
                var hasReply = false
                do {
                    for try await part in parts {
                        // Before it is passed on: whoever gets the reply may stop listening right then.
                        if case .reply(let reply) = part {
                            hasReply = true
                            counter.change(job) { $0.usage += reply.usage }
                        }
                        continuation.yield(part)
                    }
                    continuation.finish()
                } catch {
                    if !hasReply, !Task.isCancelled, !(error is CancellationError) { counter.change(job) { $0.failures += 1 } }
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func account() async throws -> ClaudeAccount { try await assistant.account() }
    public func prepare(_ request: AssistantRequest) { assistant.prepare(request) }
    public func stopWaiting() { assistant.stopWaiting() }
    // These have defaults, so one that is forgotten here would turn the feature off without a word.
    public func prepareOnce(_ request: AssistantRequest) { assistant.prepareOnce(request) }
    public func letGo(of job: RequestJob) { assistant.letGo(of: job) }
    public func leaveAlone(_ jobs: Set<RequestJob>) { assistant.leaveAlone(jobs) }
    public var lookups: Set<LookupKind> { assistant.lookups }
    public var translatesLines: Bool { assistant.translatesLines }
    public var canLookUp: Bool { assistant.canLookUp }
    public func modelName(for request: AssistantRequest) -> String? { assistant.modelName(for: request) }
    public func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { try await assistant.lookUpTools(timeout: timeout) }
}
