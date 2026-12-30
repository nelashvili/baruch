import BaruchCore
import Foundation

// translations.blood and rests.blood in Swift. It answers when the core fails, and stays for one release.

extension TranslationQueue {
    mutating func stepInSwift(_ event: Event, patience: Int, now: Int) -> [Action] {
        var out: [Action] = []
        if case .translating(let request, let by) = current?.stage, now >= by {
            out.append(.cancel(request: request))
            translated(request, hasText: false, patience, now, &out)
        }
        switch event {
        case .start(let language):
            if case .translating(let request, _) = current?.stage { out.append(.cancel(request: request)) }
            let nextID = nextID
            self = TranslationQueue()
            (into, takesQuestions, self.nextID) = (language, language.map([.english, .hebrew].contains) ?? false, nextID)
        case .line(let id, let language, let isEarlier):
            guard let into, language != into else { return out }
            let job = Job(target: .line(id), language: language, isEarlier: isEarlier)
            if isEarlier { earlierLines.append(job) } else { newLines.append(job) }
            if let known = availability(of: language), known != .installed { recheck(&out) } else { work(&out) }
        case .gone(let lines):
            func isGone(_ job: Job) -> Bool { if case .line(let id) = job.target { lines.contains(id) } else { false } }
            newLines.removeAll(where: isGone)
            earlierLines.removeAll(where: isGone)
            if let job = current?.job, isGone(job) { current?.isGone = true }
        case .questions(let all):
            guard let into, takesQuestions else { return out }
            onScreen = all.map(\.id)
            newQuestions = all.compactMap { question in
                let target = Target.question(question.id)
                guard let language = question.language, language != into, current?.job.target != target, !done.contains(question.id), failed(target) < 2 else { return nil }
                return Job(target: target, language: language, isEarlier: false)
            }
            work(&out)
        case .recheck: recheck(&out)
        case .turn:
            guard !turns.isEmpty else { break }
            switch turns.removeFirst() {
            case .work: goOn(patience, now, &out)
            case .check(let id): goOnChecking(id, &out)
            }
        case .answered(let request, let availability): answered(request, availability, patience, now, &out)
        case .translated(let request, let hasText): translated(request, hasText: hasText, patience, now, &out)
        case .tick: break
        }
        return out
    }

    var wakeAtInSwift: Int? { if case .translating(_, let by) = current?.stage { by } else { nil } }

    var hasLinesLeftInSwift: Bool {
        if let current, !current.isGone, case .line = current.job.target { return true }
        return (newLines + earlierLines).contains(where: canTry)
    }

    private mutating func newID() -> Int {
        defer { nextID += 1 }
        return nextID
    }

    private func availability(of language: CallLanguage) -> TranslationAvailability? { known.first { $0.language == language }?.availability }
    private func failed(_ target: Target) -> Int { failures.first { $0.target == target }?.count ?? 0 }
    private func canTry(_ job: Job) -> Bool { availability(of: job.language).map { $0 == .installed } ?? true }

    private mutating func recheck(_ out: inout [Action]) {
        let id = newID()
        checks.append(Check(id: id, request: 0, languages: known.map(\.language)))
        turns.append(.check(id))
        out.append(.takeTurn)
    }

    private mutating func goOnChecking(_ id: Int, _ out: inout [Action]) {
        guard let i = checks.firstIndex(where: { $0.id == id }) else { return }
        guard let next = checks[i].languages.first else {
            checks.remove(at: i)
            return work(&out)
        }
        checks[i].request = askAbout(next, &out)
    }

    private mutating func askAbout(_ language: CallLanguage, _ out: inout [Action]) -> Int {
        if !known.contains(where: { $0.language == language }) { known.append(Known(language: language, availability: nil, answer: 0)) }
        let request = newID()
        out.append(.askAbout(request: request, language))
        return request
    }

    private mutating func answered(_ request: Int, _ availability: TranslationAvailability, _ patience: Int, _ now: Int, _ out: inout [Action]) {
        if let current, case .asking(request, let hasFailed) = current.stage {
            learn(current.job.language, request, availability)
            if !hasFailed, self.availability(of: current.job.language) == .installed { return translate(patience, now, &out) }
            putBack()
            return goOn(patience, now, &out)
        }
        guard request != 0, let i = checks.firstIndex(where: { $0.request == request }) else { return }
        learn(checks[i].languages.removeFirst(), request, availability)
        checks[i].request = 0
        goOnChecking(checks[i].id, &out)
    }

    private mutating func learn(_ language: CallLanguage, _ request: Int, _ availability: TranslationAvailability) {
        guard let i = known.firstIndex(where: { $0.language == language }), request >= known[i].answer else { return }
        let before = known[i].availability
        (known[i].availability, known[i].answer) = (availability, request)
        guard availability == .installed, let before, before != .installed else { return }
        for var job in newLines where job.language == language {
            job.isEarlier = true
            earlierLines.append(job)
        }
        newLines.removeAll { $0.language == language }
    }

    private mutating func work(_ out: inout [Action]) {
        guard !isWorking, into != nil else { return }
        isWorking = true
        turns.append(.work)
        out.append(.takeTurn)
    }

    private mutating func takeNext() -> Job? {
        if let i = newQuestions.firstIndex(where: canTry) { return newQuestions.remove(at: i) }
        if let i = newLines.firstIndex(where: canTry) { return newLines.remove(at: i) }
        return earlierLines.lastIndex(where: canTry).map { earlierLines.remove(at: $0) }
    }

    private mutating func goOn(_ patience: Int, _ now: Int, _ out: inout [Action]) {
        guard let job = takeNext() else { return isWorking = false }
        if availability(of: job.language) == nil {
            let request = askAbout(job.language, &out)
            current = Current(job: job, isGone: false, stage: .asking(request: request, hasFailed: false))
        } else {
            current = Current(job: job, isGone: false, stage: .translating(request: 0, by: 0))
            translate(patience, now, &out)
        }
    }

    private mutating func translate(_ patience: Int, _ now: Int, _ out: inout [Action]) {
        guard let job = current?.job else { return }
        let request = newID()
        out.append(.translate(request: request, job.target, job.language))
        current?.stage = .translating(request: request, by: now + patience)
    }

    private mutating func translated(_ request: Int, hasText: Bool, _ patience: Int, _ now: Int, _ out: inout [Action]) {
        guard let current, case .translating(request, _) = current.stage else { return }
        guard hasText else {
            let next = askAbout(current.job.language, &out)
            self.current?.stage = .asking(request: next, hasFailed: true)
            return
        }
        self.current = nil
        if !current.isGone {
            out.append(.show(current.job.target, request: request))
            if case .question(let id) = current.job.target { done.append(id) }
        }
        goOn(patience, now, &out)
    }

    private mutating func putBack() {
        guard let current else { return }
        self.current = nil
        guard !current.isGone else { return }
        var job = current.job
        let hasFailed = availability(of: job.language) == .installed
        if hasFailed {
            if let i = failures.firstIndex(where: { $0.target == job.target }) { return failures[i].count += 1 }
            failures.append(Failure(target: job.target, count: 1))
            job.isEarlier = true
        }
        switch job.target {
        case .question(let id): if onScreen.contains(id) { newQuestions.insert(job, at: hasFailed ? newQuestions.endIndex : 0) }
        case .line: if job.isEarlier { earlierLines.append(job) } else { newLines.insert(job, at: 0) }
        }
    }
}

extension TranslationRests {
    func afterInSwift(_ problem: Problem, pause: Int, now: Int) -> Self {
        let rest: Int? = switch problem {
        case .usageLimit, .notLoggedIn, .notInstalled, .unavailable: 600_000
        case .other: failures > 0 ? pause : nil
        }
        return Self(failures: failures + 1, until: rest.map { now + $0 } ?? until)
    }
}
