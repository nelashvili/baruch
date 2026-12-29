import Foundation
import Synchronization

/// Why the AI is left alone for a while: a limit of the plan, or because it kept failing. What the user asks for is still tried.
public struct AssistantPause: Equatable, Sendable {
    public var error: ClaudeError
    /// The next request that nobody asked for is let through then, and the others only once one has worked.
    public var until: Date
    /// What was asked when it began.
    public var job: RequestJob
    /// Answers and notes go on.
    public var isOnlyLookups = false

    public var isLimit: Bool { if case .usageLimit = error { true } else { false } }
}

/// A request that wasn't sent, because of an `AssistantPause`. Neither a failure nor an answer, and nothing to show.
package struct AssistantPaused: Error { package init() {} }

/// When the AI is left alone. It only counts and compares times, and `PausingAssistant` does what it says.
///
/// What fails is told apart by its model, because one can be at its limit or overloaded while another works. Runs with tools are
/// told apart too: they may only wait for a slow mailbox.
struct RequestPauses {
    struct Key: Hashable, Sendable {
        var model: String
        var usesTools = false
    }
    enum Outcome { case worked, failed(ClaudeError), unknown }
    struct Ticket: Sendable {
        let key: Key, job: RequestJob, began: Date
        fileprivate let tries: [Key]
    }

    static let failuresInARow = 3
    static let waits: [TimeInterval] = [30, 60, 120, 300]
    /// For a limit that didn't say when it resets.
    static let limitWaits: [TimeInterval] = [60, 300, 900, 1800]

    private struct Outage {
        let key: Key
        /// Of the first failure.
        let since: Date
        var pause: AssistantPause
        var wait = 0
        /// Each finds out with one request whether it is over. For a limit, one request does so for all.
        var trying: Set<Key> = []
        /// When others than `key` get their first try. A model that keeps failing mustn't stop one that may work.
        let firstTry: Date
        /// Of those others, the ones whose try failed as well.
        var alsoFailed: Set<Key> = []

        init(key: Key, since: Date, pause: AssistantPause) { (self.key, self.since, self.pause, firstTry) = (key, since, pause, pause.until) }

        func waits(_ key: Key, now: Date) -> Bool {
            if pause.isLimit { return !trying.isEmpty || now < pause.until }
            return trying.contains(key) || now < (key == self.key || alsoFailed.contains(key) ? pause.until : firstTry)
        }

        /// Another may well work, so only this one waits.
        var isOfOneModel: Bool {
            guard case .failed(_, let reason) = pause.error else { return false }
            return [.overloaded, .noModel, .requestRefused, .tooLong].contains(reason)
        }

        mutating func goOn(_ error: ClaudeError, now: Date) {
            wait += 1
            pause.error = error
            pause.until = RequestPauses.until(after: error, wait: wait, now: now)
        }
    }
    private var outages: [Outage] = []
    private var failures: [Key: (count: Int, since: Date)] = [:]
    private var lastWorked: [Key: Date] = [:]

    private static func until(after error: ClaudeError, wait: Int, now: Date) -> Date {
        guard case .usageLimit(let reset, _) = error else { return now + waits[min(wait, waits.count - 1)] }
        if let reset, reset > now { return reset + 5 }  // The clocks may differ a little.
        return now + limitWaits[min(wait, limitWaits.count - 1)]
    }

    private func holdsUp(_ outage: Outage, _ key: Key) -> Bool {
        if case .usageLimit(_, let limit) = outage.pause.error {
            guard let limit, limit.kind == .model else { return true }
            return key.model == outage.key.model || limit.model.map { key.model.localizedCaseInsensitiveContains($0) } ?? false
        }
        if key == outage.key { return true }
        if outage.isOfOneModel { return false }
        // Another model that has worked meanwhile shows that it isn't the connection.
        return !outage.key.usesTools && lastWorked[key].map { $0 < outage.since } ?? true
    }

    func isPaused(_ key: Key, now: Date) -> Bool {
        outages.contains { holdsUp($0, key) && $0.waits(key, now: now) }
    }

    /// Nil if it must wait. `end` has to follow.
    mutating func begin(_ key: Key, job: RequestJob, isByHand: Bool, now: Date) -> Ticket? {
        if isByHand { return Ticket(key: key, job: job, began: now, tries: []) }
        guard !isPaused(key, now: now) else { return nil }
        var tries: [Key] = []
        for index in outages.indices where holdsUp(outages[index], key) {
            outages[index].trying.insert(key)
            tries.append(outages[index].key)
        }
        return Ticket(key: key, job: job, began: now, tries: tries)
    }

    mutating func end(_ ticket: Ticket, _ outcome: Outcome, now: Date) {
        let key = ticket.key
        let tried = outages.indices.filter { ticket.tries.contains(outages[$0].key) }
        for index in tried { outages[index].trying.remove(key) }
        switch outcome {
        case .unknown: return
        case .worked:
            failures[key] = nil
            // One that was already on its way when the limit was reached says nothing about it.
            outages = outages.filter { outage in
                outage.pause.isLimit ? !holdsUp(outage, key) || ticket.began < outage.since : outage.key != key
            }
            lastWorked[key] = now
        case .failed(let error):
            if case .usageLimit = error {
                failures[key] = nil
                if let index = outages.firstIndex(where: { $0.pause.isLimit && $0.key == key }) ?? tried.first(where: { outages[$0].pause.isLimit }) {
                    // Those that were on their way with the first one make it no worse.
                    if tried.contains(index) { outages[index].goOn(error, now: now) }
                } else {
                    outages.append(Outage(key: key, since: now, pause: .init(error: error, until: Self.until(after: error, wait: 0, now: now), job: ticket.job)))
                }
                return
            }
            guard tried.isEmpty else {
                for index in tried {
                    if outages[index].pause.isLimit { outages[index].pause.until = now + Self.waits[0]; continue }
                    if key != outages[index].key { outages[index].alsoFailed.insert(key) }
                    // Two that fail at the same time make it no longer.
                    if now >= outages[index].pause.until { outages[index].goOn(error, now: now) }
                }
                return
            }
            guard !outages.contains(where: { holdsUp($0, key) }) else { return }
            let count = (failures[key]?.count ?? 0) + 1, since = failures[key]?.since ?? ticket.began
            failures[key] = (count, since)
            guard count >= Self.failuresInARow else { return }
            failures[key] = nil
            outages.append(Outage(key: key, since: since, pause: .init(error: error, until: Self.until(after: error, wait: 0, now: now), job: ticket.job)))
        }
    }

    /// The one to tell the user about: what holds up the most.
    var pause: AssistantPause? {
        func isNarrow(_ outage: Outage) -> Bool {
            guard outage.pause.job.isLookup, !outage.pause.isLimit else { return false }
            return outage.key.usesTools || lastWorked.contains { $0.key != outage.key && !$0.key.usesTools && $0.value >= outage.since }
        }
        let all = outages.map { outage in
            var pause = outage.pause
            pause.isOnlyLookups = isNarrow(outage)
            return pause
        }
        return all.first { $0.isLimit && $0.limit?.kind != .model } ?? all.first { !$0.isLimit && !$0.isOnlyLookups } ?? all.first { $0.isLimit } ?? all.first
    }

    mutating func startOver() { self = .init() }
}

extension AssistantPause {
    public var limit: UsageLimit? { if case .usageLimit(_, let limit) = error { limit } else { nil } }
}

private extension RequestJob {
    var isLookup: Bool { [.lookup, .lookupChoice, .topic, .topicCheck].contains(self) }
}

/// Stands between a call and its AI. It sees how every request ends, and during an `AssistantPause` lets only those through that
/// the user asked for (`AssistantRequest.isByHand`).
package final class PausingAssistant: Assistant {
    private let base: any Assistant
    private let pauses = Mutex(RequestPauses())
    /// `pause` may have changed. From any thread.
    private let onChange: @Sendable () -> Void

    package init(_ base: any Assistant, onChange: @escaping @Sendable () -> Void = {}) { (self.base, self.onChange) = (base, onChange) }

    package var pause: AssistantPause? { pauses.withLock { $0.pause } }

    /// Whether a request like this wouldn't be sent now. Ask before any work for it.
    package func isPaused(_ request: AssistantRequest) -> Bool {
        let key = key(for: request)
        return !request.isByHand && pauses.withLock { $0.isPaused(key, now: Date()) }
    }
    package func isPaused(_ job: RequestJob) -> Bool { isPaused(AssistantRequest(instructions: "", prompt: "", isSmall: job == .translation, job: job)) }

    /// The user changed something that may help, such as the key.
    package func startOver() {
        pauses.withLock { $0.startOver() }
        onChange()
    }

    private func key(for request: AssistantRequest) -> RequestPauses.Key {
        var usesTools = true
        if case .none = request.tools { usesTools = false }
        return .init(model: base.modelName(for: request) ?? (request.isSmall ? "small" : "main"), usesTools: usesTools)
    }

    package func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
        let key = key(for: request)
        guard let ticket = pauses.withLock({ $0.begin(key, job: request.job, isByHand: request.isByHand, now: Date()) }) else {
            return AsyncThrowingStream { $0.finish(throwing: AssistantPaused()) }
        }
        let parts = base.stream(request)
        return AsyncThrowingStream { continuation in
            let task = Task {
                var isEnded = false
                func end(_ outcome: RequestPauses.Outcome) {
                    guard !isEnded else { return }
                    isEnded = true
                    let changed = pauses.withLock { pauses in
                        let before = pauses.pause
                        pauses.end(ticket, outcome, now: Date())
                        return pauses.pause != before
                    }
                    if changed { onChange() }
                }
                do {
                    for try await part in parts {
                        if case .reply = part { end(.worked) }  // Before it is passed on: whoever waits for it stops listening then.
                        continuation.yield(part)
                    }
                    end(.unknown)
                    continuation.finish()
                } catch {
                    end(Task.isCancelled ? .unknown : Self.outcome(error, of: request))
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func outcome(_ error: any Error, of request: AssistantRequest) -> RequestPauses.Outcome {
        if error is CancellationError { return .unknown }
        let error = error as? ClaudeError ?? .failed(error.localizedDescription)
        if error == .wrongFormat { return .worked }  // It answered.
        // A line to translate gets five seconds, which says little about the others.
        if error == .timedOut, request.timeout < .seconds(10) { return .unknown }
        return .failed(error)
    }

    package func account() async throws -> ClaudeAccount { try await base.account() }
    package func prepare(_ request: AssistantRequest) { if !isPaused(request) { base.prepare(request) } }
    package func stopWaiting() { base.stopWaiting() }
    package func modelName(for request: AssistantRequest) -> String? { base.modelName(for: request) }
    package var lookups: Set<LookupKind> { base.lookups }
    package var translatesLines: Bool { base.translatesLines }
    package var canLookUp: Bool { base.canLookUp }
    package func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { try await base.lookUpTools(timeout: timeout) }
}
