import Foundation

// lookups.blood in Swift. It answers when the core fails, and stays for one release.

extension LookupFlow {
    mutating func stepInSwift(_ event: Event, _ settings: Settings, now: Moment) -> [Action] {
        var out: [Action] = []
        guard !isOver else { return out }
        let callsOff = switch event { case .stop, .ask, .quiet(true): true; default: false }
        if case .settling = run?.stage, callsOff {} else { pass(settings, now, &out) }
        switch event {
        case .heard(let line, let reason, let isLate): if let reason, !isLate { heard(settings, now, line, reason, &out) }
        case .ask:
            guard !hasNoPlace, !isLooking else { return out }
            cancel(&out)
            (waiting, cued) = (nil, nil)
            begin(settings, now, isByHand: true, &out)
        case .chosen(let request, let kind, let query, let lastLine): chosen(settings, now, request, kind, query, lastLine, &out)
        case .listed(let request):
            guard case .listing(request, _, let query) = run?.stage else { break }
            search(settings, now, .accounts, query, tools: request, &out)
        case .found(let request, let hasFacts):
            guard case .searching(request, _, let kind, let query) = run?.stage else { break }
            if hasFacts { dealtWith = lastLine }
            let source: Found.Source = switch kind { case .files: .files; case .accounts: .accounts; case .web: .web }
            end(settings, now, kind, query, hasFacts ? .found(.init(request: request, from: source)) : .nothing, &out)
        case .failed(let request, let problem): if self.request == request { giveUp(settings, now, problem, &out) }
        case .allowed(let accounts, let web):
            let loses = self.accounts && !accounts || self.web && !web
            (self.accounts, self.web) = (accounts, web)
            if loses, !(kindNow.map(allows) ?? !hasNoPlace) { cancel(&out) }
        case .files(let hasAny, let lostAny):
            hasFiles = hasAny
            if lostAny, kindNow == .files || hasNoPlace { cancel(&out) }
            tried.removeAll { $0.kind == .files && $0.facts == nil }
        case .factsGone(let request): tried.removeAll { $0.facts?.request == request }
        case .quiet(let isOn):
            if isOn, !isQuiet {
                if !isLooking { cancel(&out) }
                (waiting, cued) = (nil, nil)
            }
            isQuiet = isOn
        case .tick: break
        case .stop:
            cancel(&out)
            isOver = true
        }
        return out
    }

    func wakeAtInSwift(_ settings: Settings) -> Int? {
        switch run?.stage {
        case nil: nil
        case .settling(let until): until
        case .choosing(_, let by), .listing(_, let by, _), .searching(_, let by, _, _): by + settings.grace
        }
    }

    static func newCountInSwift(_ lines: [Int], cued: Int?, dealtWith: Int?, isByHand: Bool) -> Int {
        func count(from line: Int?) -> Int? { lines.lastIndex { $0 == line }.map { lines.count - $0 } }
        let said = isByHand ? 3 : min(count(from: cued) ?? 3, 6)
        guard let new = count(from: dealtWith).map({ $0 - 1 }), new > 0 else { return min(said, lines.count) }
        return min(said, new)
    }

    private func allows(_ kind: LookupKind) -> Bool {
        switch kind { case .files: hasFiles; case .accounts: accounts; case .web: web }
    }
    private var hasNoPlace: Bool { !hasFiles && !accounts && !web }
    private var isLooking: Bool { run?.isByHand ?? false }

    private var kindNow: LookupKind? {
        switch run?.stage {
        case nil, .settling, .choosing: nil
        case .listing: .accounts
        case .searching(_, _, let kind, _): kind
        }
    }

    private var request: Int? {
        switch run?.stage {
        case nil, .settling: nil
        case .choosing(let request, _), .listing(let request, _, _), .searching(let request, _, _, _): request
        }
    }

    private mutating func newID() -> Int {
        defer { nextID += 1 }
        return nextID
    }

    private mutating func heard(_ settings: Settings, _ now: Moment, _ line: Int, _ reason: Reason, _ out: inout [Action]) {
        guard !isQuiet, !hasNoPlace, count < settings.most, !now.isChoicePaused else { return }
        if reason == .file {
            guard touched.map({ now.at - $0 >= settings.touchInterval }) ?? true else { return }
            touched = now.at
        }
        out.append(.noticed(line: line))
        waiting = now.at
        cued = cued ?? line
        startWaiting(settings, now, &out)
    }

    private mutating func startWaiting(_ settings: Settings, _ now: Moment, _ out: inout [Action]) {
        guard run == nil, let heard = waiting else { return }
        waiting = nil
        if now.at - heard < settings.fresh { begin(settings, now, isByHand: false, &out) } else { cued = nil }
    }

    private mutating func begin(_ settings: Settings, _ now: Moment, isByHand: Bool, _ out: inout [Action]) {
        let lookup = newID()
        out.append(.began(lookup: lookup, isByHand: isByHand))
        run = Run(lookup: lookup, isByHand: isByHand, end: 0, stage: .settling(until: now.at + settings.settling))
        if isByHand { ask(settings, now, &out) }
    }

    private mutating func ask(_ settings: Settings, _ now: Moment, _ out: inout [Action]) {
        let isByHand = isLooking, cued = cued
        self.cued = nil
        let end = now.at + settings.limit
        guard end > now.at else { return giveUp(settings, now, .timedOut, &out) }
        let request = newID(), by = min(now.at + settings.choiceLimit, end)
        out.append(.choose(request: request, earlier: isByHand ? [] : tried.map(\.query), cued: cued, dealtWith: dealtWith, isByHand: isByHand, by: by))
        run?.end = end
        run?.stage = .choosing(request: request, by: by)
    }

    private mutating func cancel(_ out: inout [Action]) {
        if let request { out.append(.cancel(request: request)) }
        if let run, run.isByHand { out.append(.withdraw(lookup: run.lookup)) }
        run = nil
    }

    private mutating func finish(_ settings: Settings, _ now: Moment, _ out: inout [Action]) {
        run = nil
        startWaiting(settings, now, &out)
    }

    private mutating func end(_ settings: Settings, _ now: Moment, _ kind: LookupKind?, _ query: String, _ result: Outcome, _ out: inout [Action]) {
        if let run { out.append(.ended(lookup: run.lookup, kind: kind, query: query, result)) }
        if let kind {
            var facts: Found?
            if case .found(let found) = result { facts = found }
            tried.append(.init(kind: kind, query: query, facts: facts))
        }
        finish(settings, now, &out)
    }

    private mutating func chosen(_ settings: Settings, _ now: Moment, _ request: Int, _ kind: LookupKind?, _ query: String, _ lastLine: Int?, _ out: inout [Action]) {
        guard let run, case .choosing(request, _) = run.stage else { return }
        let kind = kind.flatMap { allows($0) ? $0 : nil }
        out.append(.decided(kind, query: query))
        guard let kind else { return end(settings, now, nil, "", .nothing, &out) }
        if let earlier = tried.last(where: { $0.kind == kind && LookupInSwift.isSame($0.query, query) }) {
            if earlier.facts != nil { dealtWith = lastLine }
            if !run.isByHand {
                out.append(.dropped(query: query))
                return finish(settings, now, &out)
            }
            if let facts = earlier.facts {
                out.append(.showAgain(lookup: run.lookup, kind: kind, query: query, facts: facts))
                return finish(settings, now, &out)
            }
        }
        if !run.isByHand {
            guard count < settings.most else { return finish(settings, now, &out) }
            count += 1
        }
        self.lastLine = lastLine
        guard kind == .accounts else { return search(settings, now, kind, query, tools: nil, &out) }
        self.run?.stage = .listing(request: 0, by: now.at, query: query)
        if now.areAccountsPaused, !run.isByHand { return giveUp(settings, now, .paused, &out) }
        let by = min(now.at + settings.listingLimit, run.end)
        guard by > now.at else { return giveUp(settings, now, .timedOut, &out) }
        let list = newID()
        out.append(.listTools(request: list, by: by))
        self.run?.stage = .listing(request: list, by: by, query: query)
    }

    private mutating func search(_ settings: Settings, _ now: Moment, _ kind: LookupKind, _ query: String, tools: Int?, _ out: inout [Action]) {
        guard let run else { return }
        let by = run.end, isByHand = run.isByHand
        self.run?.stage = .searching(request: 0, by: by, kind, query: query)
        guard by > now.at else { return giveUp(settings, now, .timedOut, &out) }
        let request = newID()
        switch kind {
        case .files: out.append(.searchFiles(request: request, query: query, isByHand: isByHand, by: by))
        case .web:
            guard !query.isEmpty, !LookupInSwift.isPrivate(query) else { return end(settings, now, .web, query, .nothing, &out) }
            out.append(.searchWeb(request: request, query: query, isByHand: isByHand, by: by))
        case .accounts:
            guard let tools else { return }
            out.append(.searchAccounts(request: request, query: query, tools: tools, isByHand: isByHand, by: by))
        }
        self.run?.stage = .searching(request: request, by: by, kind, query: query)
    }

    private mutating func giveUp(_ settings: Settings, _ now: Moment, _ problem: Problem, _ out: inout [Action]) {
        guard let run else { return }
        let kind = kindNow
        let query = switch run.stage {
        case .listing(_, _, let query), .searching(_, _, _, let query): query
        case .settling, .choosing: ""
        }
        if problem == .paused {
            if !run.isByHand, kind != nil { count -= 1 }
            if run.isByHand { out.append(.withdraw(lookup: run.lookup)) }
            return finish(settings, now, &out)
        }
        if !run.isByHand, kind == nil { count += 1 }
        end(settings, now, kind, query, .failed(problem), &out)
    }

    private mutating func pass(_ settings: Settings, _ now: Moment, _ out: inout [Action]) {
        switch run?.stage {
        case nil: break
        case .settling(let until): if now.at >= until { ask(settings, now, &out) }
        case .choosing(let request, let by), .listing(let request, let by, _), .searching(let request, let by, _, _):
            guard now.at - settings.grace >= by else { return }
            out.append(.cancel(request: request))
            giveUp(settings, now, .timedOut, &out)
        }
    }
}
