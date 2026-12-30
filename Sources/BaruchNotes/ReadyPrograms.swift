import BaruchBlood
import Foundation
import Synchronization

/// A program that has started and waits for a request.
protocol ReadyProgram: Sendable {
    var isRunning: Bool { get }
    /// For one that got no request, or whose request is over.
    func end()
    /// Once it has ended, for whatever reason.
    func whenEnded(_ work: @escaping @Sendable () -> Void)
}

extension ChildProcess.Waiting: ReadyProgram {
    func end() { cancel() }
}
extension CopilotRun: ReadyProgram {
    var isRunning: Bool { program.isRunning }
    func whenEnded(_ work: @escaping @Sendable () -> Void) { program.whenEnded(work) }
}

/// Keeps programs started for what a call asks most, so that a request doesn't wait for one to start. Which ones is decided in Blood (ready.blood).
///
/// One that waits was given its command line and nothing else: whoever takes it is the first to send it anything. Any thread may use this. If the
/// core fails, all that wait are stopped, and `isWorking` says so: `ClaudeCLI` then goes on as it did before (`Standby`).
final class ReadyPrograms<Program: ReadyProgram>: Sendable {
    typealias Job = BloodReady.Job
    typealias Recipe = BloodReady.Recipe
    typealias Start = @Sendable () throws -> Program

    private struct State {
        /// Nil once it has failed.
        var core: BloodReady?
        /// How to start one for a job, as it was last said.
        var starts: [Job: Start] = [:]
        /// Started, or about to be if there is no program yet.
        var waiting: [UInt64: Program?] = [:]
        var wakeAt: Int64?
    }
    private let state: Mutex<State>
    private let began = ContinuousClock.now
    /// Starting one takes a few milliseconds, which neither the interface nor a request that is on its way should wait for.
    private let queue = DispatchQueue(label: "ready programs")

    /// Nil if none may wait, or without the core.
    init?(most: Int, core: (Int) throws -> BloodReady = BloodReady.init(most:)) {
        guard most > 0, let new = CoreFunction.keeping("ready programs", { Box(try core(most)) }, onFailure: {}) else { return nil }
        state = Mutex(State(core: new.core))
    }
    private struct Box: @unchecked Sendable {
        let core: BloodReady
        init(_ core: BloodReady) { self.core = core }
    }

    var isWorking: Bool { state.withLock { $0.core != nil } }
    /// For tests.
    var count: Int { state.withLock { $0.waiting.count } }

    /// Has one ready from now on, and another whenever it is taken.
    func keep(_ job: Job, _ recipe: Recipe, start: @escaping Start) { tell(.keep(job, recipe), start: (job, start)) }
    /// Has one ready this once.
    func need(_ job: Job, _ recipe: Recipe, start: @escaping Start) { tell(.need(job, recipe), start: (job, start)) }
    func forget(_ job: Job) { tell(.forget(job)) }
    func pause(all: Bool, models: [String]) { tell(.paused(all: all, models: models)) }
    func isMissing(_ model: String) { tell(.modelMissing(model)) }
    /// The call is over. From then on nothing is kept ready.
    func end() { tell(.end) }

    /// The one for this request. Nil if none is ready.
    func take(_ job: Job, _ recipe: Recipe) -> Program? {
        guard let program = tell(.take(job, recipe)) else { return nil }
        if program.isRunning { return program }
        program.end()  // It has just ended by itself.
        return nil
    }

    deinit { state.withLock { for program in $0.waiting.values { program?.end() } } }

    @discardableResult
    private func tell(_ event: BloodReady.Event, start: (job: Job, how: Start)? = nil) -> Program? {
        var used: Program?, ended: [Program] = [], wake: (at: Int64, after: Int)?
        let starts: [(UInt64, Start)] = state.withLock { state in
            guard let core = state.core else { return [] }
            let now = Int((ContinuousClock.now - began) / .milliseconds(1))
            if let start { state.starts[start.job] = start.how }
            guard let came = CoreFunction.keeping("ready programs", { try core.step(event, at: Int64(now)) }, onFailure: {}) else {
                ended = state.waiting.values.compactMap(\.self)
                state = State(core: nil)
                return []
            }
            // One whose time has come and that still didn't start had no room. The next event that makes some starts it.
            let wakeAt = came.wakeAt.flatMap { $0 > now ? $0 : nil }
            if let wakeAt, wakeAt != state.wakeAt { wake = (wakeAt, Int(wakeAt) - now) }
            state.wakeAt = wakeAt
            return came.actions.compactMap { action in
                switch action {
                case .start(let id, let job):
                    state.waiting[id] = .some(nil)
                    return state.starts[job].map { (id, $0) }
                case .stop(let id): if let program = state.waiting.removeValue(forKey: id) ?? nil { ended.append(program) }
                case .use(let id): used = state.waiting.removeValue(forKey: id) ?? nil
                case .startCold: break
                }
                return nil
            }
        }
        for program in ended { program.end() }
        for (id, how) in starts { queue.async { [weak self] in self?.start(id, how) } }
        if let wake {
            queue.asyncAfter(deadline: .now() + .milliseconds(wake.after + 1)) { [weak self] in
                guard let self, state.withLock({ $0.wakeAt == wake.at }) else { return }
                tell(.tick)
            }
        }
        return used
    }

    private func start(_ id: UInt64, _ how: Start) {
        guard state.withLock({ $0.waiting[id] != nil }) else { return }  // No longer wanted.
        guard let program = try? how() else {
            state.withLock { _ = $0.waiting.removeValue(forKey: id) }
            tell(.failed(id))
            return
        }
        let isWanted = state.withLock {
            guard $0.waiting[id] != nil else { return false }
            $0.waiting[id] = program
            return true
        }
        guard isWanted else { return program.end() }
        program.whenEnded { [weak self] in
            guard let self, let gone = state.withLock({ $0.waiting.removeValue(forKey: id) }) else { return }  // Taken or stopped.
            gone?.end()
            tell(.failed(id))
        }
        tell(.started(id))
    }
}

/// Which of the two directions a translation is, by its fixed instructions. A new pair of languages takes the place of the one that was asked for longest
/// ago.
final class TranslationJobs: Sendable {
    /// The last one asked for comes last.
    private let known = Mutex<[(instructions: String, job: BloodReady.Job)]>([])

    func job(for instructions: String, isNew: Bool) -> BloodReady.Job? {
        known.withLock {
            guard let place = $0.firstIndex(where: { $0.instructions == instructions }) else {
                guard isNew else { return nil }
                let job = $0.count < 2 ? [BloodReady.Job.translation, .translationBack][$0.count] : $0.removeFirst().job
                $0.append((instructions, job))
                return job
            }
            $0.append($0.remove(at: place))
            return $0.last?.job
        }
    }
}

enum ReadySwitch {
    /// With false each program waits as before: one for each kind of request, and the next one only once a reply begins.
    static let isOn = true
}

extension ClaudeCLI.Provider {
    /// How many may wait at a time. The other two can't wait for a request.
    var mostReady: Int {
        switch self {
        case .claude: 4
        case .copilot: 1  // Each takes about 250 MB.
        case .codex, .agy: 0
        }
    }
}
