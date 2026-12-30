import CBaruchCore

/// Which programs to keep started for the next requests: ready.blood. One thread at a time. Times are in milliseconds, from a clock that doesn't go
/// back. Open for tests, which make it fail.
open class BloodReady {
    /// The most important first.
    public enum Job: UInt32, Sendable, CaseIterable { case answer, lookupChoice, translation, hints, translationBack }

    /// All that makes one program differ from another.
    public struct Recipe: Equatable, Sendable {
        public var model: String
        /// Not one of these waits without the lock.
        public var isLockLifted: Bool
        /// The whole command line, and the login where the program goes by one.
        public var command: String

        public init(model: String, isLockLifted: Bool, command: String) { (self.model, self.isLockLifted, self.command) = (model, isLockLifted, command) }
    }

    public enum Event: Sendable {
        case keep(Job, Recipe), need(Job, Recipe), take(Job, Recipe), forget(Job)
        case started(UInt64), failed(UInt64)
        case paused(all: Bool, models: [String]), modelMissing(String)
        case tick, end
    }

    public enum Action: Equatable, Sendable {
        /// With what was last given for the job.
        case start(UInt64, Job)
        case stop(UInt64), use(UInt64), startCold
    }

    private let handle: UInt64

    public init(most: Int) throws {
        handle = try checked { baruch_ready_new(UInt64(most)) }
        guard handle != 0 else { throw CoreError.noHandle }
    }

    deinit { _ = baruch_ready_free(handle) }

    /// What to do now, and when to send the next `tick` if nothing happens before.
    open func step(_ event: Event, at now: Int64) throws -> (actions: [Action], wakeAt: Int64?) {
        func with(_ job: Job, _ recipe: Recipe, _ call: (UInt64, Int64, UInt32, UnsafePointer<UInt8>?, Int, UInt32, Bool, UnsafePointer<UInt8>?, Int) -> Int64) throws -> Int64 {
            var model = recipe.model, command = recipe.command
            return try model.withUTF8 { model in
                // None of them has tools: 0.
                try command.withUTF8 { command in try checked { call(handle, now, job.rawValue, model.baseAddress, model.count, 0, recipe.isLockLifted, command.baseAddress, command.count) } }
            }
        }
        func with(_ text: String, _ call: (UnsafePointer<UInt8>?, Int) -> Int64) throws -> Int64 {
            var text = text
            return try text.withUTF8 { text in try checked { call(text.baseAddress, text.count) } }
        }
        let count = switch event {
        case .keep(let job, let recipe): try with(job, recipe, baruch_ready_keep)
        case .need(let job, let recipe): try with(job, recipe, baruch_ready_need)
        case .take(let job, let recipe): try with(job, recipe, baruch_ready_take)
        case .forget(let job): try checked { baruch_ready_forget(handle, now, job.rawValue) }
        case .started(let id): try checked { baruch_ready_started(handle, now, id) }
        case .failed(let id): try checked { baruch_ready_failed(handle, now, id) }
        case .paused(let all, let models): try with(models.joined(separator: "\n")) { baruch_ready_paused(handle, now, all, $0, $1) }
        case .modelMissing(let model): try with(model) { baruch_ready_model_missing(handle, now, $0, $1) }
        case .tick: try checked { baruch_ready_tick(handle, now) }
        case .end: try checked { baruch_ready_end(handle, now) }
        }
        guard count >= 0 else { throw count == -1 ? CoreError.noHandle : .unreadable }
        let actions = try (0..<count).map { _ in
            var id: UInt64 = 0, job: UInt32 = 0
            switch try checked({ baruch_ready_next(handle, &id, &job) }) {
            case 1:
                guard let job = Job(rawValue: job) else { throw CoreError.unreadable }
                return Action.start(id, job)
            case 2: return .stop(id)
            case 3: return .use(id)
            case 4: return .startCold
            default: throw CoreError.unreadable
            }
        }
        let wakeAt = try checked { baruch_ready_wake_at(handle) }
        return (actions, wakeAt < 0 ? nil : wakeAt)
    }
}
