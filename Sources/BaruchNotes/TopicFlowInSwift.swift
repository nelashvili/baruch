import Foundation

// topics.blood in Swift. It answers when the core fails, and stays for one release.

extension TopicFlow {
    mutating func stepInSwift(_ event: Event, _ settings: Settings, now: Moment) -> [Action] {
        var out: [Action] = []
        guard !isOver else { return out }
        if let run, now.at - settings.grace >= run.by {
            out.append(.cancel(request: run.request))
            failed(with: .timedOut, &out)
        }
        switch event {
        case .heard(let line, let length, let words): if !isQuiet { heard(settings, now, .init(line: line, length: length, words: words), &out) }
        case .checked(let request, let summary, let topic): checked(settings, now, request, summary, topic, &out)
        case .listed(let request):
            guard let run, run.request == request, case .listing(let looking) = run.stage else { break }
            self.run = nil
            let by = run.began + settings.limit
            guard by > now.at else { wentWrong(looking, .timedOut, isWeb: false, began: run.began, &out); break }
            let next = newID()
            out.append(.readAccounts(request: next, looking.topic, tools: request, by: by))
            self.run = Run(began: run.began, request: next, by: by, stage: .reading(looking))
        case .read(let request, let hasFacts, let isRightForWeb):
            guard let run, run.request == request, case .reading(var looking) = run.stage else { break }
            self.run = nil
            out.append(.ended(card: looking.card, query: looking.topic.query, hasFacts ? .init(request: request, from: .accounts) : nil, began: run.began))
            guard !looking.topic.web.isEmpty, isRightForWeb else { break }
            looking.topic.card = looking.card
            searchWeb(settings, now, looking, began: run.began, &out)
        case .searched(let request, let hasFacts):
            guard let run, run.request == request, case .searching(let looking) = run.stage else { break }
            self.run = nil
            out.append(.added(card: looking.card, hasFacts ? .init(request: request, from: .web) : nil, began: run.began))
        case .failed(let request, let problem): if run?.request == request { failed(with: problem, &out) }
        case .allowed(let accounts, let web): allow(settings, now, accounts: accounts, web: web, &out)
        case .quiet(let isOn):
            if isOn, !isQuiet {
                unread = []
                callOff(&out)
            }
            isQuiet = isOn
        case .tick: break
        case .stop:
            callOff(&out)
            isOver = true
        }
        return out
    }

    func wakeAtInSwift(_ settings: Settings) -> Int? { run.map { $0.by + settings.grace } }

    private mutating func newID() -> Int {
        defer { nextID += 1 }
        return nextID
    }

    private mutating func heard(_ settings: Settings, _ now: Moment, _ line: Unread, _ out: inout [Action]) {
        guard accounts else { return unread = [] }
        unread.append(line)
        var length = unread.reduce(0) { $0 + $1.length }
        while length > settings.longestTalk, unread.count > 1 { length -= unread.removeFirst().length }
        let interval = topics.count < settings.most ? settings.interval : 4 * settings.interval
        guard run == nil, !now.isCheckPaused, lastCheck.map({ now.at - $0 >= interval }) ?? true, unread.reduce(0, { $0 + $1.words }) >= settings.words else { return }
        lastCheck = now.at
        let request = newID(), by = now.at + settings.checkLimit
        out.append(.check(request: request, soFar: soFar, lines: unread.map(\.line), earlier: topics.map(\.remembered), by: by))
        run = Run(began: now.at, request: request, by: by, stage: .checking(lastLine: line.line))
    }

    private mutating func takeLooking() -> Looking? {
        defer { run = nil }
        return switch run?.stage {
        case nil, .checking: nil
        case .listing(let looking), .reading(let looking), .searching(let looking): looking
        }
    }

    private mutating func callOff(_ out: inout [Action]) {
        if let run { out.append(.cancel(request: run.request)) }
        if let looking = takeLooking() { failed.append(looking.topic) }
    }

    private mutating func failed(with problem: Problem, _ out: inout [Action]) {
        guard let run else { return }
        var isWeb = false
        if case .searching = run.stage { isWeb = true }
        if let looking = takeLooking() { wentWrong(looking, problem, isWeb: isWeb, began: run.began, &out) }
    }

    private mutating func wentWrong(_ looking: Looking, _ problem: Problem, isWeb: Bool, began: Int, _ out: inout [Action]) {
        if problem != .paused { out.append(.wentWrong(card: looking.card, query: looking.topic.query, problem, isWeb: isWeb, began: began)) }
        if problem == .paused || !looking.isRetry { failed.append(looking.topic) }
    }

    private static func place(of query: String, in topics: [Topic]) -> Int? { topics.lastIndex { LookupInSwift.isSame($0.query, query) } }

    private func allowedPart(_ topic: Topic) -> Topic {
        var topic = topic
        if !web { topic.web = "" }
        return topic
    }

    private mutating func checked(_ settings: Settings, _ now: Moment, _ request: Int, _ summary: String, _ raised: Topic?, _ out: inout [Action]) {
        guard let run, run.request == request, case .checking(let last) = run.stage else { return }
        let began = run.began
        self.run = nil
        soFar = summary
        if let index = unread.firstIndex(where: { $0.line == last }) { unread.removeFirst(index + 1) }
        var topic = raised.flatMap { LookupInSwift.unseen(allowedPart($0), after: topics) }
        let retry = failed.firstIndex { $0.card == nil || web }
        if let new = topic, new.importance == .passing || topics.count >= settings.most && Self.place(of: new.query, in: topics) == nil {
            out.append(.raised(new, began: began))
            if new.importance != .passing { out.append(.dropped(query: new.query)) }
            if retry == nil { return }
            topic = nil
        }
        let isRetry = topic == nil && retry != nil
        var hadWeb = false
        if let index = isRetry ? retry : topic.flatMap({ new in self.failed.firstIndex { LookupInSwift.isSame($0.query, new.query) } }) {
            let failed = failed.remove(at: index)
            hadWeb = !failed.web.isEmpty
            var whole = topic ?? failed
            if whole.web.isEmpty { whole.web = failed.web }
            whole.wantsCV = whole.wantsCV || failed.wantsCV
            topic = allowedPart(whole)
        }
        out.append(.raised(topic, began: began))
        guard let topic else { return }
        if let index = Self.place(of: topic.query, in: topics) {
            if !topic.web.isEmpty || hadWeb { topics[index].web = topic.web }
            topics[index].wantsCV = topics[index].wantsCV || topic.wantsCV
        } else {
            topics.append(topic)
        }
        lookInto(settings, now, topic, isRetry: isRetry, began: began, &out)
    }

    private mutating func lookInto(_ settings: Settings, _ now: Moment, _ topic: Topic, isRetry: Bool, began: Int, _ out: inout [Action]) {
        if let card = topic.card { return searchWeb(settings, now, .init(topic: topic, isRetry: isRetry, card: card), began: began, &out) }
        let looking = Looking(topic: topic, isRetry: isRetry, card: newID())
        guard !now.areAccountsPaused else { return wentWrong(looking, .paused, isWeb: false, began: began, &out) }
        let by = min(now.at + settings.listingLimit, began + settings.limit)
        guard by > now.at else { return wentWrong(looking, .timedOut, isWeb: false, began: began, &out) }
        let request = newID()
        out.append(.listTools(request: request, by: by))
        run = Run(began: began, request: request, by: by, stage: .listing(looking))
    }

    private mutating func searchWeb(_ settings: Settings, _ now: Moment, _ looking: Looking, began: Int, _ out: inout [Action]) {
        guard web else { return wentWrong(looking, .paused, isWeb: true, began: began, &out) }
        let by = began + settings.limit, query = looking.topic.web
        guard by > now.at else { return wentWrong(looking, .timedOut, isWeb: true, began: began, &out) }
        guard !query.isEmpty, !LookupInSwift.isPrivate(query) else { return }
        let request = newID()
        out.append(.searchWeb(request: request, query: query, by: by))
        run = Run(began: began, request: request, by: by, stage: .searching(looking))
    }

    private mutating func allow(_ settings: Settings, _ now: Moment, accounts: Bool, web: Bool, _ out: inout [Action]) {
        let loses = self.accounts && !accounts || self.web && !web
        (self.accounts, self.web) = (accounts, web)
        guard loses else { return }
        guard accounts else { return callOff(&out) }
        guard !web, let run else { return }
        switch run.stage {
        case .listing(let looking), .reading(let looking), .searching(let looking):
            guard !looking.topic.web.isEmpty else { return }
            out.append(.cancel(request: run.request))
            self.run = nil
            var topic = looking.topic
            guard topic.card == nil else { return failed.append(topic) }
            failed.removeAll { $0 == topic }
            topic.web = ""
            if let index = Self.place(of: topic.query, in: topics) { topics[index].web = "" }
            lookInto(settings, now, topic, isRetry: false, began: now.at, &out)
        case .checking: break
        }
    }
}
