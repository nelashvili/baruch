import BaruchBlood
import BaruchCore
import BaruchNotes
import Foundation

/// What gets translated next, and when to ask whether a language can be translated: what `LineTranslator` decides. The rules are in
/// translations.blood, which also says what each event and action is for. As in `LookupFlow`, the state is kept here and goes to the core with
/// each event, so after a trap nothing is lost. Lines and questions are numbers, and their texts stay with `LineTranslator`.
struct TranslationQueue: Equatable, Sendable {
    enum Target: Hashable, Sendable { case line(Int), question(Int) }
    struct Question: Equatable, Sendable { var id: Int, language: CallLanguage? }

    enum Event: Equatable, Sendable {
        case start(into: CallLanguage?)
        case line(Int, CallLanguage, isEarlier: Bool)
        case gone([Int])
        case questions([Question])
        case recheck
        case turn
        case answered(request: Int, TranslationAvailability)
        case translated(request: Int, hasText: Bool)
        case tick
    }

    enum Action: Equatable, Sendable {
        case takeTurn
        case askAbout(request: Int, CallLanguage)
        case translate(request: Int, Target, CallLanguage)
        case cancel(request: Int)
        case show(Target, request: Int)
    }

    struct Job: Equatable, Sendable { var target: Target, language: CallLanguage, isEarlier: Bool }
    enum Stage: Equatable, Sendable { case asking(request: Int, hasFailed: Bool), translating(request: Int, by: Int) }
    struct Current: Equatable, Sendable { var job: Job, isGone: Bool, stage: Stage }
    struct Known: Equatable, Sendable { var language: CallLanguage, availability: TranslationAvailability?, answer: Int }
    struct Check: Equatable, Sendable { var id: Int, request: Int, languages: [CallLanguage] }
    enum Turn: Equatable, Sendable { case work, check(Int) }
    struct Failure: Equatable, Sendable { var target: Target, count: Int }

    var into: CallLanguage?
    var takesQuestions = false
    var newQuestions: [Job] = [], newLines: [Job] = [], earlierLines: [Job] = []
    var isWorking = false
    var current: Current?
    var onScreen: [Int] = [], done: [Int] = []
    var failures: [Failure] = []
    var known: [Known] = []
    var checks: [Check] = []
    var turns: [Turn] = []
    var nextID = 1

    struct Next { var actions: [Action], wakeAt: Int?, hasLinesLeft: Bool }

    /// Times are in milliseconds. `traps` is for tests, as in `LookupFlow`.
    mutating func step(_ event: Event, patience: Int, now: Int, traps: Bool = false) -> Next {
        let before = self
        let came = CoreFunction.translationsStep.ask(room: 2048 + 12 * (newLines.count + earlierLines.count + done.count)) {
            $0.put(before)
            $0.put(patience)
            $0.put(traps && before.wakeAtInSwift != nil ? .min : now)
            $0.put(event)
        } read: {
            (state: try $0.translationQueue(), next: Next(actions: try $0.list { try $0.translationAction() }, wakeAt: try $0.optional { try $0.number() }, hasLinesLeft: try $0.bool()))
        } orSwift: {
            var after = before
            let actions = after.stepInSwift(event, patience: patience, now: now)
            return (after, Next(actions: actions, wakeAt: after.wakeAtInSwift, hasLinesLeft: after.hasLinesLeftInSwift))
        }
        self = came.state
        return came.next
    }
}

/// How long the AI that translates is left alone: rests.blood.
struct TranslationRests: Equatable, Sendable {
    enum Problem: Int, Sendable, CaseIterable { case usageLimit, notLoggedIn, notInstalled, unavailable, other }

    /// In a row.
    var failures = 0
    /// In milliseconds, as `now`.
    var until: Int?

    mutating func failed(_ problem: Problem, pause: Int, now: Int) {
        let before = self
        self = CoreFunction.restsFailed.ask {
            $0.put(count: before.failures)
            $0.put(before.until)
            $0.put(count: problem.rawValue)
            $0.put(pause)
            $0.put(now)
        } read: { .init(failures: try $0.count(), until: try $0.optional { try $0.number() }) } orSwift: { before.afterInSwift(problem, pause: pause, now: now) }
    }
}

// As translations.blood has them.

extension Packer {
    private mutating func put(_ language: CallLanguage) { put(count: CallLanguage.allCases.firstIndex(of: language)!) }
    private mutating func put(_ language: CallLanguage?) { put(language) { $0.put($1) } }
    private mutating func put(_ availability: TranslationAvailability) { put(count: TranslationAvailability.allCases.firstIndex(of: availability)!) }

    private mutating func put(_ target: TranslationQueue.Target) {
        switch target {
        case .line(let id): put(count: 0); put(count: id)
        case .question(let id): put(count: 1); put(count: id)
        }
    }

    private mutating func put(_ job: TranslationQueue.Job) {
        put(job.target)
        put(job.language)
        put(job.isEarlier)
    }

    fileprivate mutating func put(_ event: TranslationQueue.Event) {
        switch event {
        case .start(let into):
            put(count: 0)
            put(into)
            // `Self.language(of:)` only tells these two apart.
            put(into.map([.english, .hebrew].contains) ?? false)
        case .line(let id, let language, let isEarlier):
            put(count: 1)
            put(count: id)
            put(language)
            put(isEarlier)
        case .gone(let lines):
            put(count: 2)
            put(lines) { $0.put(count: $1) }
        case .questions(let all):
            put(count: 3)
            put(all) {
                $0.put(count: $1.id)
                $0.put($1.language)
            }
        case .recheck: put(count: 4)
        case .turn: put(count: 5)
        case .answered(let request, let availability):
            put(count: 6)
            put(count: request)
            put(availability)
        case .translated(let request, let hasText):
            put(count: 7)
            put(count: request)
            put(hasText)
        case .tick: put(count: 8)
        }
    }

    fileprivate mutating func put(_ queue: TranslationQueue) {
        put(queue.into)
        put(queue.takesQuestions)
        for jobs in [queue.newQuestions, queue.newLines, queue.earlierLines] { put(jobs) { $0.put($1) } }
        put(queue.isWorking)
        put(queue.current) {
            $0.put($1.job)
            $0.put($1.isGone)
            switch $1.stage {
            case .asking(let request, let hasFailed):
                $0.put(count: 0)
                $0.put(count: request)
                $0.put(hasFailed)
            case .translating(let request, let by):
                $0.put(count: 1)
                $0.put(count: request)
                $0.put(by)
            }
        }
        for ids in [queue.onScreen, queue.done] { put(ids) { $0.put(count: $1) } }
        put(queue.failures) {
            $0.put($1.target)
            $0.put(count: $1.count)
        }
        put(queue.known) {
            $0.put($1.language)
            $0.put($1.availability) { $0.put($1) }
            $0.put(count: $1.answer)
        }
        put(queue.checks) {
            $0.put(count: $1.id)
            $0.put(count: $1.request)
            $0.put($1.languages) { $0.put($1) }
        }
        put(queue.turns) {
            switch $1 {
            case .work: $0.put(count: 0)
            case .check(let id): $0.put(count: 1); $0.put(count: id)
            }
        }
        put(count: queue.nextID)
    }
}

extension Unpacker {
    private mutating func one<Item>(among items: [Item]) throws -> Item {
        let place = try count()
        guard items.indices.contains(place) else { throw CoreError.unreadable }
        return items[place]
    }
    private mutating func language() throws -> CallLanguage { try one(among: CallLanguage.allCases) }
    private mutating func ids() throws -> [Int] { try list { try $0.count() } }

    private mutating func target() throws -> TranslationQueue.Target {
        switch try count() {
        case 0: .line(try count())
        case 1: .question(try count())
        default: throw CoreError.unreadable
        }
    }

    private mutating func jobs() throws -> [TranslationQueue.Job] {
        try list { .init(target: try $0.target(), language: try $0.language(), isEarlier: try $0.bool()) }
    }

    fileprivate mutating func translationAction() throws -> TranslationQueue.Action {
        switch try count() {
        case 0: .takeTurn
        case 1: .askAbout(request: try count(), try language())
        case 2: .translate(request: try count(), try target(), try language())
        case 3: .cancel(request: try count())
        case 4: .show(try target(), request: try count())
        default: throw CoreError.unreadable
        }
    }

    fileprivate mutating func translationQueue() throws -> TranslationQueue {
        var queue = TranslationQueue()
        queue.into = try optional { try $0.language() }
        queue.takesQuestions = try bool()
        (queue.newQuestions, queue.newLines, queue.earlierLines) = (try jobs(), try jobs(), try jobs())
        queue.isWorking = try bool()
        queue.current = try optional {
            let job = TranslationQueue.Job(target: try $0.target(), language: try $0.language(), isEarlier: try $0.bool()), isGone = try $0.bool()
            switch try $0.count() {
            case 0: return .init(job: job, isGone: isGone, stage: .asking(request: try $0.count(), hasFailed: try $0.bool()))
            case 1: return .init(job: job, isGone: isGone, stage: .translating(request: try $0.count(), by: try $0.number()))
            default: throw CoreError.unreadable
            }
        }
        (queue.onScreen, queue.done) = (try ids(), try ids())
        queue.failures = try list { .init(target: try $0.target(), count: try $0.count()) }
        queue.known = try list { .init(language: try $0.language(), availability: try $0.optional { try $0.one(among: TranslationAvailability.allCases) }, answer: try $0.count()) }
        queue.checks = try list { .init(id: try $0.count(), request: try $0.count(), languages: try $0.list { try $0.language() }) }
        queue.turns = try list {
            switch try $0.count() {
            case 0: .work
            case 1: .check(try $0.count())
            default: throw CoreError.unreadable
            }
        }
        queue.nextID = try count()
        return queue
    }
}
