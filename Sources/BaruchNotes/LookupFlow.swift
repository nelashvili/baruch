import BaruchBlood
import Foundation

/// One lookup for something that was said, from the line that calls for it to what came of it: what `CallLookups` decides. The rules are in
/// lookups.blood, which also says what each event and action is for. This has no clock, sends nothing and has nothing of what was found.
///
/// The state is kept here and goes to the core with each event. So after a trap nothing is lost: Swift answers that one event, and the core the next.
struct LookupFlow: Equatable, Sendable {
    /// Why a request brought nothing, as far as it matters here.
    enum Problem: Int, Sendable { case paused, timedOut, other }
    enum Reason: Int, Sendable { case words, file }

    /// Times are in milliseconds.
    struct Settings: Equatable, Sendable {
        var settling = 1_000, limit = 25_000, choiceLimit = 10_000, listingLimit = 10_000
        var fresh = 20_000, touchInterval = 20_000, most = CallLookups.maximum
        var grace = 5_000
    }

    struct Moment: Equatable, Sendable {
        var at: Int
        /// What is left alone right now, for what nobody asked for.
        var isChoicePaused = false, areAccountsPaused = false
    }

    enum Event: Equatable, Sendable {
        case heard(line: Int, reason: Reason?, isLate: Bool)
        case ask
        case chosen(request: Int, kind: LookupKind?, query: String, lastLine: Int?)
        case listed(request: Int)
        case found(request: Int, hasFacts: Bool)
        case failed(request: Int, Problem)
        case allowed(accounts: Bool, web: Bool)
        case files(hasAny: Bool, lostAny: Bool)
        case factsGone(request: Int)
        case quiet(Bool)
        case tick
        case stop
    }

    enum Action: Equatable, Sendable {
        case noticed(line: Int)
        case began(lookup: Int, isByHand: Bool)
        case choose(request: Int, earlier: [String], cued: Int?, dealtWith: Int?, isByHand: Bool, by: Int)
        case decided(LookupKind?, query: String)
        case dropped(query: String)
        case listTools(request: Int, by: Int)
        case searchFiles(request: Int, query: String, isByHand: Bool, by: Int)
        /// `tools` is the request that listed them.
        case searchAccounts(request: Int, query: String, tools: Int, isByHand: Bool, by: Int)
        case searchWeb(request: Int, query: String, isByHand: Bool, by: Int)
        case cancel(request: Int)
        case withdraw(lookup: Int)
        case ended(lookup: Int, kind: LookupKind?, query: String, Outcome)
        /// `facts` is the request that brought them, here and in `Outcome`.
        case showAgain(lookup: Int, kind: LookupKind, query: String, facts: Found)
    }

    enum Outcome: Equatable, Sendable { case found(Found), nothing, failed(Problem) }

    /// Which facts, never what they say.
    struct Found: Equatable, Sendable {
        enum Source: Int, Sendable { case accounts, files, web, briefing }
        var request: Int, from: Source
    }

    enum Stage: Equatable, Sendable {
        case settling(until: Int)
        case choosing(request: Int, by: Int)
        case listing(request: Int, by: Int, query: String)
        case searching(request: Int, by: Int, LookupKind, query: String)
    }
    struct Run: Equatable, Sendable {
        var lookup: Int, isByHand: Bool, end: Int, stage: Stage
    }
    struct Tried: Equatable, Sendable {
        var kind: LookupKind, query: String, facts: Found?
    }

    var accounts = false, web = false, hasFiles = false
    var isQuiet = false, isOver = false
    var run: Run?
    var waiting: Int?, cued: Int?, dealtWith: Int?, lastLine: Int?, touched: Int?
    var count = 0
    var tried: [Tried] = []
    var nextID = 1

    /// Whether a request is under way.
    var isWaiting: Bool {
        switch run?.stage {
        case nil, .settling: false
        case .choosing, .listing, .searching: true
        }
    }

    /// What to do now, and when to send the next `.tick` if nothing else happens before. `traps` is for tests: while a request is under way,
    /// the core then gets a time that nothing can be taken from, and really traps.
    mutating func step(_ event: Event, _ settings: Settings, now: Moment, traps: Bool = false) -> (actions: [Action], wakeAt: Int?) {
        let before = self
        let came = CoreFunction.lookupsStep.ask {
            $0.put(before)
            $0.put(settings)
            var now = now
            if traps, before.isWaiting { now.at = .min }
            $0.put(now)
            $0.put(event)
        } read: { try (state: $0.lookupFlow(), actions: $0.list { try $0.lookupAction() }, wakeAt: $0.optional { try $0.number() }) } orSwift: {
            var after = before
            let actions = after.stepInSwift(event, settings, now: now)
            return (after, actions, after.wakeAtInSwift(settings))
        }
        self = came.state
        return (came.actions, came.wakeAt)
    }

    /// How many of the last lines to look something up for.
    static func newCount(_ lines: [Int], cued: Int?, dealtWith: Int?, isByHand: Bool) -> Int {
        CoreFunction.lookupsNewCount.ask {
            $0.put(lines) { $0.put(count: $1) }
            $0.put(id: cued)
            $0.put(id: dealtWith)
            $0.put(isByHand)
        } read: { try $0.count() } orSwift: { newCountInSwift(lines, cued: cued, dealtWith: dealtWith, isByHand: isByHand) }
    }
}

// As lookups.blood has them.

extension Packer {
    mutating func put(id: Int?) { put(id) { $0.put(count: $1) } }
    fileprivate mutating func put(_ found: LookupFlow.Found) {
        put(count: found.request)
        put(count: found.from.rawValue)
    }

    fileprivate mutating func put(_ settings: LookupFlow.Settings) {
        for time in [settings.settling, settings.limit, settings.choiceLimit, settings.listingLimit, settings.fresh, settings.touchInterval] { put(time) }
        put(count: settings.most)
        put(settings.grace)
    }

    fileprivate mutating func put(_ now: LookupFlow.Moment) {
        put(now.at)
        put(now.isChoicePaused)
        put(now.areAccountsPaused)
    }

    fileprivate mutating func put(_ event: LookupFlow.Event) {
        switch event {
        case .heard(let line, let reason, let isLate):
            put(count: 0)
            put(count: line)
            put(reason) { $0.put(count: $1.rawValue) }
            put(isLate)
        case .ask: put(count: 1)
        case .chosen(let request, let kind, let query, let lastLine):
            put(count: 2)
            put(count: request)
            put(kind) { $0.put($1) }
            put(query)
            put(id: lastLine)
        case .listed(let request):
            put(count: 3)
            put(count: request)
        case .found(let request, let hasFacts):
            put(count: 4)
            put(count: request)
            put(hasFacts)
        case .failed(let request, let problem):
            put(count: 5)
            put(count: request)
            put(count: problem.rawValue)
        case .allowed(let accounts, let web):
            put(count: 6)
            put(accounts)
            put(web)
        case .files(let hasAny, let lostAny):
            put(count: 7)
            put(hasAny)
            put(lostAny)
        case .factsGone(let request):
            put(count: 8)
            put(count: request)
        case .quiet(let isOn):
            put(count: 9)
            put(isOn)
        case .tick: put(count: 10)
        case .stop: put(count: 11)
        }
    }

    fileprivate mutating func put(_ flow: LookupFlow) {
        for flag in [flow.accounts, flow.web, flow.hasFiles, flow.isQuiet, flow.isOver] { put(flag) }
        put(flow.run) {
            $0.put(count: $1.lookup)
            $0.put($1.isByHand)
            $0.put($1.end)
            switch $1.stage {
            case .settling(let until):
                $0.put(count: 0)
                $0.put(until)
            case .choosing(let request, let by):
                $0.put(count: 1)
                $0.put(count: request)
                $0.put(by)
            case .listing(let request, let by, let query):
                $0.put(count: 2)
                $0.put(count: request)
                $0.put(by)
                $0.put(query)
            case .searching(let request, let by, let kind, let query):
                $0.put(count: 3)
                $0.put(count: request)
                $0.put(by)
                $0.put(kind)
                $0.put(query)
            }
        }
        put(flow.waiting)
        put(id: flow.cued)
        put(id: flow.dealtWith)
        put(id: flow.lastLine)
        put(flow.touched)
        put(count: flow.count)
        put(flow.tried) {
            $0.put($1.kind)
            $0.put($1.query)
            $0.put($1.facts) { $0.put($1) }
        }
        put(count: flow.nextID)
    }
}

extension Unpacker {
    mutating func id() throws -> Int? { try optional { try $0.count() } }
    mutating func choice<Item>(of items: [Item]) throws -> Item {
        let place = try count()
        guard items.indices.contains(place) else { throw CoreError.unreadable }
        return items[place]
    }
    mutating func known<Value: RawRepresentable>() throws -> Value where Value.RawValue == Int {
        guard let value = Value(rawValue: try count()) else { throw CoreError.unreadable }
        return value
    }
    mutating func lookupKind() throws -> LookupKind { try choice(of: LookupKind.allCases) }
    fileprivate mutating func found() throws -> LookupFlow.Found { .init(request: try count(), from: try known()) }

    fileprivate mutating func lookupAction() throws -> LookupFlow.Action {
        switch try count() {
        case 0: .noticed(line: try count())
        case 1: .began(lookup: try count(), isByHand: try bool())
        case 2: .choose(request: try count(), earlier: try texts(), cued: try id(), dealtWith: try id(), isByHand: try bool(), by: try number())
        case 3: .decided(try optional { try $0.lookupKind() }, query: try text())
        case 4: .dropped(query: try text())
        case 5: .listTools(request: try count(), by: try number())
        case 6: .searchFiles(request: try count(), query: try text(), isByHand: try bool(), by: try number())
        case 7: .searchAccounts(request: try count(), query: try text(), tools: try count(), isByHand: try bool(), by: try number())
        case 8: .searchWeb(request: try count(), query: try text(), isByHand: try bool(), by: try number())
        case 9: .cancel(request: try count())
        case 10: .withdraw(lookup: try count())
        case 11: .ended(lookup: try count(), kind: try optional { try $0.lookupKind() }, query: try text(), try outcome())
        case 12: .showAgain(lookup: try count(), kind: try lookupKind(), query: try text(), facts: try found())
        default: throw CoreError.unreadable
        }
    }

    private mutating func outcome() throws -> LookupFlow.Outcome {
        switch try count() {
        case 0: .found(try found())
        case 1: .nothing
        case 2: .failed(try known())
        default: throw CoreError.unreadable
        }
    }

    fileprivate mutating func lookupFlow() throws -> LookupFlow {
        var flow = LookupFlow()
        (flow.accounts, flow.web, flow.hasFiles) = (try bool(), try bool(), try bool())
        (flow.isQuiet, flow.isOver) = (try bool(), try bool())
        flow.run = try optional {
            .init(lookup: try $0.count(), isByHand: try $0.bool(), end: try $0.number(), stage: try $0.lookupStage())
        }
        flow.waiting = try optional { try $0.number() }
        (flow.cued, flow.dealtWith, flow.lastLine) = (try id(), try id(), try id())
        flow.touched = try optional { try $0.number() }
        flow.count = try count()
        flow.tried = try list { .init(kind: try $0.lookupKind(), query: try $0.text(), facts: try $0.optional { try $0.found() }) }
        flow.nextID = try count()
        return flow
    }

    private mutating func lookupStage() throws -> LookupFlow.Stage {
        switch try count() {
        case 0: .settling(until: try number())
        case 1: .choosing(request: try count(), by: try number())
        case 2: .listing(request: try count(), by: try number(), query: try text())
        case 3: .searching(request: try count(), by: try number(), try lookupKind(), query: try text())
        default: throw CoreError.unreadable
        }
    }
}
