/// What `CallNotes` decides during a call: when to ask for notes, answers and hints, what a reply changes, and what is on screen. Events and
/// the time go in, and what to do comes out. It has no texts but the first words of an answer that isn't on screen yet: lines, questions, slides
/// and answers are numbers here, and the texts, prompts and requests stay with `CallNotes`.
///
/// notes_flow.blood is its port, which both apps run. This one stays for one release: it takes over in the middle of a call when the core fails, from
/// the same saved state (NotesFlowState.swift). Whatever changes here has to change there too.
struct NotesFlow: Equatable, Sendable {
    /// When something happens. `ms` is from a clock that doesn't go back, and `date` in seconds, as in the lines.
    struct Moment: Equatable, Sendable, Codable {
        var ms: Int, date: Double
        /// What the AI is left alone with for now.
        var notesPaused = false, answersPaused = false, hintsPaused = false
    }

    struct Settings: Equatable, Sendable, Codable {
        /// Between updates of the notes, and at least between those of the hints. In milliseconds.
        var interval: Int, hintInterval: Int
        /// In seconds. Questions asked longer ago get no answer. Nil answers them all.
        var answersWithin: Double?
        var isAutomatic: Bool
        /// Whether programs are kept ready for the next answer.
        var keepsReady: Bool
    }

    enum Voice: Int, Sendable, Codable, CaseIterable {
        case user
        /// Someone else in the room with the user.
        case room
        case them
        /// It may be the user's own.
        case unsure
    }

    struct Heard: Equatable, Sendable, Codable {
        /// The lines are numbered as they come, which isn't always the order in which they were said.
        var line: Int, voice: Voice, time: Double
        var characters: Int
        /// Parts between spaces, which tell how long it took to say. `words` counts Japanese and Chinese too.
        var pieces: Int, words: Int
        /// There is a question in it.
        var asks: Bool
        /// It ends with a full stop, a question mark or an exclamation mark.
        var isWhole: Bool
    }

    enum Problem: Int, Sendable, Codable, CaseIterable {
        /// It wasn't sent, because the AI is left alone.
        case paused
        /// The same may work a moment later.
        case mayPass
        case lasting
    }

    enum Event: Equatable, Sendable, Codable {
        case start
        /// The call is over, with everything that goes on for it.
        case stop
        /// Write the final notes. After a failure that may pass they are tried once more, that many milliseconds later.
        case finish(retryAfter: Int)
        /// Nobody waits for them any more.
        case leaveFinal
        case heard(Heard)
        /// The user wants an answer: to this question, or to whatever is open.
        case ask(question: Int?)
        case update(byItself: Bool)
        case quiet(Bool)
        case automatic(Bool)
        case interval(Int)
        /// Another language is spoken, so what is ready has the wrong instructions.
        case otherLanguage
        /// What is on the shared screen now. The same number is the same slide.
        case slide(Int?)
        case renamed(Int)
        /// A piece of an answer.
        case wrote(request: Int, text: String)
        /// All of an answer or of the hints, without spaces around it.
        case replied(request: Int, text: String)
        /// The notes came. `memory` is nil if the reply had none, and else whether there is anything in it now.
        case notesCame(request: Int, memory: Bool?)
        case finalCame(request: Int)
        case failed(request: Int, Problem)
        /// Only the time.
        case tick
        /// The call is over, and its final notes come later or not at all. Only answers on their way are finished.
        case ended
    }

    /// Lines next to each other, by their places in the order they were said.
    struct Span: Equatable, Sendable, Codable { var from: Int, count: Int }

    enum Question: Equatable, Sendable, Codable {
        case none
        /// The one that came with `ask`.
        case given(Int)
        /// In what these lines say together.
        case heard([Int])
    }

    enum State: Int, Sendable, Codable, CaseIterable { case writing, done, failed }

    struct Shown: Equatable, Sendable, Codable {
        var answer: Int, request: Int, state: State
        /// Its text is all that the request brought so far.
        var askedAt: Double, firstWordAfter: Double?, finishedAfter: Double?
    }

    enum Action: Equatable, Sendable, Codable {
        case askNotes(request: Int, byHand: Bool, context: Span, new: [Span], slide: Int?, seconds: Int)
        case askAnswer(request: Int, answer: Int, detected: Bool, question: Question, recent: Span)
        case askHints(request: Int, answer: Int, recent: Span)
        case askFinal(request: Int, seconds: Int)
        /// Its reply isn't waited for any more.
        case cancel(request: Int)
        /// Have programs ready for the next ones.
        case getReady(answers: Bool, hints: Bool)
        /// One that the user asked for, on screen from the start.
        case add(answer: Int, question: Int?)
        case show(Shown)
        case remove(answer: Int)
        /// The user has dealt with it.
        case stepBack(answer: Int)
        case setHints(answer: Int, request: Int)
        /// The answer that helps now.
        case current(answer: Int?)
        /// It asked nothing, or nothing of the user.
        case skipped(answer: Int, request: Int)
        /// These names were changed while the notes were being written.
        case takeNotes(request: Int, renamed: [Int])
        case notesFailed(request: Int)
        /// No update of the notes is on its way any more.
        case updateEnded
        case finalDone(request: Int)
        case finalFailed(request: Int)
        case nothingSaid
        /// Nothing else is to be asked in this call.
        case over
    }

    /// What comes of an event.
    struct Came: Equatable, Sendable, Codable {
        var actions: [Action]
        /// When to send the next `tick`, if nothing else happens before.
        var wakeAt: Int?
        var hints: Hints
    }

    struct Line: Equatable, Sendable {
        var line: Int, time: Double, characters: Int, words: Int
        var inNotes = false, inMemory = false
    }

    struct OnScreen: Equatable, Sendable {
        var answer: Int, state: State
        /// When the user started to reply, and when the others went on after that.
        var beingAnswered: Double?, repliedAt: Double?
    }

    struct AnswerRun: Equatable, Sendable {
        var request: Int, answer: Int, detected: Bool
        /// Words the user may be reading aloud must not vanish and grow back.
        var replaces: Bool
        var askedAt: Double
        var firstWordAfter: Double?
        var hasBegun = false
        /// Only of a detected one, for `skip`.
        var text = ""
    }

    /// The last question found, until the user speaks and its answer is out. Its answer stays off the screen until Claude agrees that it needs one, so false
    /// alarms never show.
    struct Detected: Equatable, Sendable {
        var answer: Int
        /// All its lines, also those around the question.
        var heard: [Int]
        var lastTime: Double, lastPieces: Int, isWhole: Bool
        var askedAt: Double, began: Int
        /// Claude is working on it and nothing is on screen yet.
        var isHidden = true
        var wasSkipped = false, userSpoke = false

        /// Whether the line starts so soon that it belongs to the same stretch of talk. Lines only carry their start time, so this allows for saying the previous one at
        /// a slow two words a second.
        func runsInto(_ line: Heard) -> Bool { line.time - lastTime < Double(lastPieces) / 2 + 2 }
    }

    enum HintsRun: Equatable, Sendable { case none, waiting(until: Int), asking(request: Int, asked: Double) }

    /// The hints on screen for a big question, kept up to date while people talk about it.
    struct Followed: Equatable, Sendable {
        var answer: Int
        /// Nobody asked for them.
        var detected: Bool
        /// Said since the hints were last written.
        var newPieces = 0
        var updated: Int, failures = 0
        var run = HintsRun.none
    }

    struct NotesRun: Equatable, Sendable {
        var request: Int, byItself: Bool
        var lines: [Int]
        /// There was more than fits in one request.
        var leavesSome: Bool
        var slide: Int?
        var renamed: [Int] = []
    }

    /// `running` waits for the update that it began.
    enum Timer: Equatable, Sendable { case off, due(Int), running }
    enum FinalRun: Equatable, Sendable { case none, asking(request: Int, isRetry: Bool), waiting(until: Int) }

    /// Whether there are hints to keep up with the talk, and whether an update of them has begun.
    enum Hints: Int, Sendable, Codable, CaseIterable { case none, followed, updating }

    // The order of what is stored here, and in the types above, is the order in which it is saved.
    var settings: Settings
    var isQuiet = false, isOver = false, hasMemory = false
    var nextID = 1
    var lines: [Line] = []
    var updatesSkipped = 0
    var slide: Int?
    var slideIsInNotes = true
    var timer = Timer.off
    var notesRun: NotesRun?
    var answers: [OnScreen] = []
    var current: Int?
    var answerRuns: [AnswerRun] = []
    var latest: Detected?
    var followed: Followed?
    var finalRun = FinalRun.none
    var retryAfter = 0

    init(_ settings: Settings) { self.settings = settings }

    /// In characters: around 12 minutes of talk.
    private static let recentLength = 12_000
    static let skip = "[skip]", done = "[done]"

    var hints: Hints { followed.map { $0.run == .none ? .followed : .updating } ?? .none }

    /// When to send the next `tick`, if nothing else happens before.
    var wakeAt: Int? {
        var times: [Int] = []
        if case .due(let time) = timer { times.append(time) }
        if case .waiting(let time) = followed?.run { times.append(time) }
        if case .waiting(let time) = finalRun { times.append(time) }
        return times.min()
    }

    mutating func step(_ event: Event, at now: Moment) -> [Action] {
        var out: [Action] = []
        // First what the time brings. But nothing is asked for only to be called off.
        switch event {
        case .stop, .finish, .leaveFinal, .ended, .quiet(true): break
        default: pass(now, &out)
        }
        switch event {
        case .start:
            guard !isOver else { break }
            timer = .due(now.ms + settings.interval)
            getReady(&out)
        case .stop: stop(&out)
        case .finish(let wait):
            guard finalRun == .none else { break }  // Never two at a time.
            stop(&out)
            retryAfter = wait
            if lines.isEmpty { out.append(.nothingSaid) } else { askFinal(isRetry: false, &out) }
        case .leaveFinal:
            if case .asking(let request, _) = finalRun { out.append(.cancel(request: request)) }
            finalRun = .none
        case .heard(let line): if !isOver { heard(line, now, &out) }
        case .ask(let question):
            guard !isOver else { break }
            // Otherwise the same question could get two answers.
            if question == nil, let latest, latest.isHidden { discard(latest.answer, &out) }
            let answer = newID()
            answers.append(OnScreen(answer: answer, state: .writing))
            out.append(.add(answer: answer, question: question))
            setCurrent(answer, &out)
            ask(answer, question.map(Question.given) ?? .none, askedAt: now.date, detected: false, &out)
        case .update(let byItself): _ = update(byItself: byItself, now, &out)
        case .quiet(let isOn):
            guard isOn != isQuiet else { break }
            isQuiet = isOn
            if isOn { quietDown(now, &out) } else if timer != .off {
                timer = .due(now.ms + settings.interval)
                getReady(&out)
                _ = update(byItself: true, now, &out)
            }
        case .automatic(let isOn): settings.isAutomatic = isOn
        case .interval(let interval):
            settings.interval = interval
            if timer != .off { timer = .due(now.ms + interval) }
        case .otherLanguage: if timer != .off { getReady(&out) }
        case .slide(let new):
            guard !isOver, new != slide else { break }
            slide = new
            slideIsInNotes = new == nil
        case .renamed(let renaming): notesRun?.renamed.append(renaming)
        case .wrote(let request, let text): wrote(request, text, now, &out)
        case .replied(let request, let text): replied(request, text, now, &out)
        case .notesCame(let request, let memory): notesCame(request, memory, now, &out)
        case .finalCame(let request):
            guard case .asking(request, _) = finalRun else { break }
            finalRun = .none
            out.append(.finalDone(request: request))
        case .failed(let request, let problem): failed(request, problem, now, &out)
        case .tick: break
        case .ended:
            endNotes(&out)
            stopFollowing(&out)
            out.append(.over)
        }
        return out
    }

    private mutating func newID() -> Int {
        defer { nextID += 1 }
        return nextID
    }

    /// What is due by now.
    private mutating func pass(_ now: Moment, _ out: inout [Action]) {
        if case .due(let time) = timer, now.ms >= time {
            timer = .due(now.ms + settings.interval)
            if isWorthUpdating(), update(byItself: true, now, &out) { timer = .running }
        }
        if case .waiting(let time) = followed?.run, now.ms >= time { askHints(now, &out) }
        if case .waiting(let time) = finalRun, now.ms >= time { askFinal(isRetry: true, &out) }
    }

    private func getReady(_ out: inout [Action]) {
        if settings.keepsReady, !isOver { out.append(.getReady(answers: settings.isAutomatic, hints: followed != nil)) }
    }

    /// Nothing new begins after this.
    private mutating func endNotes(_ out: inout [Action]) {
        isOver = true
        timer = .off
        if let notesRun {
            out.append(.cancel(request: notesRun.request))
            self.notesRun = nil
            out.append(.updateEnded)
        }
    }

    private mutating func stop(_ out: inout [Action]) {
        endNotes(&out)
        for run in answerRuns { discard(run.answer, &out) }
        stopFollowing(&out)
        out.append(.over)
    }

    /// Calls off what nobody asked for. An answer that is being written on screen is finished: half of one helps nobody.
    private mutating func quietDown(_ now: Moment, _ out: inout [Action]) {
        if let notesRun, notesRun.byItself {
            out.append(.cancel(request: notesRun.request))
            endUpdate(now, &out)
        }
        // One that was asked for is on screen from the start.
        for run in answerRuns where answers.first(where: { $0.answer == run.answer })?.state != .writing { discard(run.answer, &out) }
        latest = nil
        if followed?.detected == true { stopFollowing(&out) }
    }

    // MARK: What is said

    private mutating func heard(_ line: Heard, _ now: Moment, _ out: inout [Action]) {
        // Lines may arrive slightly out of order.
        let place = lines.lastIndex { $0.time <= line.time }.map { $0 + 1 } ?? 0
        lines.insert(Line(line: line.line, time: line.time, characters: line.characters, words: line.words), at: place)
        switch line.voice {
        case .user: heardUser(line, now, &out)
        case .them:
            stepBack(after: line, now, &out)
            if settings.isAutomatic { heardThem(line, now, &out) }
        case .room, .unsure: break  // That isn't the user replying, and may not be a question for them.
        }
        if followed != nil {
            followed?.newPieces += line.pieces
            followTalk(now, &out)
        }
    }

    private mutating func heardThem(_ line: Heard, _ now: Moment, _ out: inout [Action]) {
        if let limit = settings.answersWithin, now.date - line.time > limit { return }
        if now.answersPaused { return }
        if var latest, !latest.userSpoke, latest.runsInto(line), now.ms - latest.began < 15_000,
           latest.wasSkipped ? !line.asks && !latest.isWhole : line.asks || !latest.isWhole {
            // The question goes on, so answer all of it. An answer already on screen stays until the new one is whole.
            latest.heard.append(line.line)
            (latest.lastTime, latest.lastPieces, latest.isWhole, latest.askedAt) = (line.time, line.pieces, line.isWhole, now.date)
            run(latest, &out)
        } else if line.asks {
            // An earlier question that is still hidden keeps running: it may be for the user, and this one for someone else.
            run(Detected(answer: newID(), heard: [line.line], lastTime: line.time, lastPieces: line.pieces, isWhole: line.isWhole, askedAt: now.date, began: now.ms), &out)
        } else if let latest, latest.isHidden, now.ms - latest.began < 3_000 {
            // Someone else on the call may have just answered it. The limit keeps steady talk from delaying it forever.
            run(latest, &out)
        }
    }

    private mutating func heardUser(_ line: Heard, _ now: Moment, _ out: inout [Action]) {
        // Shorter lines are mostly "hmm" and "good question".
        if line.pieces > 3 {
            for i in answers.indices where answers[i].repliedAt == nil && answers[i].beingAnswered == nil { answers[i].beingAnswered = now.date }
        }
        latest?.userSpoke = true
        // The user may have answered already, so let Claude look again.
        if let latest, latest.isHidden { run(latest, &out) }
    }

    /// Once the user has replied and the other side talks again, the answer has served its purpose. While the user is still replying they are reading it, so it must
    /// not fold then. Hints still being followed stay too.
    private mutating func stepBack(after line: Heard, _ now: Moment, _ out: inout [Action]) {
        guard line.pieces > 3 else { return }
        for i in answers.indices where answers[i].repliedAt == nil && answers[i].beingAnswered != nil && answers[i].answer != followed?.answer {
            answers[i].repliedAt = now.date
            out.append(.stepBack(answer: answers[i].answer))
        }
    }

    // MARK: Notes

    /// A few words don't need a request of their own: the next update has them, and answers get them anyway. After two such waits they do, so that the last thing said
    /// before a silence still gets into the notes.
    private mutating func isWorthUpdating() -> Bool {
        let words = lines.reduce(0) { $0 + ($1.inNotes ? 0 : $1.words) }
        guard words > 0, words < 40, updatesSkipped < 2 else { return true }
        updatesSkipped += 1
        return false
    }

    /// False if nothing is asked: nobody spoke, one is running, or it comes by itself in a quiet call or during a pause.
    private mutating func update(byItself: Bool, _ now: Moment, _ out: inout [Action]) -> Bool {
        guard !isOver, notesRun == nil, !(byItself && (isQuiet || now.notesPaused)) else { return false }
        updatesSkipped = 0
        // What piles up while updates fail goes in pieces, oldest first, so no request grows without limit and nothing is left out.
        let left = lines.indices.filter { !lines[$0].inNotes }
        guard let start = left.first else { return false }
        let count = fitting(left, Self.recentLength), new = left.prefix(count)
        // A few lines already covered, so "yes, let's do that" makes sense. And what the memory missed, if a reply came without it.
        let missed = hasMemory ? min(start, startSinceMemory) : start
        let context = latestLines(from: max(0, min(missed, start - 4)), to: start, Self.recentLength)
        let sent = slideIsInNotes ? nil : slide
        var spans: [Span] = []
        for place in new {
            if let last = spans.last, last.from + last.count == place { spans[spans.count - 1].count += 1 } else { spans.append(Span(from: place, count: 1)) }
        }
        let request = newID()
        notesRun = NotesRun(request: request, byItself: byItself, lines: new.map { lines[$0].line }, leavesSome: count < left.count, slide: sent)
        // After a pause there is more to read than the usual minute's talk.
        let seconds = min(180, 60 + new.reduce(0) { $0 + lines[$1].characters } / 500)
        out.append(.askNotes(request: request, byHand: !byItself, context: context, new: spans, slide: sent, seconds: seconds))
        return true
    }

    private mutating func endUpdate(_ now: Moment, _ out: inout [Action]) {
        notesRun = nil
        out.append(.updateEnded)
        if timer == .running { timer = .due(now.ms + settings.interval) }
    }

    private mutating func notesCame(_ request: Int, _ memory: Bool?, _ now: Moment, _ out: inout [Action]) {
        guard let run = notesRun, run.request == request else { return }
        for i in lines.indices where !lines[i].inNotes && run.lines.contains(lines[i].line) { lines[i].inNotes = true }
        if let memory {
            hasMemory = memory
            for i in lines.indices { lines[i].inMemory = lines[i].inNotes }
        }
        if run.slide == slide { slideIsInNotes = true }
        out.append(.takeNotes(request: request, renamed: run.renamed))
        // Only after a piece that worked: one that a pause held back leaves no error.
        notesRun = nil
        if !(run.leavesSome && update(byItself: run.byItself, now, &out)) { endUpdate(now, &out) }
    }

    // MARK: Final notes

    private mutating func askFinal(isRetry: Bool, _ out: inout [Action]) {
        let request = newID()
        finalRun = .asking(request: request, isRetry: isRetry)
        // Four minutes is plenty for half an hour of talk, and little for three hours of it.
        out.append(.askFinal(request: request, seconds: min(600, 240 + lines.reduce(0) { $0 + $1.characters } / 500)))
    }

    // MARK: Answers

    /// Asks about a detected question, replacing any earlier try.
    private mutating func run(_ detected: Detected, _ out: inout [Action]) {
        var detected = detected
        (detected.isHidden, detected.wasSkipped) = (true, false)
        latest = detected
        cancelRun(of: detected.answer, &out)
        if followed?.answer == detected.answer { stopFollowing(&out) }
        ask(detected.answer, .heard(detected.heard), askedAt: detected.askedAt, detected: true, &out)
    }

    private mutating func ask(_ answer: Int, _ question: Question, askedAt: Double, detected: Bool, _ out: inout [Action]) {
        let request = newID()
        answerRuns.append(AnswerRun(request: request, answer: answer, detected: detected, replaces: detected && answers.contains { $0.answer == answer }, askedAt: askedAt))
        out.append(.askAnswer(request: request, answer: answer, detected: detected, question: question, recent: recentLines))
    }

    private mutating func cancelRun(of answer: Int, _ out: inout [Action]) {
        guard let place = answerRuns.firstIndex(where: { $0.answer == answer }) else { return }
        out.append(.cancel(request: answerRuns.remove(at: place).request))
    }

    private mutating func wrote(_ request: Int, _ text: String, _ now: Moment, _ out: inout [Action]) {
        guard let place = answerRuns.firstIndex(where: { $0.request == request }) else { return }
        if !answerRuns[place].hasBegun {
            answerRuns[place].hasBegun = true
            getReady(&out)
        }
        if answerRuns[place].detected {
            answerRuns[place].text += text
            guard Self.mayShow(answerRuns[place].text) else { return }
        }
        if answerRuns[place].firstWordAfter == nil { answerRuns[place].firstWordAfter = now.date - answerRuns[place].askedAt }
        if !answerRuns[place].replaces { show(answerRuns[place], .writing, nil, &out) }
    }

    /// Whether what there is of a detected answer is more than `skip`. A lone first letter or bullet would sit there if a longer question restarts the answer.
    static func mayShow(_ text: String) -> Bool {
        if skip.hasPrefix(text) || text.contains(skip) { return false }
        return text.split(whereSeparator: \.isWhitespace).filter { $0.contains { $0.isLetter || $0.isNumber } }.count >= 2
    }

    private mutating func show(_ run: AnswerRun, _ state: State, _ finishedAfter: Double?, _ out: inout [Action]) {
        out.append(.show(Shown(answer: run.answer, request: run.request, state: state, askedAt: run.askedAt, firstWordAfter: run.firstWordAfter, finishedAfter: finishedAfter)))
        if let place = answers.firstIndex(where: { $0.answer == run.answer }) { answers[place].state = state } else {
            answers.append(OnScreen(answer: run.answer, state: state))
            setCurrent(run.answer, &out)
        }
        if latest?.answer == run.answer { latest?.isHidden = false }
    }

    private mutating func replied(_ request: Int, _ text: String, _ now: Moment, _ out: inout [Action]) {
        if case .asking(request, let asked) = followed?.run { return hintsCame(request, text, asked, now, &out) }
        guard let place = answerRuns.firstIndex(where: { $0.request == request }) else { return }
        let run = answerRuns.remove(at: place)
        if !run.hasBegun { getReady(&out) }
        // Claude sometimes explains itself before the skip.
        if text.isEmpty || run.detected && text.contains(Self.skip) {
            // A finished answer to the first part of the question is still worth keeping.
            remove(run.answer, unless: .done, &out)
            out.append(.skipped(answer: run.answer, request: request))
            if latest?.answer == run.answer { latest?.wasSkipped = true }
        } else {
            show(run, .done, now.date - run.askedAt, &out)
            if !Hint.parse(text).isEmpty, !(run.detected && isQuiet) { follow(run.answer, detected: run.detected, now, &out) }
        }
        if latest?.answer == run.answer { latest?.isHidden = false }
    }

    private mutating func failed(_ request: Int, _ problem: Problem, _ now: Moment, _ out: inout [Action]) {
        if notesRun?.request == request {
            if problem != .paused { out.append(.notesFailed(request: request)) }
            return endUpdate(now, &out)
        }
        if case .asking(request, let isRetry) = finalRun {
            if problem != .lasting, !isRetry {
                finalRun = .waiting(until: now.ms + retryAfter)
            } else {
                finalRun = .none
                out.append(.finalFailed(request: request))
            }
            return
        }
        if case .asking(request, _) = followed?.run {
            // The hints on screen still help, so this fails quietly, and gives up if it keeps failing.
            followed?.run = .none
            followed?.updated = now.ms
            if problem != .paused { followed?.failures += 1 }
            if let failures = followed?.failures, failures >= 3 { followed = nil }
            return followTalk(now, &out)
        }
        guard let place = answerRuns.firstIndex(where: { $0.request == request }) else { return }
        let run = answerRuns.remove(at: place)
        if problem == .paused { remove(run.answer, unless: .done, &out) } else if !answers.contains(where: { $0.answer == run.answer && $0.state == .done }) {
            show(run, .failed, nil, &out)
        }
        if latest?.answer == run.answer { latest?.isHidden = false }
    }

    /// Stops an unfinished answer and removes it.
    private mutating func discard(_ answer: Int, _ out: inout [Action]) {
        cancelRun(of: answer, &out)
        if answers.contains(where: { $0.answer == answer && $0.state == .writing }) { remove(answer, unless: .done, &out) }
        if latest?.answer == answer { latest = nil }
    }

    private mutating func remove(_ answer: Int, unless state: State, _ out: inout [Action]) {
        guard let place = answers.firstIndex(where: { $0.answer == answer && $0.state != state }) else { return }
        answers.remove(at: place)
        out.append(.remove(answer: answer))
        if !answers.contains(where: { $0.answer == current }) { setCurrent(followed?.answer ?? answers.last?.answer, &out) }
    }

    private mutating func setCurrent(_ answer: Int?, _ out: inout [Action]) {
        guard answer != current else { return }
        current = answer
        out.append(.current(answer: answer))
    }

    // MARK: Hints that follow the talk

    private mutating func follow(_ answer: Int, detected: Bool, _ now: Moment, _ out: inout [Action]) {
        stopFollowing(&out)
        guard !isOver else { return }
        followed = Followed(answer: answer, detected: detected, updated: now.ms)
        getReady(&out)
    }

    private mutating func stopFollowing(_ out: inout [Action]) {
        if case .asking(let request, _) = followed?.run { out.append(.cancel(request: request)) }
        followed = nil
    }

    /// Updates the hints once enough was said, one update at a time.
    private mutating func followTalk(_ now: Moment, _ out: inout [Action]) {
        guard let followed, followed.newPieces >= 6, followed.run == .none, !now.hintsPaused else { return }
        let time = followed.updated + settings.hintInterval
        self.followed?.run = .waiting(until: time)
        if now.ms >= time { askHints(now, &out) }
    }

    private mutating func askHints(_ now: Moment, _ out: inout [Action]) {
        guard let answer = followed?.answer, answers.contains(where: { $0.answer == answer }) else { return stopFollowing(&out) }
        let request = newID()
        followed?.newPieces = 0
        followed?.run = .asking(request: request, asked: now.date)
        out.append(.askHints(request: request, answer: answer, recent: recentLines))
    }

    private mutating func hintsCame(_ request: Int, _ text: String, _ asked: Double, _ now: Moment, _ out: inout [Action]) {
        getReady(&out)
        followed?.run = .none
        followed?.updated = now.ms
        followed?.failures = 0
        if text.hasPrefix(Self.done) { return followed = nil }
        if !Hint.parse(text).isEmpty, let answer = followed?.answer, answers.contains(where: { $0.answer == answer }) {
            out.append(.setHints(answer: answer, request: request))
            // Back from a side question, once the user had replied to it and gone on talking.
            if let shown = answers.first(where: { $0.answer == current }), let replied = shown.repliedAt ?? shown.beingAnswered, replied <= asked { setCurrent(answer, &out) }
        }
        followTalk(now, &out)
    }

    // MARK: Lines to send

    /// What an answer gets beside the memory: everything said since, and around two minutes before it for context. Without a memory, the last 12 minutes.
    private var recentLines: Span {
        guard hasMemory else { return latestLines(from: 0, to: lines.count, Self.recentLength) }
        let start = startSinceMemory
        let context = latestLines(from: 0, to: start, 2_000)
        // More than that is only there when updates have failed for long, or after a long time without Proactive mode.
        return latestLines(from: start - context.count, to: lines.count, 2 * Self.recentLength)
    }

    private var startSinceMemory: Int { lines.firstIndex { !$0.inMemory } ?? lines.count }

    /// The newest of these lines that fit in `most` characters, and at least one.
    private func latestLines(from start: Int, to end: Int, _ most: Int) -> Span {
        let count = fitting((start..<end).reversed(), most)
        return Span(from: end - count, count: count)
    }

    /// How many of these lines, from the first on, fit in `most` characters. At least one.
    private func fitting(_ places: some Sequence<Int>, _ most: Int) -> Int {
        var characters = 0, count = 0
        for place in places {
            characters += lines[place].characters
            if characters > most, count > 0 { break }
            count += 1
        }
        return count
    }
}
