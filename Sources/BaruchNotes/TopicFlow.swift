import BaruchBlood
import Foundation

/// What the call is about: when it is checked, which topic is looked into and which gets one more try. The rest of what `CallLookups` decides.
/// The rules are in topics.blood. As in `LookupFlow`, the state is kept here, and nothing of what was found is in it.
struct TopicFlow: Equatable, Sendable {
    typealias Topic = MatterDecision.Topic
    typealias Problem = LookupFlow.Problem
    typealias Found = LookupFlow.Found

    /// Times are in milliseconds.
    struct Settings: Equatable, Sendable {
        var words = 30, interval = 30_000
        var limit = 75_000, checkLimit = 25_000, listingLimit = 25_000
        var longestTalk = 6_000, most = CallLookups.maximumTopics
        var grace = 5_000
    }

    struct Moment: Equatable, Sendable {
        var at: Int
        var isCheckPaused = false, areAccountsPaused = false
    }

    enum Event: Equatable, Sendable {
        case heard(line: Int, length: Int, words: Int)
        case checked(request: Int, summary: String, Topic?)
        case listed(request: Int)
        /// Of what was read in the accounts, nothing else goes to the core.
        case read(request: Int, hasFacts: Bool, isRightForWeb: Bool)
        case searched(request: Int, hasFacts: Bool)
        case failed(request: Int, Problem)
        case allowed(accounts: Bool, web: Bool)
        case quiet(Bool)
        case tick
        case stop
    }

    enum Action: Equatable, Sendable {
        case check(request: Int, soFar: String, lines: [Int], earlier: [String], by: Int)
        case raised(Topic?, began: Int)
        case dropped(query: String)
        case listTools(request: Int, by: Int)
        /// `tools` is the request that listed them.
        case readAccounts(request: Int, Topic, tools: Int, by: Int)
        case searchWeb(request: Int, query: String, by: Int)
        case cancel(request: Int)
        case ended(card: Int, query: String, Found?, began: Int)
        case added(card: Int, Found?, began: Int)
        case wentWrong(card: Int, query: String, Problem, isWeb: Bool, began: Int)
    }

    struct Unread: Equatable, Sendable { var line: Int, length: Int, words: Int }
    struct Looking: Equatable, Sendable { var topic: Topic, isRetry: Bool, card: Int }
    enum Stage: Equatable, Sendable { case checking(lastLine: Int), listing(Looking), reading(Looking), searching(Looking) }
    struct Run: Equatable, Sendable { var began: Int, request: Int, by: Int, stage: Stage }

    var accounts = false, web = false
    var isQuiet = false, isOver = false
    var unread: [Unread] = []
    var soFar = ""
    var lastCheck: Int?
    var topics: [Topic] = [], failed: [Topic] = []
    var run: Run?
    var nextID = 1

    /// As `LookupFlow.step`.
    mutating func step(_ event: Event, _ settings: Settings, now: Moment, traps: Bool = false) -> (actions: [Action], wakeAt: Int?) {
        let before = self
        let came = CoreFunction.topicsStep.ask(room: 4096) {
            $0.put(before)
            $0.put(settings)
            var now = now
            if traps, before.run != nil { now.at = .min }
            $0.put(now)
            $0.put(event)
        } read: { try (state: $0.topicFlow(), actions: $0.list { try $0.topicAction() }, wakeAt: $0.optional { try $0.number() }) } orSwift: {
            var after = before
            let actions = after.stepInSwift(event, settings, now: now)
            return (after, actions, after.wakeAtInSwift(settings))
        }
        self = came.state
        return (came.actions, came.wakeAt)
    }
}

// As topics.blood has them.

extension Packer {
    fileprivate mutating func put(_ settings: TopicFlow.Settings) {
        put(count: settings.words)
        for time in [settings.interval, settings.limit, settings.checkLimit, settings.listingLimit] { put(time) }
        put(count: settings.longestTalk)
        put(count: settings.most)
        put(settings.grace)
    }

    fileprivate mutating func put(_ now: TopicFlow.Moment) {
        put(now.at)
        put(now.isCheckPaused)
        put(now.areAccountsPaused)
    }

    fileprivate mutating func put(whole topic: TopicFlow.Topic) {
        put(topic.query)
        put(topic.importance) { $0.put(count: MatterDecision.Importance.allCases.firstIndex(of: $1)!) }
        put(topic.why)
        put(topic.wantsCV)
        put(topic.web)
        put(id: topic.card)
    }

    fileprivate mutating func put(_ event: TopicFlow.Event) {
        switch event {
        case .heard(let line, let length, let words):
            put(count: 0)
            for number in [line, length, words] { put(count: number) }
        case .checked(let request, let summary, let topic):
            put(count: 1)
            put(count: request)
            put(summary)
            put(topic) { $0.put(whole: $1) }
        case .listed(let request):
            put(count: 2)
            put(count: request)
        case .read(let request, let hasFacts, let isRightForWeb):
            put(count: 3)
            put(count: request)
            put(hasFacts)
            put(isRightForWeb)
        case .searched(let request, let hasFacts):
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
        case .quiet(let isOn):
            put(count: 7)
            put(isOn)
        case .tick: put(count: 8)
        case .stop: put(count: 9)
        }
    }

    fileprivate mutating func put(_ flow: TopicFlow) {
        for flag in [flow.accounts, flow.web, flow.isQuiet, flow.isOver] { put(flag) }
        put(flow.unread) { for number in [$1.line, $1.length, $1.words] { $0.put(count: number) } }
        put(flow.soFar)
        put(flow.lastCheck)
        put(flow.topics) { $0.put(whole: $1) }
        put(flow.failed) { $0.put(whole: $1) }
        put(flow.run) {
            func put(_ stage: Int, _ looking: TopicFlow.Looking, to packer: inout Packer) {
                packer.put(count: stage)
                packer.put(whole: looking.topic)
                packer.put(looking.isRetry)
                packer.put(count: looking.card)
            }
            $0.put($1.began)
            $0.put(count: $1.request)
            $0.put($1.by)
            switch $1.stage {
            case .checking(let lastLine):
                $0.put(count: 0)
                $0.put(count: lastLine)
            case .listing(let looking): put(1, looking, to: &$0)
            case .reading(let looking): put(2, looking, to: &$0)
            case .searching(let looking): put(3, looking, to: &$0)
            }
        }
        put(count: flow.nextID)
    }
}

extension Unpacker {
    fileprivate mutating func topic() throws -> TopicFlow.Topic {
        .init(query: try text(), importance: try optional { try $0.choice(of: MatterDecision.Importance.allCases) }, why: try text(), wantsCV: try bool(), web: try text(), card: try id())
    }
    fileprivate mutating func found() throws -> TopicFlow.Found { .init(request: try count(), from: try known()) }

    fileprivate mutating func topicAction() throws -> TopicFlow.Action {
        switch try count() {
        case 0: .check(request: try count(), soFar: try text(), lines: try list { try $0.count() }, earlier: try texts(), by: try number())
        case 1: .raised(try optional { try $0.topic() }, began: try number())
        case 2: .dropped(query: try text())
        case 3: .listTools(request: try count(), by: try number())
        case 4: .readAccounts(request: try count(), try topic(), tools: try count(), by: try number())
        case 5: .searchWeb(request: try count(), query: try text(), by: try number())
        case 6: .cancel(request: try count())
        case 7: .ended(card: try count(), query: try text(), try optional { try $0.found() }, began: try number())
        case 8: .added(card: try count(), try optional { try $0.found() }, began: try number())
        case 9: .wentWrong(card: try count(), query: try text(), try known(), isWeb: try bool(), began: try number())
        default: throw CoreError.unreadable
        }
    }

    fileprivate mutating func topicFlow() throws -> TopicFlow {
        var flow = TopicFlow()
        (flow.accounts, flow.web, flow.isQuiet, flow.isOver) = (try bool(), try bool(), try bool(), try bool())
        flow.unread = try list { .init(line: try $0.count(), length: try $0.count(), words: try $0.count()) }
        flow.soFar = try text()
        flow.lastCheck = try optional { try $0.number() }
        flow.topics = try list { try $0.topic() }
        flow.failed = try list { try $0.topic() }
        flow.run = try optional { .init(began: try $0.number(), request: try $0.count(), by: try $0.number(), stage: try $0.topicStage()) }
        flow.nextID = try count()
        return flow
    }

    private mutating func topicStage() throws -> TopicFlow.Stage {
        func looking(_ from: inout Unpacker) throws -> TopicFlow.Looking { .init(topic: try from.topic(), isRetry: try from.bool(), card: try from.count()) }
        switch try count() {
        case 0: return .checking(lastLine: try count())
        case 1: return .listing(try looking(&self))
        case 2: return .reading(try looking(&self))
        case 3: return .searching(try looking(&self))
        default: throw CoreError.unreadable
        }
    }
}
