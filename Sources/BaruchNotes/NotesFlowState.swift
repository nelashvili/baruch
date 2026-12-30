import BaruchBlood

// `NotesFlow` as bytes. Everything has its fields in the order of notes_flow.blood, so the core reads what is written here and the other way round:
// one can go on where the other stopped.

extension Packable where Self: RawRepresentable & CaseIterable, RawValue == Int {
    func pack(to packer: inout Packer) { packer.put(count: rawValue) }
    init(from unpacker: inout Unpacker) throws {
        guard let value = Self(rawValue: try unpacker.count()) else { throw CoreError.unreadable }
        self = value
    }
}
extension NotesFlow.Voice: Packable {}
extension NotesFlow.Problem: Packable {}
extension NotesFlow.State: Packable {}
extension NotesFlow.Hints: Packable {}

/// An event and its time, as the core gets them.
struct NotesFlowTold: Packable {
    var event: NotesFlow.Event, at: NotesFlow.Moment

    func pack(to packer: inout Packer) {
        packer.put(event)
        packer.put(at)
    }
    init(_ event: NotesFlow.Event, at now: NotesFlow.Moment) { (self.event, at) = (event, now) }
    init(from unpacker: inout Unpacker) throws { (event, at) = (try unpacker.value(), try unpacker.value()) }
}

extension NotesFlow.Moment: Packable {
    func pack(to packer: inout Packer) {
        packer.put(ms)
        packer.put(date)
        for flag in [notesPaused, answersPaused, hintsPaused] { packer.put(flag) }
    }
    init(from unpacker: inout Unpacker) throws {
        self.init(ms: try unpacker.number(), date: try unpacker.double(), notesPaused: try unpacker.bool(), answersPaused: try unpacker.bool(), hintsPaused: try unpacker.bool())
    }
}

extension NotesFlow.Settings: Packable {
    func pack(to packer: inout Packer) {
        packer.put(interval)
        packer.put(hintInterval)
        packer.put(answersWithin)
        packer.put(isAutomatic)
        packer.put(keepsReady)
    }
    init(from unpacker: inout Unpacker) throws {
        self.init(interval: try unpacker.number(), hintInterval: try unpacker.number(), answersWithin: try unpacker.optionalDouble(), isAutomatic: try unpacker.bool(), keepsReady: try unpacker.bool())
    }
}

extension NotesFlow.Heard: Packable {
    func pack(to packer: inout Packer) {
        packer.put(line)
        packer.put(voice)
        packer.put(time)
        for number in [characters, pieces, words] { packer.put(number) }
        packer.put(asks)
        packer.put(isWhole)
    }
    init(from unpacker: inout Unpacker) throws {
        self.init(line: try unpacker.number(), voice: try unpacker.value(), time: try unpacker.double(), characters: try unpacker.number(), pieces: try unpacker.number(), words: try unpacker.number(),
                  asks: try unpacker.bool(), isWhole: try unpacker.bool())
    }
}

extension NotesFlow.Event: Packable {
    func pack(to packer: inout Packer) {
        func put(_ which: Int, _ rest: (inout Packer) -> Void = { _ in }) {
            packer.put(count: which)
            rest(&packer)
        }
        switch self {
        case .start: put(0)
        case .stop: put(1)
        case .finish(let retryAfter): put(2) { $0.put(retryAfter) }
        case .leaveFinal: put(3)
        case .heard(let line): put(4) { $0.put(line) }
        case .ask(let question): put(5) { $0.put(question) }
        case .update(let byItself): put(6) { $0.put(byItself) }
        case .quiet(let isOn): put(7) { $0.put(isOn) }
        case .automatic(let isOn): put(8) { $0.put(isOn) }
        case .interval(let interval): put(9) { $0.put(interval) }
        case .otherLanguage: put(10)
        case .slide(let slide): put(11) { $0.put(slide) }
        case .renamed(let renaming): put(12) { $0.put(renaming) }
        case .wrote(let request, let text): put(13) { $0.put(request); $0.put(text) }
        case .replied(let request, let text): put(14) { $0.put(request); $0.put(text) }
        case .notesCame(let request, let memory): put(15) { $0.put(request); $0.put(memory) }
        case .finalCame(let request): put(16) { $0.put(request) }
        case .failed(let request, let problem): put(17) { $0.put(request); $0.put(problem) }
        case .tick: put(18)
        case .ended: put(19)
        }
    }

    init(from unpacker: inout Unpacker) throws {
        self = switch try unpacker.count() {
        case 0: .start
        case 1: .stop
        case 2: .finish(retryAfter: try unpacker.number())
        case 3: .leaveFinal
        case 4: .heard(try unpacker.value())
        case 5: .ask(question: try unpacker.optionalNumber())
        case 6: .update(byItself: try unpacker.bool())
        case 7: .quiet(try unpacker.bool())
        case 8: .automatic(try unpacker.bool())
        case 9: .interval(try unpacker.number())
        case 10: .otherLanguage
        case 11: .slide(try unpacker.optionalNumber())
        case 12: .renamed(try unpacker.number())
        case 13: .wrote(request: try unpacker.number(), text: try unpacker.text())
        case 14: .replied(request: try unpacker.number(), text: try unpacker.text())
        case 15: .notesCame(request: try unpacker.number(), memory: try unpacker.optionalBool())
        case 16: .finalCame(request: try unpacker.number())
        case 17: .failed(request: try unpacker.number(), try unpacker.value())
        case 18: .tick
        case 19: .ended
        default: throw CoreError.unreadable
        }
    }
}

extension NotesFlow.Span: Packable {
    func pack(to packer: inout Packer) {
        packer.put(from)
        packer.put(count)
    }
    init(from unpacker: inout Unpacker) throws { self.init(from: try unpacker.number(), count: try unpacker.number()) }
}

extension NotesFlow.Question: Packable {
    func pack(to packer: inout Packer) {
        switch self {
        case .none: packer.put(count: 0)
        case .given(let number):
            packer.put(count: 1)
            packer.put(number)
        case .heard(let lines):
            packer.put(count: 2)
            packer.put(lines)
        }
    }
    init(from unpacker: inout Unpacker) throws {
        self = switch try unpacker.count() {
        case 0: .none
        case 1: .given(try unpacker.number())
        case 2: .heard(try unpacker.numbers())
        default: throw CoreError.unreadable
        }
    }
}

extension NotesFlow.Shown: Packable {
    func pack(to packer: inout Packer) {
        packer.put(answer)
        packer.put(request)
        packer.put(state)
        packer.put(askedAt)
        packer.put(firstWordAfter)
        packer.put(finishedAfter)
    }
    init(from unpacker: inout Unpacker) throws {
        self.init(answer: try unpacker.number(), request: try unpacker.number(), state: try unpacker.value(), askedAt: try unpacker.double(), firstWordAfter: try unpacker.optionalDouble(),
                  finishedAfter: try unpacker.optionalDouble())
    }
}

/// Only read: the core never gets these.
extension NotesFlow.Came {
    init(from unpacker: inout Unpacker) throws {
        self.init(actions: try unpacker.list { try .init(from: &$0) }, wakeAt: try unpacker.optionalNumber(), hints: try unpacker.value())
    }
}

extension NotesFlow.Action {
    init(from unpacker: inout Unpacker) throws {
        self = switch try unpacker.count() {
        case 0: .askNotes(request: try unpacker.number(), byHand: try unpacker.bool(), context: try unpacker.value(), new: try unpacker.values(), slide: try unpacker.optionalNumber(), seconds: try unpacker.number())
        case 1: .askAnswer(request: try unpacker.number(), answer: try unpacker.number(), detected: try unpacker.bool(), question: try unpacker.value(), recent: try unpacker.value())
        case 2: .askHints(request: try unpacker.number(), answer: try unpacker.number(), recent: try unpacker.value())
        case 3: .askFinal(request: try unpacker.number(), seconds: try unpacker.number())
        case 4: .cancel(request: try unpacker.number())
        case 5: .getReady(answers: try unpacker.bool(), hints: try unpacker.bool())
        case 6: .add(answer: try unpacker.number(), question: try unpacker.optionalNumber())
        case 7: .show(try unpacker.value())
        case 8: .remove(answer: try unpacker.number())
        case 9: .stepBack(answer: try unpacker.number())
        case 10: .setHints(answer: try unpacker.number(), request: try unpacker.number())
        case 11: .current(answer: try unpacker.optionalNumber())
        case 12: .skipped(answer: try unpacker.number(), request: try unpacker.number())
        case 13: .takeNotes(request: try unpacker.number(), renamed: try unpacker.numbers())
        case 14: .notesFailed(request: try unpacker.number())
        case 15: .updateEnded
        case 16: .finalDone(request: try unpacker.number())
        case 17: .finalFailed(request: try unpacker.number())
        case 18: .nothingSaid
        case 19: .over
        default: throw CoreError.unreadable
        }
    }
}

// MARK: The state

extension NotesFlow.Line: Packable {
    func pack(to packer: inout Packer) {
        packer.put(line)
        packer.put(time)
        packer.put(characters)
        packer.put(words)
        packer.put(inNotes)
        packer.put(inMemory)
    }
    init(from unpacker: inout Unpacker) throws {
        self.init(line: try unpacker.number(), time: try unpacker.double(), characters: try unpacker.number(), words: try unpacker.number(), inNotes: try unpacker.bool(), inMemory: try unpacker.bool())
    }
}

extension NotesFlow.OnScreen: Packable {
    func pack(to packer: inout Packer) {
        packer.put(answer)
        packer.put(state)
        packer.put(beingAnswered)
        packer.put(repliedAt)
    }
    init(from unpacker: inout Unpacker) throws {
        self.init(answer: try unpacker.number(), state: try unpacker.value(), beingAnswered: try unpacker.optionalDouble(), repliedAt: try unpacker.optionalDouble())
    }
}

extension NotesFlow.AnswerRun: Packable {
    func pack(to packer: inout Packer) {
        packer.put(request)
        packer.put(answer)
        packer.put(detected)
        packer.put(replaces)
        packer.put(askedAt)
        packer.put(firstWordAfter)
        packer.put(hasBegun)
        packer.put(text)
    }
    init(from unpacker: inout Unpacker) throws {
        self.init(request: try unpacker.number(), answer: try unpacker.number(), detected: try unpacker.bool(), replaces: try unpacker.bool(), askedAt: try unpacker.double(),
                  firstWordAfter: try unpacker.optionalDouble(), hasBegun: try unpacker.bool(), text: try unpacker.text())
    }
}

extension NotesFlow.Detected: Packable {
    func pack(to packer: inout Packer) {
        packer.put(answer)
        packer.put(heard)
        packer.put(lastTime)
        packer.put(lastPieces)
        packer.put(isWhole)
        packer.put(askedAt)
        packer.put(began)
        for flag in [isHidden, wasSkipped, userSpoke] { packer.put(flag) }
    }
    init(from unpacker: inout Unpacker) throws {
        self.init(answer: try unpacker.number(), heard: try unpacker.numbers(), lastTime: try unpacker.double(), lastPieces: try unpacker.number(), isWhole: try unpacker.bool(), askedAt: try unpacker.double(),
                  began: try unpacker.number(), isHidden: try unpacker.bool(), wasSkipped: try unpacker.bool(), userSpoke: try unpacker.bool())
    }
}

extension NotesFlow.HintsRun: Packable {
    func pack(to packer: inout Packer) {
        switch self {
        case .none: packer.put(count: 0)
        case .waiting(let time):
            packer.put(count: 1)
            packer.put(time)
        case .asking(let request, let asked):
            packer.put(count: 2)
            packer.put(request)
            packer.put(asked)
        }
    }
    init(from unpacker: inout Unpacker) throws {
        self = switch try unpacker.count() {
        case 0: .none
        case 1: .waiting(until: try unpacker.number())
        case 2: .asking(request: try unpacker.number(), asked: try unpacker.double())
        default: throw CoreError.unreadable
        }
    }
}

extension NotesFlow.Followed: Packable {
    func pack(to packer: inout Packer) {
        packer.put(answer)
        packer.put(detected)
        packer.put(newPieces)
        packer.put(updated)
        packer.put(failures)
        packer.put(run)
    }
    init(from unpacker: inout Unpacker) throws {
        self.init(answer: try unpacker.number(), detected: try unpacker.bool(), newPieces: try unpacker.number(), updated: try unpacker.number(), failures: try unpacker.number(), run: try unpacker.value())
    }
}

extension NotesFlow.NotesRun: Packable {
    func pack(to packer: inout Packer) {
        packer.put(request)
        packer.put(byItself)
        packer.put(lines)
        packer.put(leavesSome)
        packer.put(slide)
        packer.put(renamed)
    }
    init(from unpacker: inout Unpacker) throws {
        self.init(request: try unpacker.number(), byItself: try unpacker.bool(), lines: try unpacker.numbers(), leavesSome: try unpacker.bool(), slide: try unpacker.optionalNumber(), renamed: try unpacker.numbers())
    }
}

extension NotesFlow.Timer: Packable {
    func pack(to packer: inout Packer) {
        switch self {
        case .off: packer.put(count: 0)
        case .due(let time):
            packer.put(count: 1)
            packer.put(time)
        case .running: packer.put(count: 2)
        }
    }
    init(from unpacker: inout Unpacker) throws {
        self = switch try unpacker.count() {
        case 0: .off
        case 1: .due(try unpacker.number())
        case 2: .running
        default: throw CoreError.unreadable
        }
    }
}

extension NotesFlow.FinalRun: Packable {
    func pack(to packer: inout Packer) {
        switch self {
        case .none: packer.put(count: 0)
        case .asking(let request, let isRetry):
            packer.put(count: 1)
            packer.put(request)
            packer.put(isRetry)
        case .waiting(let time):
            packer.put(count: 2)
            packer.put(time)
        }
    }
    init(from unpacker: inout Unpacker) throws {
        self = switch try unpacker.count() {
        case 0: .none
        case 1: .asking(request: try unpacker.number(), isRetry: try unpacker.bool())
        case 2: .waiting(until: try unpacker.number())
        default: throw CoreError.unreadable
        }
    }
}

extension NotesFlow: Packable {
    func pack(to packer: inout Packer) {
        packer.put(header: "BNFL", version: 1)
        packer.put(settings)
        for flag in [isQuiet, isOver, hasMemory] { packer.put(flag) }
        packer.put(nextID)
        packer.put(lines)
        packer.put(updatesSkipped)
        packer.put(slide)
        packer.put(slideIsInNotes)
        packer.put(timer)
        packer.put(notesRun)
        packer.put(answers)
        packer.put(current)
        packer.put(answerRuns)
        packer.put(latest)
        packer.put(followed)
        packer.put(finalRun)
        packer.put(retryAfter)
    }

    init(from unpacker: inout Unpacker) throws {
        try unpacker.expect(header: "BNFL", version: 1)
        self.init(try unpacker.value())
        (isQuiet, isOver, hasMemory) = (try unpacker.bool(), try unpacker.bool(), try unpacker.bool())
        nextID = try unpacker.number()
        lines = try unpacker.values()
        updatesSkipped = try unpacker.number()
        slide = try unpacker.optionalNumber()
        slideIsInNotes = try unpacker.bool()
        timer = try unpacker.value()
        notesRun = try unpacker.value()
        answers = try unpacker.values()
        current = try unpacker.optionalNumber()
        answerRuns = try unpacker.values()
        latest = try unpacker.value()
        followed = try unpacker.value()
        finalRun = try unpacker.value()
        retryAfter = try unpacker.number()
    }
}
