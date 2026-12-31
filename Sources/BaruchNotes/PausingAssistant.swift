import BaruchBlood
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

/// When the AI is left alone. It only counts and compares times, and `PausingAssistant` does what it says. How it counts is in pauses.blood.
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
        let tries: [Key]
    }

    struct Outage {
        let key: Key
        /// Of the first failure.
        let since: Date
        var pause: AssistantPause
        var wait = 0
        /// Each finds out with one request whether it is over. For a limit, one request does so for all.
        var trying: Set<Key> = []
        /// When others than `key` get their first try. A model that keeps failing mustn't stop one that may work.
        var firstTry: Date
        /// Of those others, the ones whose try failed as well.
        var alsoFailed: Set<Key> = []

        init(key: Key, since: Date, pause: AssistantPause) { (self.key, self.since, self.pause, firstTry) = (key, since, pause, pause.until) }
    }
    var outages: [Outage] = []
    var failures: [Key: (count: Int, since: Date)] = [:]
    var lastWorked: [Key: Date] = [:]
    /// What answers and notes were last asked with.
    var main = Key(model: "main")

    func isPaused(_ key: Key, now: Date) -> Bool {
        guard !outages.isEmpty else { return false }
        return CoreFunction.isPaused.ask {
            $0.put(self)
            $0.put(key)
            $0.put(now)
        } read: { try $0.bool() } orSwift: { isPausedInSwift(key, now: now) }
    }

    /// Nil if it must wait. `end` has to follow.
    mutating func begin(_ key: Key, job: RequestJob, isByHand: Bool, now: Date) -> Ticket? {
        var after = self
        let ticket: Ticket? = CoreFunction.beginRequest.ask {
            $0.put(self)
            $0.put(key)
            $0.put(job)
            $0.put(isByHand)
            $0.put(now)
        } read: {
            after = try $0.pauses(errors: outages.map(\.pause.error))
            return try $0.optional { try $0.list { try $0.key() } }.map { Ticket(key: key, job: job, began: now, tries: $0) }
        } orSwift: {
            after = self
            return after.beginInSwift(key, job: job, isByHand: isByHand, now: now)
        }
        self = after
        return ticket
    }

    mutating func end(_ ticket: Ticket, _ outcome: Outcome, now: Date) {
        self = CoreFunction.endRequest.ask {
            $0.put(self)
            $0.put(ticket.key)
            $0.put(ticket.job)
            $0.put(ticket.began)
            $0.put(ticket.tries) { $0.put($1) }
            switch outcome {
            case .worked: $0.put(count: 0)
            case .failed(let error):
                $0.put(count: 1)
                $0.put(error, number: outages.count)
            case .unknown: $0.put(count: 2)
            }
            $0.put(now)
        } read: {
            var errors = outages.map(\.pause.error)
            if case .failed(let error) = outcome { errors.append(error) }
            return try $0.pauses(errors: errors)
        } orSwift: {
            var after = self
            after.endInSwift(ticket, outcome, now: now)
            return after
        }
    }

    /// The one to tell the user about: what holds up the most.
    var pause: AssistantPause? {
        guard !outages.isEmpty else { return nil }
        return CoreFunction.shownPause.ask { $0.put(self) } read: {
            try $0.optional {
                let place = try $0.count()
                guard outages.indices.contains(place) else { throw CoreError.unreadable }
                var pause = outages[place].pause
                pause.isOnlyLookups = try $0.bool()
                return pause
            }
        } orSwift: { pauseInSwift }
    }

    mutating func startOver() { self = .init() }
}

// The state as pauses.blood has it. Times are as Swift keeps them, in seconds since 2001, so none is rounded on the way.

extension Packer {
    fileprivate mutating func put(_ time: Date) { put(time.timeIntervalSinceReferenceDate) }

    fileprivate mutating func put(_ job: RequestJob) { put(count: RequestJob.allCases.firstIndex(of: job)!) }

    fileprivate mutating func put(_ key: RequestPauses.Key) {
        put(key.model)
        put(key.usesTools)
    }

    /// Only what tells failures apart. The words for the user stay here, and the core gives back the number.
    fileprivate mutating func put(_ error: ClaudeError, number: Int) {
        put(count: number)
        switch error {
        case .usageLimit(let reset, let limit):
            put(count: 0)
            put(reset) { $0.put($1) }
            put(limit?.kind == .model)
            put(limit?.model)
        case .failed(_, let reason):
            put(count: 1)
            put(count: ClaudeError.Reason.allCases.firstIndex(of: reason)!)
        default: put(count: 2)
        }
    }

    fileprivate mutating func put(_ pauses: RequestPauses) {
        put(pauses.outages.enumerated().map { ($0, $1) }) { packer, item in
            let (number, outage) = item
            packer.put(outage.key)
            packer.put(outage.since)
            packer.put(outage.pause.error, number: number)
            packer.put(outage.pause.until)
            packer.put(outage.pause.job)
            packer.put(count: outage.wait)
            packer.put(outage.trying) { $0.put($1) }
            packer.put(outage.firstTry)
            packer.put(outage.alsoFailed) { $0.put($1) }
        }
        put(pauses.failures) {
            $0.put($1.key)
            $0.put($1.value.count)
            $0.put($1.value.since)
        }
        put(pauses.lastWorked) {
            $0.put($1.key)
            $0.put($1.value)
        }
        put(pauses.main)
    }
}

extension Unpacker {
    fileprivate mutating func time() throws -> Date { Date(timeIntervalSinceReferenceDate: try double()) }
    fileprivate mutating func key() throws -> RequestPauses.Key { .init(model: try text(), usesTools: try bool()) }

    private mutating func one<Item>(of items: [Item]) throws -> Item {
        let place = try count()
        guard items.indices.contains(place) else { throw CoreError.unreadable }
        return items[place]
    }

    private mutating func error(_ errors: [ClaudeError]) throws -> ClaudeError {
        let error = try one(of: errors)
        // What it was told of the error comes back too.
        switch try count() {
        case 0:
            _ = try optional { try $0.time() }
            _ = try bool()
            _ = try optional { try $0.text() }
        case 1: _ = try count()
        default: break
        }
        return error
    }

    fileprivate mutating func pauses(errors: [ClaudeError]) throws -> RequestPauses {
        var result = RequestPauses()
        result.outages = try list {
            let key = try $0.key(), since = try $0.time(), error = try $0.error(errors), until = try $0.time()
            var outage = RequestPauses.Outage(key: key, since: since, pause: .init(error: error, until: until, job: try $0.one(of: RequestJob.allCases)))
            outage.wait = try $0.count()
            outage.trying = Set(try $0.list { try $0.key() })
            outage.firstTry = try $0.time()
            outage.alsoFailed = Set(try $0.list { try $0.key() })
            return outage
        }
        for (key, count, since) in try list({ (try $0.key(), try $0.number(), try $0.time()) }) { result.failures[key] = (count, since) }
        for (key, time) in try list({ (try $0.key(), try $0.time()) }) { result.lastWorked[key] = time }
        result.main = try key()
        return result
    }
}

extension AssistantPause {
    public var limit: UsageLimit? { if case .usageLimit(_, let limit) = error { limit } else { nil } }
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
    package func isPaused(_ job: RequestJob) -> Bool { isPaused(AssistantRequest(instructions: "", prompt: "", isSmall: [.translation, .lookupChoice, .jargon].contains(job), job: job)) }

    /// The user changed something that may help, such as the key.
    package func startOver() {
        pauses.withLock { $0.startOver() }
        changed()
    }

    private func changed() {
        leaveAlone()
        onChange()
    }

    /// Says what nothing has to be ready for, and again once a pause is over: nothing else happens then.
    private func leaveAlone() {
        base.leaveAlone(RequestJob.live.filter(isPaused))
        let now = Date()
        let next = pauses.withLock { $0.outages.map(\.pause.until).filter { $0 > now }.min() }
        pauseEnds.withLock {
            $0?.cancel()
            $0 = next.map { next in
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(min(next.timeIntervalSince(now), 86_400) + 0.05))
                    if !Task.isCancelled { self?.leaveAlone() }
                }
            }
        }
    }
    private let pauseEnds = Mutex<Task<Void, Never>?>(nil)
    deinit { pauseEnds.withLock { $0?.cancel() } }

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
                    if changed { self.changed() }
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
        let seconds = request.timeout / .seconds(1)
        let works: Bool? = CoreFunction.requestEnding.ask {
            // Its cases: replied, left off, wrong format, timed out and failed.
            switch error {
            case .wrongFormat: $0.put(count: 2)
            case .timedOut:
                $0.put(count: 3)
                $0.put(seconds)
            default: $0.put(count: 4)
            }
        } read: { try [true, false, nil][min($0.count(), 2)] } orSwift: { RequestPauses.works(after: error, within: seconds) }
        return switch works {
        case true?: .worked
        case false?: .failed(error)
        case nil: .unknown
        }
    }

    package func account() async throws -> ClaudeAccount { try await base.account() }
    package func prepare(_ request: AssistantRequest) { if !isPaused(request) { base.prepare(request) } }
    package func prepareOnce(_ request: AssistantRequest) { if !isPaused(request) { base.prepareOnce(request) } }
    package func letGo(of job: RequestJob) { base.letGo(of: job) }
    package func stopWaiting() { base.stopWaiting() }
    package func modelName(for request: AssistantRequest) -> String? { base.modelName(for: request) }
    package var lookups: Set<LookupKind> { base.lookups }
    package var translatesLines: Bool { base.translatesLines }
    package var canLookUp: Bool { base.canLookUp }
    package func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { try await base.lookUpTools(timeout: timeout) }
}
