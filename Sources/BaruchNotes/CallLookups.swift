import Foundation
import Observation

/// Looks things up beside a call, in the user's files for it, their accounts or on the web, and never holds up the answers.
///
/// A line that may call for it goes to a small model without tools, which picks where to look and writes the query. Only
/// the query goes to a second run, which may read but not change anything. One such lookup at a time.
///
/// Beside that it follows what the call is about. Every half minute or so a small model gets what was said since, with its own summary
/// of what came before. When it finds that something from before the call would help, a side agent looks for it in the user's
/// accounts, files and past calls, without anyone asking, and comes back with a few facts. Of this call it gets the
/// topic and who is on it, never what was said, and with that the notes of the last calls. The web is searched after it, in a run
/// of its own that has nothing from there.
///
/// When to ask, for what and where, and what to call off is decided in `LookupFlow` and `TopicFlow`, which run in Blood. Here is what they
/// can't do: the requests and what they are sent, what came back, and what is on screen. Nothing that was found goes to either of them.
@MainActor @Observable
public final class CallLookups {
    /// By themselves, in one call. The user can always ask for more.
    public nonisolated static let maximum = 12
    /// Topics that are looked into in one call: a backstop, since a call is seldom about more. One that isn't important is never looked into,
    /// so it doesn't count.
    public nonisolated static let maximumTopics = 3
    /// About one topic, from the accounts, and what the web may add to them. It has places of its own, or it would be searched for nothing.
    static let maximumFacts = 4, maximumWebFacts = 2

    /// What the decision is made from.
    struct Conversation {
        var language: NotesLanguage
        /// Only what the user wrote. The web queries are made from it, so what was looked up before the call is in `briefing`.
        var background, userName: String
        /// For the side agent only.
        var briefing = ""
        var participants: [String]
        /// The last minutes.
        var recent: [TranscriptLine]
        var microphoneOnly: Bool
        /// How many of the last lines to look something up for. The ones before only tell what they are about.
        var newCount = 0
        var earlier: ArraySlice<TranscriptLine> { recent.dropLast(newCount) }
        var justSaid: ArraySlice<TranscriptLine> { recent.suffix(newCount) }
    }

    /// What the user gave for this call. They are used whatever `allowed` says: they were added to be used.
    @ObservationIgnored var files = CallFiles() {
        didSet {
            guard !isLettingGo else { return }
            let gone = Set(oldValue.files.map(\.id)).subtracting(files.files.map(\.id))
            tell(.files(hasAny: !files.isEmpty, lostAny: !gone.isEmpty))
            guard !gone.isEmpty else { return }
            // Not only from now on: a file added by mistake should leave nothing behind.
            func isGone(_ fact: Lookup.Fact) -> Bool { fact.file.map(gone.contains) ?? false }
            shown = shown.compactMap { lookup in
                guard lookup.kind == .files, lookup.state == .found else { return lookup }
                var lookup = lookup
                lookup.facts.removeAll(where: isGone)
                return lookup.facts.isEmpty ? nil : lookup
            }
            for (request, found) in brought where found.facts.contains(where: isGone) {
                brought[request]?.facts.removeAll(where: isGone)
                if brought[request]?.facts.isEmpty == true {
                    brought[request] = nil
                    tell(.factsGone(request: request))
                }
            }
        }
    }
    @ObservationIgnored private var isLettingGo = false

    /// Once the call is over: their text goes, and what was found in them stays.
    func letGoOfFiles() {
        stop()
        isLettingGo = true
        files = CallFiles()
    }

    /// Where the next lookup may go.
    private var kinds: [LookupKind] { LookupKind.allCases.filter { $0 == .files ? !files.isEmpty : allowed.contains($0) } }

    /// What happens behind the lookups, for the demo and debugging. It changes nothing.
    public enum Trace: Sendable {
        case cue(String)
        case decided(LookupKind?, query: String, seconds: Double)
        /// Already looked up, or over the limit.
        case dropped(query: String)
        /// What to look for about the call as a whole, or nil if there is nothing, or not yet. One that comes up in `.passing` isn't
        /// looked into. One over the limit isn't either, and is `dropped` next. `why` may be empty.
        case matter(String?, importance: MatterDecision.Importance?, why: String, web: String, wantsCV: Bool, summary: String, seconds: Double)
        case ended(Lookup, seconds: Double, AssistantReply?)
    }
    @ObservationIgnored public var trace: (@MainActor (Trace) -> Void)?

    /// What to show, newest last: everything found, and what the user asked for whatever came of it.
    public private(set) var shown: [Lookup] = []
    /// Every one that ended, also those that aren't shown because nobody asked for them and they found nothing. For counting.
    @ObservationIgnored public private(set) var ended: [Lookup.ID: Lookup] = [:]
    /// The user's own request is on its way.
    public var isLooking: Bool { shown.contains { $0.state == .looking } }
    /// Where this assistant can look at all, besides the files.
    public var possible: Set<LookupKind> { assistant.lookups }
    /// Where it may look besides the files. Always within what the assistant can do; empty turns those lookups off.
    public var allowed: Set<LookupKind> {
        get { choice }
        set {
            choice = newValue.intersection(assistant.lookups)
            tell(.allowed(accounts: choice.contains(.accounts), web: choice.contains(.web)))
            tell(about: .allowed(accounts: choice.contains(.accounts), web: choice.contains(.web)))
        }
    }
    private var choice: Set<LookupKind>

    /// Nothing is looked up by itself, only when the user asks. After it, lookups go by what is said from then on. A topic that was
    /// called off in the middle comes back at a later check: it is still what the call is about.
    @ObservationIgnored var isQuiet = false {
        didSet {
            guard isQuiet != oldValue else { return }
            tell(.quiet(isQuiet))
            tell(about: .quiet(isQuiet))
            if isQuiet { assistant.letGo(of: .lookupChoice) }
        }
    }

    /// Whether a program may be started before it is needed.
    @ObservationIgnored var keepsReady = false

    /// How long one may take in all, with the decision.
    @ObservationIgnored var limit = Duration.seconds(25)
    /// A question often goes on in the next line.
    @ObservationIgnored var settling = Duration.seconds(1)
    @ObservationIgnored var conversation: () -> Conversation? = { nil }
    @ObservationIgnored var onUsage: (ClaudeUsage) -> Void = { _ in }
    @ObservationIgnored var clock = FlowClock.real

    @ObservationIgnored private let assistant: PausingAssistant
    @ObservationIgnored private let questions: QuestionFinder
    /// What is decided, and what it is decided from.
    @ObservationIgnored private var flow = LookupFlow()
    @ObservationIgnored private var topics = TopicFlow()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var topicTimer: Timer?
    private struct Timer { var at: Int, task: Task<Void, Never> }
    /// Those on their way. Whatever comes for one that isn't here any more is dropped.
    @ObservationIgnored private var requests: [Request: Task<Void, Never>] = [:]
    private enum Request: Hashable { case lookup(Int), topic(Int) }
    /// The tools that each listing found, for the one run it was made for.
    @ObservationIgnored private var tools: [Request: ClaudeCLI.LookUp] = [:]
    /// What each request found, and the card it is on.
    @ObservationIgnored private var brought: [Int: (card: Lookup.ID, facts: [Lookup.Fact])] = [:]
    @ObservationIgnored private var broughtAbout: [Int: [Lookup.Fact]] = [:]
    /// The card of each topic.
    @ObservationIgnored private var cards: [Int: Lookup.ID] = [:]
    /// The one under way, what it was asked with, and since when.
    @ObservationIgnored private var current = Lookup(isRequested: false)
    @ObservationIgnored private var asking: Conversation?
    @ObservationIgnored private var began = 0

    /// Talk about a file isn't always a question, so it counts as a reason to look, but not on every line.
    @ObservationIgnored var touchInterval: TimeInterval = 20
    /// Lines by the number that the core knows them by.
    @ObservationIgnored private var numbers: [TranscriptLine.ID: Int] = [:]
    /// Said since the last check of what the call is about that worked.
    @ObservationIgnored private var unread: [Int: TranscriptLine] = [:]

    /// How much new talk it takes to ask again what the call is about, and how long at least.
    @ObservationIgnored var matterWords = 30
    @ObservationIgnored var matterInterval: TimeInterval = 30
    /// It answers no question, so it may take its time to read.
    @ObservationIgnored var matterLimit = Duration.seconds(75)
    @ObservationIgnored var earlierCalls: @MainActor () -> [EarlierCall] = { [] }
    /// For tests: makes the core trap while a request is under way.
    @ObservationIgnored var trapsCore = false

    init(assistant: PausingAssistant, allowed: Set<LookupKind>, questions: QuestionFinder) {
        self.assistant = assistant
        self.questions = questions
        choice = allowed.intersection(assistant.lookups)
        (flow.accounts, flow.web) = (choice.contains(.accounts), choice.contains(.web))
        (topics.accounts, topics.web) = (flow.accounts, flow.web)
    }

    /// For each finished line, whoever said it. One that comes late calls for no lookup of its own, but still tells what the call is about.
    func heard(_ line: TranscriptLine, language: NotesLanguage, userName: String, isLate: Bool = false) {
        guard !isQuiet, !flow.isOver else { return }
        let number = number(of: line.id)
        unread[number] = line
        tell(about: .heard(line: number, length: line.text.count, words: line.wordCount))
        var reason: LookupFlow.Reason?
        if !isLate, !kinds.isEmpty {
            if LookupCue.isIn(line.asHeard, language: language, userName: userName, questions: questions) { reason = .words } else if files.isTouched(by: line.text) || files.isTouched(by: line.asHeard) { reason = .file }
        }
        tell(.heard(line: number, reason: reason, isLate: isLate), line: line)
    }

    func rewrite(_ id: TranscriptLine.ID, to text: String) {
        if let number = numbers[id] { unread[number]?.rewrite(text) }
    }

    /// Looks up whatever was just said and shows what came of it. It takes the place of one that runs by itself.
    public func lookUpNow() { tell(.ask) }

    /// Ends everything, for good. What was found stays.
    public func stop() {
        tell(.stop)
        tell(about: .stop)
    }

    /// For tests: as if these had been looked up and found, for the talk so far.
    func remember(_ lookups: [(kind: LookupKind, query: String)]) {
        if !lookups.isEmpty { flow.dealtWith = conversation()?.recent.last.map { number(of: $0.id) } }
        for found in lookups {
            flow.tried.append(.init(kind: found.kind, query: found.query, facts: .init(request: flow.nextID, from: .accounts)))
            flow.nextID += 1
        }
    }
    var automaticCount: Int { flow.count }
    var isBusy: Bool { flow.run != nil }
    /// For tests.
    var isFollowing: Bool { topics.run != nil }

    private func number(of line: TranscriptLine.ID) -> Int {
        if let number = numbers[line] { return number }
        numbers[line] = numbers.count + 1
        return numbers.count
    }

    // MARK: Asking

    /// Whether the small model that decides about lookups is left alone for now.
    private func isPaused(aboutCall: Bool = false) -> Bool {
        assistant.isPaused(AssistantRequest(instructions: "", prompt: "", isSmall: true, isAboutCall: aboutCall, job: aboutCall ? .topicCheck : .lookupChoice))
    }

    private var now: Int { clock.now().inMilliseconds }

    /// Sends a request. What comes of it goes to `then` or `failed`, unless it was called off meanwhile.
    private func send<Reply: Sendable>(_ request: Request, _ work: @escaping @MainActor () async throws -> Reply, then: @escaping @MainActor (Reply) -> Void,
                                       failed: @escaping @MainActor (LookupFlow.Problem, ClaudeError) -> Void) {
        requests[request] = Task {
            let result: Result<Reply, any Error>
            do { result = .success(try await work()) } catch { result = .failure(error) }
            guard requests.removeValue(forKey: request) != nil else { return }
            switch result {
            case .success(let reply): then(reply)
            case .failure(let error):
                let known = error as? ClaudeError ?? .failed(error.localizedDescription)
                failed(error is AssistantPaused ? .paused : known == .timedOut ? .timedOut : .other, known)
            }
        }
    }

    private func run(_ request: AssistantRequest) async throws -> AssistantReply {
        let reply = try await assistant.run(request)
        onUsage(reply.usage)
        return reply
    }

    private func callOff(_ request: Request) {
        requests.removeValue(forKey: request)?.cancel()
        tools[request] = nil
    }

    private func wake(_ timer: Timer?, at time: Int?, _ work: @escaping @MainActor () -> Void) -> Timer? {
        if let timer, timer.at == time { return timer }
        timer?.task.cancel()
        guard let time else { return nil }
        return Timer(at: time, task: Task { [clock] in
            try? await clock.sleep(.milliseconds(time) - clock.now())
            if !Task.isCancelled { work() }
        })
    }

    // MARK: One lookup

    /// `line`, `error` and `reply` are what the event is about, for what is shown or told of it.
    private func tell(_ event: LookupFlow.Event, line: TranscriptLine? = nil, error: ClaudeError = .timedOut, reply: AssistantReply? = nil) {
        let settings = LookupFlow.Settings(settling: settling.inMilliseconds, limit: limit.inMilliseconds, touchInterval: Int(touchInterval * 1000))
        let now = now
        let areAccountsPaused = assistant.isPaused(AssistantRequest(instructions: "", prompt: "", tools: .accounts(.init()), job: .lookup))
        let (actions, wakeAt) = flow.step(event, settings, now: .init(at: now, isChoicePaused: isPaused(), areAccountsPaused: areAccountsPaused), traps: trapsCore)
        timer = wake(timer, at: wakeAt) { [weak self] in
            self?.timer = nil
            self?.tell(.tick)
        }
        for action in actions { perform(action, now, line, error, reply) }
    }

    private func perform(_ action: LookupFlow.Action, _ now: Int, _ line: TranscriptLine?, _ error: ClaudeError, _ reply: AssistantReply?) {
        // Not from now on: a request of ten seconds says more about the AI than one of a little less.
        func left(_ by: Int) -> Duration { .milliseconds(by - now) }
        var seconds: Double { Double(now - began) / 1000 }
        switch action {
        case .noticed: if let line { trace?(.cue(line.text)) }
        case .began(_, let isByHand):
            current = Lookup(isRequested: isByHand)
            if isByHand { shown.append(current) } else if keepsReady {
                // The choice is asked for only in a moment, which is long enough to start a program for it.
                assistant.prepareOnce(.init(instructions: Prompts.lookupInstructions(kinds, microphoneOnly: conversation()?.microphoneOnly ?? false), prompt: "", isSmall: true, job: .lookupChoice))
            }
        case .choose(let request, let earlier, let cued, let dealtWith, let isByHand, let by):
            began = now
            choose(request, earlier, cued, dealtWith, isByHand: isByHand, left(by))
        case .decided(let kind, let query): trace?(.decided(kind, query: query, seconds: seconds))
        case .dropped(let query): trace?(.dropped(query: query))
        case .listTools(let request, let by):
            // Listed anew each time. A tool that appeared since the last time could be allowed by the user's own settings.
            send(.lookup(request)) { [assistant] in try await assistant.lookUpTools(timeout: left(by)) } then: { [weak self] in
                self?.tools[.lookup(request)] = $0
                self?.tell(.listed(request: request))
            } failed: { [weak self] in self?.tell(.failed(request: request, $0), error: $1) }
        case .searchFiles(let request, let query, let isByHand, let by):
            let excerpts = files.excerpts(for: query, length: CallFiles.lookupLength, fills: true)
            search(request, { AssistantRequest(instructions: Prompts.filesInstructions($0.language), prompt: Prompts.filesPrompt(query, excerpts),
                                               timeout: left(by), job: .lookup, isByHand: isByHand) }) { Lookup.facts(in: $0, from: excerpts) }
        case .searchAccounts(let request, let query, let list, let isByHand, let by):
            guard let tools = tools.removeValue(forKey: .lookup(list)) else { return }
            search(request, { AssistantRequest(instructions: Prompts.accountsInstructions($0.language),
                                               prompt: Prompts.accountsPrompt(query, now: Date(), userName: $0.userName, participants: $0.participants),
                                               timeout: left(by), tools: .accounts(tools), job: .lookup, isByHand: isByHand) }) { Lookup.facts(in: $0) }
        case .searchWeb(let request, let query, let isByHand, let by):
            search(request, { AssistantRequest(instructions: Prompts.webInstructions($0.language), prompt: Prompts.webPrompt(query),
                                               timeout: left(by), tools: .web, job: .lookup, isByHand: isByHand) }) { Lookup.facts(in: $0) }
        case .cancel(let request): callOff(.lookup(request))
        case .withdraw: shown.removeAll { $0.id == current.id }
        case .ended(_, let kind, let query, let outcome):
            (current.kind, current.query) = (kind, query)
            switch outcome {
            case .found(let found):
                (current.facts, current.state) = (brought[found.request]?.facts ?? [], .found)
                brought[found.request]?.card = current.id
            case .nothing: current.state = .nothing
            case .failed: current.state = .failed(error)
            }
            if kind != nil || current.state != .nothing { trace?(.ended(current, seconds: seconds, reply)) }
            show(current)
        case .showAgain(_, let kind, let query, let found):
            let earlier = brought[found.request]
            shown.removeAll { $0.id == earlier?.card }
            (current.kind, current.query, current.facts, current.state) = (kind, query, earlier?.facts ?? [], .found)
            brought[found.request]?.card = current.id
            show(current)
        }
    }

    private func choose(_ request: Int, _ earlier: [String], _ cued: Int?, _ dealtWith: Int?, isByHand: Bool, _ timeout: Duration) {
        var conversation = conversation()
        if let recent = conversation?.recent {
            // Told apart here, because a small model asked about "the end" of the talk takes the last question along with the new one.
            conversation?.newCount = LookupFlow.newCount(recent.map { number(of: $0.id) }, cued: cued, dealtWith: dealtWith, isByHand: isByHand)
        }
        asking = conversation
        let kinds = kinds, lastLine = conversation?.recent.last.map { number(of: $0.id) }
        // What was found and what is in the files stay out: words from either must not end up in a web search.
        let overview = files.overview(talk: conversation?.justSaid.map(\.text) ?? [])
        send(.lookup(request)) { [weak self] in
            guard let self, let conversation else { throw AssistantPaused() }
            let reply = try await run(AssistantRequest(
                instructions: Prompts.lookupInstructions(kinds, microphoneOnly: conversation.microphoneOnly),
                prompt: Prompts.lookupPrompt(conversation, files: overview, earlier: earlier, isRequested: isByHand),
                timeout: timeout, isSmall: true, job: .lookupChoice, isByHand: isByHand))
            // Asked for in words: Claude Code's own way to return JSON took a second turn, 7.7 seconds in place of 1.6.
            guard let json = JSONFinder.object(in: reply.text), let decision = try? JSONDecoder().decode(LookupDecision.self, from: json) else {
                throw ClaudeError.wrongFormat
            }
            return decision
        } then: { [weak self] in
            self?.tell(.chosen(request: request, kind: $0.kind, query: $0.query, lastLine: lastLine))
        } failed: { [weak self] in self?.tell(.failed(request: request, $0), error: $1) }
    }

    private func search(_ request: Int, _ make: (Conversation) -> AssistantRequest, facts: @escaping (String) -> [Lookup.Fact]) {
        let wanted = asking.map(make)
        send(.lookup(request)) { [weak self] in
            guard let self, let wanted else { throw AssistantPaused() }
            return try await run(wanted)
        } then: { [weak self] reply in
            guard let self else { return }
            let found = facts(reply.text)
            if !found.isEmpty { brought[request] = (current.id, found) }
            tell(.found(request: request, hasFacts: !found.isEmpty), reply: reply)
        } failed: { [weak self] in self?.tell(.failed(request: request, $0), error: $1) }
    }

    /// One that nobody asked for shows only if it found something.
    private func show(_ lookup: Lookup) {
        if lookup.state != .looking { ended[lookup.id] = lookup }
        if lookup.state == .found, !lookup.isAboutCall { shown = LookupCards.withoutAnswered(shown, by: lookup.facts) }
        if let index = shown.firstIndex(where: { $0.id == lookup.id }) { shown[index] = lookup }
        // The last one is on screen, and what the user is waiting for stays there.
        else if lookup.state == .found { shown.insert(lookup, at: shown.firstIndex { $0.state == .looking } ?? shown.endIndex) }
    }

    // MARK: What the call is about

    private func tell(about event: TopicFlow.Event, why: String = "", error: ClaudeError = .timedOut, reply: AssistantReply? = nil) {
        let settings = TopicFlow.Settings(words: matterWords, interval: Int(matterInterval * 1000), limit: matterLimit.inMilliseconds)
        let now = now
        let areAccountsPaused = assistant.isPaused(AssistantRequest(instructions: "", prompt: "", tools: .sideAgent(.init(), searchesWeb: false), job: .topic))
        let (actions, wakeAt) = topics.step(event, settings, now: .init(at: now, isCheckPaused: isPaused(aboutCall: true), areAccountsPaused: areAccountsPaused), traps: trapsCore)
        topicTimer = wake(topicTimer, at: wakeAt) { [weak self] in
            self?.topicTimer = nil
            self?.tell(about: .tick)
        }
        for action in actions { perform(action, now, why, error, reply) }
        if unread.count > topics.unread.count {
            let kept = Set(topics.unread.map(\.line))
            unread = unread.filter { kept.contains($0.key) }
        }
    }

    private func perform(_ action: TopicFlow.Action, _ now: Int, _ why: String, _ error: ClaudeError, _ reply: AssistantReply?) {
        func seconds(_ began: Int) -> Double { Double(now - began) / 1000 }
        switch action {
        case .check(let request, let soFar, let lines, let earlier, let by):
            check(request, soFar, lines.compactMap { unread[$0] }, earlier, .milliseconds(by - now))
        case .raised(let topic, let began):
            trace?(.matter(topic?.query, importance: topic?.importance, why: topic?.why ?? why, web: topic?.web ?? "", wantsCV: topic?.wantsCV ?? false,
                           summary: topics.soFar, seconds: seconds(began)))
        case .dropped(let query): trace?(.dropped(query: query))
        case .listTools(let request, let by):
            send(.topic(request)) { [assistant] in try await assistant.lookUpTools(timeout: .milliseconds(by - now)) } then: { [weak self] in
                self?.tools[.topic(request)] = $0
                self?.tell(about: .listed(request: request))
            } failed: { [weak self] in self?.tell(about: .failed(request: request, $0), error: $1) }
        case .readAccounts(let request, let topic, let list, let by):
            guard let tools = tools.removeValue(forKey: .topic(list)) else { return }
            readAccounts(request, topic, tools, by)
        case .searchWeb(let request, let query, let by):
            let conversation = conversation()
            send(.topic(request)) { [weak self] in
                guard let self, let conversation else { throw AssistantPaused() }
                return try await run(AssistantRequest(instructions: Prompts.webInstructions(conversation.language), prompt: Prompts.webPrompt(query),
                                                      timeout: .milliseconds(by - now), tools: .web, job: .topic))
            } then: { [weak self] reply in
                guard let self else { return }
                broughtAbout[request] = fresh(Lookup.facts(in: reply.text), most: Self.maximumWebFacts, briefing: conversation?.briefing ?? "")
                tell(about: .searched(request: request, hasFacts: broughtAbout[request]?.isEmpty == false), reply: reply)
            } failed: { [weak self] in self?.tell(about: .failed(request: request, $0), error: $1) }
        case .cancel(let request): callOff(.topic(request))
        case .ended(let card, let query, let found, let began):
            var lookup = aboutCall(query)
            (cards[card], lookup.facts) = (lookup.id, found.flatMap { broughtAbout.removeValue(forKey: $0.request) } ?? [])
            lookup.state = found == nil ? .nothing : .found
            trace?(.ended(lookup, seconds: seconds(began), reply))
            show(lookup)
        case .added(let card, let found, let began):
            // The card may have lost facts to a question since, or be gone.
            guard let id = cards[card], var lookup = shown.first(where: { $0.id == id }) ?? ended[id] else { return }
            if !shown.contains(where: { $0.id == id }) { lookup.facts = [] }
            let facts = found.flatMap { broughtAbout.removeValue(forKey: $0.request) } ?? []
            var added = lookup
            (added.facts, added.state) = (facts, found == nil ? .nothing : .found)
            trace?(.ended(added, seconds: seconds(began), reply))
            guard found != nil else { return }
            lookup.facts += facts
            lookup.state = .found
            show(lookup)
        case .wentWrong(let card, let query, _, let isWeb, let began):
            // Nobody asked for it, so it stays unseen. What the accounts had stays as it was.
            guard var lookup = isWeb ? cards[card].flatMap({ ended[$0] }) : aboutCall(query) else { return }
            (lookup.facts, lookup.state) = ([], .failed(error))
            if !isWeb { ended[lookup.id] = lookup }
            trace?(.ended(lookup, seconds: seconds(began), nil))
        }
    }

    private func aboutCall(_ query: String) -> Lookup {
        var lookup = Lookup(isRequested: false)
        (lookup.kind, lookup.query, lookup.isAboutCall) = (.accounts, query, true)
        return lookup
    }

    private func check(_ request: Int, _ soFar: String, _ new: [TranscriptLine], _ earlier: [String], _ timeout: Duration) {
        let conversation = conversation(), searchesWeb = allowed.contains(.web)
        send(.topic(request)) { [weak self] in
            guard let self, let conversation else { throw AssistantPaused() }
            let reply = try await run(AssistantRequest(
                instructions: Prompts.matterInstructions(searchesWeb: searchesWeb, microphoneOnly: conversation.microphoneOnly),
                prompt: Prompts.matterPrompt(conversation, soFar: soFar, new: new, earlier: earlier), timeout: timeout, isSmall: true, isAboutCall: true, job: .topicCheck))
            guard let json = JSONFinder.object(in: reply.text) else { throw ClaudeError.wrongFormat }
            return try JSONDecoder().decode(MatterDecision.self, from: json)
        } then: { [weak self] in
            self?.tell(about: .checked(request: request, summary: $0.summary, $0.topic), why: $0.why)
        } failed: { [weak self] in self?.tell(about: .failed(request: request, $0), error: $1) }
    }

    private func readAccounts(_ request: Int, _ topic: MatterDecision.Topic, _ tools: ClaudeCLI.LookUp, _ by: Int) {
        let conversation = conversation()
        send(.topic(request)) { [weak self] in
            guard let self, let conversation else { throw AssistantPaused() }
            let earlier = Array(earlierCalls().prefix(EarlierCall.most))
            // Hours of talk, so not on the main thread.
            let transcripts = await Task.detached { EarlierCallFiles(earlier) }.value
            defer { transcripts.remove() }
            try Task.checkCancellation()
            let left = Duration.milliseconds(by) - clock.now()
            guard left > .zero else { throw ClaudeError.timedOut }
            return try await run(AssistantRequest(
                instructions: Prompts.sideAgentInstructions(conversation.language),
                prompt: Prompts.sideAgentPrompt(topic, now: Date(), userName: conversation.userName, participants: conversation.participants,
                                                pastCalls: zip(earlier, transcripts.paths).map { $0.described(at: $1) },
                                                // What is in the user's files stays out of the accounts.
                                                shown: [conversation.briefing].filter { !$0.isEmpty } + shown.filter { $0.kind != .files }.flatMap(\.facts).suffix(12).map(\.text)),
                timeout: left, tools: .sideAgent(tools, searchesWeb: false), job: .topic))
        } then: { [weak self] reply in
            guard let self else { return }
            broughtAbout[request] = fresh(Lookup.facts(in: reply.text, most: Self.maximumFacts), most: Self.maximumFacts, briefing: conversation?.briefing ?? "")
            // All that the web run gets from this one is yes or no, so nothing read in the accounts can leave in a query.
            tell(about: .read(request: request, hasFacts: broughtAbout[request]?.isEmpty == false, isRightForWeb: MatterDecision.isRightForWeb(reply.text)), reply: reply)
        } failed: { [weak self] in self?.tell(about: .failed(request: request, $0), error: $1) }
    }

    /// Those that aren't on screen or in the briefing.
    private func fresh(_ facts: [Lookup.Fact], most: Int, briefing: String) -> [Lookup.Fact] {
        LookupCards.fresh(facts, known: shown.flatMap(\.facts) + Lookup.facts(in: briefing, most: .max), most: most)
    }
}
