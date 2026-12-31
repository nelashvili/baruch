import Foundation
import Observation

/// Notes and answers for one call. Feed it finished transcript lines; show its properties.
@MainActor @Observable
public final class CallNotes {
    public struct Configuration: Sendable {
        /// What the notes are written in.
        public var language: NotesLanguage
        /// What the call is in, for everything the user may say aloud. Nil when it is the language of the notes.
        public var spokenLanguage: NotesLanguage?
        /// Anything the user wants Claude to know before the call.
        public var background: String
        /// Helps tell questions for the user from questions for someone else on the call.
        public var userName: String
        /// Names of the other people on the call, if known. Helps with spelling and with who does what.
        public var participants: [String]
        public var interval: Duration
        /// The least time between updates of the hints for a big question.
        public var hintInterval = Duration.seconds(7)
        public var answersAutomatically: Bool
        /// Keeps a `claude` started for the next answer, for a live call where half a second matters.
        public var keepsClaudeReady: Bool
        /// Questions asked longer ago get no answer, because the talk has moved on. Nil answers them all.
        public var answersWithin: TimeInterval?
        /// Only the microphone is heard: everyone but the user is "Them", with a name, which is `TranscriptLine.someone` for
        /// a voice that may be the user's.
        public var microphoneOnly: Bool
        /// Where Baruch may look things up beside the call, as far as the assistant can.
        public var lookups: Set<LookupKind> = []
        /// What the user gave for this call. Can be changed during it.
        public var files: [CallFile] = []
        /// Earlier calls, newest first, for a call that continues one. The first `EarlierCall.most` are used, and only with `.accounts`.
        /// Asked for each time, so one that is deleted during the call is gone.
        public var earlierCalls: @MainActor @Sendable () -> [EarlierCall] = { [] }
        /// Made before the call, so that nothing waits for it. Without one the call makes its own.
        public var questions: QuestionFinder?

        public init(language: NotesLanguage, background: String = "", userName: String = "",
                    participants: [String] = [], interval: Duration = .seconds(120), answersAutomatically: Bool = true, keepsClaudeReady: Bool = false,
                    answersWithin: TimeInterval? = nil, microphoneOnly: Bool = false) {
            self.microphoneOnly = microphoneOnly
            self.answersWithin = answersWithin
            self.language = language
            self.background = background
            self.userName = userName
            self.participants = participants
            self.interval = interval
            self.answersAutomatically = answersAutomatically
            self.keepsClaudeReady = keepsClaudeReady
        }
    }

    public private(set) var notes = LiveNotes()
    public private(set) var isUpdatingNotes = false
    /// Why the last notes update failed. Cleared by the next one that works, which also covers the missed text.
    public private(set) var notesError: ClaudeError?
    /// Newest last.
    public private(set) var answers: [Answer] = []
    /// The answer that helps now: the newest, or the hints for a big question once a side question is dealt with.
    public private(set) var currentAnswerID: Answer.ID?
    public private(set) var usage = ClaudeUsage()
    /// Time between notes updates. Can be changed during the call.
    public var interval: Duration { didSet { tell(.interval(interval.milliseconds)) } }
    public var answersAutomatically: Bool {
        didSet {
            tell(.automatic(answersAutomatically))
            guard answersAutomatically != oldValue else { return }
            if !answersAutomatically { assistant.letGo(of: .answer) } else if configuration.keepsClaudeReady, !isOver { prepareAnswer() }
        }
    }
    /// Only what the user asks for: no live notes, lookups or topic checks by themselves. Can be changed during the call. What
    /// is on screen stays, and once it is off again the notes catch up, while lookups go by what is said from then on.
    /// Apart from `answersAutomatically`, because Android turns only that one off.
    public var isQuiet = false {
        didSet {
            guard isQuiet != oldValue else { return }
            lookups.isQuiet = isQuiet
            tell(.quiet(isQuiet))
        }
    }

    /// What happens behind the answers, for benchmarks and debugging. It changes nothing.
    public enum Trace: Sendable {
        /// Claude was asked for an answer. A detected question asked again (because it went on) keeps its id.
        case asked(Answer.ID, question: String?, detected: Bool)
        /// Claude decided a detected question needs no answer, so nothing shows.
        case skipped(Answer.ID, question: String?)
    }
    public var trace: (@MainActor (Trace) -> Void)?
    /// What is looked up beside the call. Answers use what was found; the notes don't, because nobody said it.
    public let lookups: CallLookups

    /// For tests.
    package var earlierCalls: [EarlierCall] { configuration.earlierCalls() }
    /// For tests: whether there are hints to keep up with the talk, and whether an update of them has begun.
    var isFollowingHints: Bool { flow.hints != .none }
    var isUpdatingHints: Bool { flow.hints == .updating }
    /// For tests: the core failed, and Swift goes on.
    var isInSwift: Bool { flow.isInSwift }
    /// For tests: also for an answer that isn't on screen yet.
    var isAnswering: Bool { !asking.isEmpty }

    /// Everything else that asks the AI during this call should go through it too, so that a pause covers it all.
    package let assistant: PausingAssistant
    /// The AI is left alone for now, except for what the user asks for. The lines wait, and the notes catch up.
    public private(set) var pause: AssistantPause?
    private var configuration: Configuration
    private let questions: QuestionFinder
    /// Kept separate from `configuration.background` so private pre-call briefing facts never enter web-search query builders.
    private var briefing = ""
    /// What the notes are written in. It may differ from what is spoken, and can change during the call.
    public var language: NotesLanguage {
        get { configuration.language }
        set {
            if newValue != language { assistant.letGo(of: .translation) }
            configuration.language = newValue
        }
    }
    /// What answers, hints and questions to ask are written in, since the user says them aloud.
    public var spokenLanguage: NotesLanguage {
        get { configuration.spokenLanguage ?? configuration.language }
        set {
            let changed = newValue != spokenLanguage
            configuration.spokenLanguage = newValue
            if changed {
                assistant.letGo(of: .translation)
                tell(.otherLanguage)
            }
        }
    }
    /// What is decided, as numbers. What they stand for is below.
    @ObservationIgnored private let flow: KeptNotesFlow
    /// In the order they were said, as `flow` has them.
    private var lines: [TranscriptLine] = []

    /// The language of these words, for looking for questions in them and answering in kind. The other side may have
    /// spoken another one since.
    private func spoken(in text: String) -> NotesLanguage {
        if text.contains(/[א-ת]/) { return .hebrew }
        return spokenLanguage == .hebrew && text.contains(/[A-Za-z]/) ? .english : spokenLanguage
    }

    /// Says who said which lines, as Baruch works it out during the call.
    public func name(_ names: [UUID: String]) {
        for i in lines.indices {
            let name = names[lines[i].id]
            if lines[i].name != name { lines[i].name = name }
            if configuration.microphoneOnly { lines[i].speaker = name == nil ? .me : .them }
        }
    }

    /// The user named someone: the notes so far say so too, and those being written now.
    public func rename(_ renaming: Renaming) {
        notes = notes.renamed(renaming)
        memory = memory.renamed(renaming)
        guard isUpdatingNotes else { return }
        renamings.append(renaming)
        tell(.renamed(renamings.count - 1))
    }

    private var memory = CallMemory()
    private var slide: Slide?
    private var slideTexts: [String] = []
    private var isOver = false

    // What the numbers of `flow` stand for. By request it is only there while the request is.
    /// By the number of the line: the order in which they came.
    @ObservationIgnored private var heard: [TranscriptLine] = []
    @ObservationIgnored private var renamings: [Renaming] = []
    /// What the user asked, by its number.
    @ObservationIgnored private var asked: [String] = []
    @ObservationIgnored private var answerIDs: [Int: Answer.ID] = [:]
    @ObservationIgnored private var slideNumber: Int?
    @ObservationIgnored private var slidesSeen = 0
    @ObservationIgnored private var sentSlide: (number: Int, slide: Slide)?
    @ObservationIgnored private var runs: [Int: Task<Void, Never>] = [:]
    /// Answers as they were asked for, by request.
    @ObservationIgnored private var asking: [Int: Answer] = [:]
    @ObservationIgnored private var written: [Int: String] = [:]
    @ObservationIgnored private var updates: [Int: (memoryIsFull: Bool, reply: NotesUpdate?)] = [:]
    @ObservationIgnored private var errors: [Int: any Error] = [:]
    @ObservationIgnored private var finalRequest: AssistantRequest?
    @ObservationIgnored private var summary: CallSummary?
    @ObservationIgnored private var waitingForFinal: [UUID: CheckedContinuation<CallSummary, any Error>] = [:]
    @ObservationIgnored private var waitingForUpdate: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private let began = ContinuousClock.now
    /// Tests that are about how soon something was said stop it. On a busy Mac, more than those 15 seconds can pass between two of their lines.
    @ObservationIgnored var clock: @MainActor () -> ContinuousClock.Instant = { .now }
    @ObservationIgnored private var waking: (at: Int, task: Task<Void, Never>)?

    public convenience init(assistant: any Assistant, configuration: Configuration) { self.init(assistant: assistant, configuration: configuration, core: KeptNotesFlow.core) }

    /// Tests give it a core that fails.
    init(assistant: any Assistant, configuration: Configuration, core: @escaping KeptNotesFlow.Make) {
        let changed = Changed()
        let assistant = PausingAssistant(assistant) { Task { @MainActor in changed.tell() } }
        self.assistant = assistant
        self.configuration = configuration
        questions = configuration.questions ?? QuestionFinder()
        interval = configuration.interval
        answersAutomatically = configuration.answersAutomatically
        flow = KeptNotesFlow(.init(interval: configuration.interval.milliseconds, hintInterval: configuration.hintInterval.milliseconds, answersWithin: configuration.answersWithin,
                               isAutomatic: configuration.answersAutomatically, keepsReady: configuration.keepsClaudeReady), make: core)
        lookups = CallLookups(assistant: assistant, allowed: configuration.lookups, questions: questions)
        lookups.keepsReady = configuration.keepsClaudeReady
        lookups.files = CallFiles(files: configuration.files)
        lookups.earlierCalls = configuration.earlierCalls
        lookups.conversation = { [weak self] in
            guard let self else { return nil }
            var start = lines.endIndex, characters = 0
            while start > 0, characters < 4_000 {
                start -= 1
                characters += lines[start].text.count
            }
            return .init(language: self.configuration.language, background: self.configuration.background, userName: self.configuration.userName,
                         briefing: self.briefing, participants: self.configuration.participants, recent: Array(lines[start...]), microphoneOnly: self.configuration.microphoneOnly)
        }
        lookups.onUsage = { [weak self] in self?.usage += $0 }
        changed.tell = { [weak self] in
            guard let self else { return }
            pause = self.assistant.pause
        }
    }
    @MainActor private final class Changed {
        var tell: () -> Void = {}
        nonisolated init() {}
    }

    /// Starts the notes timer.
    public func start() { tell(.start) }

    /// Adds a finished line. Lines may arrive slightly out of order. A line that may be the user's own gets no answer by
    /// itself, and doesn't count as a reply either.
    public func add(_ line: TranscriptLine, mayBeUser: Bool = false) {
        guard !isOver, !line.text.isEmpty else { return }
        let index = lines.lastIndex { $0.time <= line.time }.map { $0 + 1 } ?? 0
        lines.insert(line, at: index)
        heard.append(line)
        let voice: NotesFlow.Voice = switch line.speaker {
        case .me: line.name == nil ? .user : .room
        case .them: mayBeUser ? .unsure : .them
        }
        // Looking for a question takes a moment, so only where it can matter.
        let asks = voice == .them && answersAutomatically && !isLate(line) && !assistant.isPaused(.answer) && question(in: line.asHeard) != nil
        tell(.heard(.init(line: heard.count - 1, voice: voice, time: line.time.timeIntervalSinceReferenceDate, characters: line.text.count,
                          pieces: line.text.split(separator: " ").count, words: line.wordCount, asks: asks, isWhole: line.text.last.map(".?!".contains) ?? true)))
        lookups.heard(line, language: spoken(in: line.asHeard), userName: configuration.userName, isLate: isLate(line))
    }

    /// The AI found tech words in a line that is here already. What is asked from now on has them.
    package func rewrite(_ id: TranscriptLine.ID, to text: String) {
        for i in lines.indices where lines[i].id == id { lines[i].rewrite(text) }
        for i in heard.indices where heard[i].id == id { heard[i].rewrite(text) }
        lookups.rewrite(id, to: text)
    }

    private func question(in text: String) -> String? { questions.question(in: text, language: spoken(in: text), userName: configuration.userName) }

    /// The talk has moved on since.
    private func isLate(_ line: TranscriptLine) -> Bool {
        configuration.answersWithin.map { Date().timeIntervalSince(line.time) > $0 } ?? false
    }

    /// Files that answers and lookups may use, from now on. One that is taken away takes with it what was found in it.
    public var files: [CallFile] {
        get { lookups.files.files }
        set { if newValue != files { lookups.files = CallFiles(files: newValue) } }
    }

    /// Once the call is over: the text of the files goes, and what was found in them stays.
    public func letGoOfFiles() { lookups.letGoOfFiles() }

    /// What the files say about a question, found here so that the answer needn't wait. Little enough not to slow it down.
    private func fileText(for question: String?) -> [CallFiles.Excerpt] {
        guard !lookups.files.isEmpty else { return [] }
        let talk = question ?? lines.suffix(4).map(\.text).joined(separator: " ")
        return lookups.files.excerpts(for: talk, length: CallFiles.answerLength, fills: false)
    }

    /// What was found, for the answers.
    private var found: [Lookup.Fact] { Array(lookups.shown.flatMap(\.facts).suffix(12)) }

    /// Call when the shared screen changes, and with nil when sharing ends.
    public func show(_ slide: Slide?) {
        guard !isOver, slide != self.slide else { return }
        self.slide = slide
        if slide == nil { slideNumber = nil } else if let sentSlide, sentSlide.slide == slide { slideNumber = sentSlide.number } else {
            slidesSeen += 1
            slideNumber = slidesSeen
        }
        tell(.slide(slideNumber))
        if let text = slide?.text, !text.isEmpty, !slideTexts.contains(text) { slideTexts.append(text) }
    }

    /// Adds what was looked up before the call to the background, for the answers and notes from now on.
    public func addBriefing(_ briefing: String) {
        self.briefing = Self.join(self.briefing, briefing)
    }

    /// Two pieces of background as one, without gaps for an empty one.
    static func join(_ background: String, _ more: String) -> String {
        [background, more].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// What Claude is told before the call: what the user wrote, and the briefing once it is added.
    public var background: String { Briefing.merge(briefing, into: configuration.background) }

    /// Answers right away: the given question, or whatever is open in the conversation.
    public func answerNow(_ question: String? = nil) {
        guard !isOver else { return }
        if let question { asked.append(question) }
        tell(.ask(question: question == nil ? nil : asked.count - 1))
    }

    /// Updates the notes without waiting for the timer. Does nothing if nobody spoke or an update is running, nor when it
    /// comes `byItself` in a quiet call or during a pause.
    public func updateNotes(byItself: Bool = false) async {
        guard !isUpdatingNotes else { return }
        tell(.update(byItself: byItself))
        if isUpdatingNotes { await withCheckedContinuation { waitingForUpdate.append($0) } }
    }

    /// How long to wait before the final notes are tried once more by themselves.
    @ObservationIgnored package var finalNotesWait = Duration.seconds(5)

    /// Ends live work and writes the final notes. One that takes too long or doesn't get through is tried once more. If it
    /// throws, call it again to retry. Whoever asks while they are being written gets the same ones.
    public func finish() async throws -> CallSummary {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiting in
                if Task.isCancelled {
                    cancel()
                    return waiting.resume(throwing: CancellationError())
                }
                waitingForFinal[id] = waiting
                if waitingForFinal.count == 1 { tell(.finish(retryAfter: finalNotesWait.milliseconds)) }
            }
        } onCancel: {
            Task { @MainActor in
                guard let waiting = waitingForFinal.removeValue(forKey: id) else { return }
                if waitingForFinal.isEmpty {
                    tell(.leaveFinal)
                    finalRequest = nil
                }
                waiting.resume(throwing: CancellationError())
            }
        }
    }

    /// Whether the final notes would cover all these lines. If not, they have to be written from the saved call.
    package func covers(_ ids: some Sequence<UUID>) -> Bool { !flow.hasLostLines && Set(ids).isSubset(of: lines.map(\.id)) }

    /// Once the call is over and its last line is in: no more live notes, hints or lookups. An answer on its way still comes, until `finish`.
    public func end() { tell(.ended) }

    /// Stops all live work without writing final notes.
    public func cancel() { tell(.stop) }

    // MARK: What the flow says

    private var now: NotesFlow.Moment {
        .init(ms: (clock() - began).milliseconds, date: Date().timeIntervalSinceReferenceDate, notesPaused: assistant.isPaused(.notes),
              answersPaused: assistant.isPaused(.answer), hintsPaused: assistant.isPaused(.hints))
    }

    private func tell(_ event: NotesFlow.Event) {
        let now = now, hadHints = flow.hints != .none
        for action in flow.step(event, at: now) { perform(action, now) }
        if hadHints, flow.hints == .none { assistant.letGo(of: .hints) }
        wake()
    }

    /// Comes back when something is due.
    private func wake() {
        guard flow.wakeAt != waking?.at else { return }
        waking?.task.cancel()
        waking = flow.wakeAt.map { at in
            let wait = began + .milliseconds(at) - clock()
            return (at, Task { [weak self] in
                guard (try? await Task.sleep(for: max(wait, .milliseconds(1)))) != nil, let self else { return }
                waking = nil
                tell(.tick)
            })
        }
    }

    private func perform(_ action: NotesFlow.Action, _ now: NotesFlow.Moment) {
        switch action {
        case .askNotes(let request, let byHand, let context, let new, let slide, let seconds):
            askNotes(request, byHand: byHand, context: context, new: new, withSlide: slide != nil, seconds: seconds)
        case .askAnswer(let request, let answer, let detected, let question, let recent): askAnswer(request, answer, detected: detected, question, recent, now)
        case .askHints(let request, let answer, let recent): askHints(request, answer, recent)
        case .askFinal(let request, let seconds): askFinal(request, seconds: seconds)
        case .cancel(let request):
            runs[request]?.cancel()
            forget(request)
        case .getReady(let answers, let hints):
            if answers { prepareAnswer() }
            if hints { assistant.prepare(.init(instructions: Prompts.hintsInstructions(spokenLanguage, microphoneOnly: configuration.microphoneOnly), prompt: "", job: .hints)) }
        case .add(let answer, let question):
            let entry = Answer(question: question.map { asked[$0] })
            answerIDs[answer] = entry.id
            answers.append(entry)
        case .show(let shown): show(shown)
        case .remove(let answer): answers.removeAll { $0.id == answerIDs[answer] }
        case .stepBack(let answer):
            if let index = index(of: answer) { answers[index].repliedAt = Date(timeIntervalSinceReferenceDate: now.date) }
        case .setHints(let answer, let request):
            if let index = index(of: answer), let text = written[request] { answers[index].text = text }
        case .current(let answer): currentAnswerID = answer.flatMap { answerIDs[$0] }
        case .skipped(_, let request): if let asking = asking[request] { trace?(.skipped(asking.id, question: asking.question)) }
        case .takeNotes(let request, let renamed): takeNotes(request, renamed.map { renamings[$0] })
        case .notesFailed(let request): notesError = errors[request].map(ClaudeError.init)
        case .updateEnded:
            isUpdatingNotes = false
            for waiting in waitingForUpdate { waiting.resume() }
            waitingForUpdate = []
        case .nothingSaid where !lines.isEmpty: endFinal(.failure(ClaudeError.wrongFormat))  // Notes of nothing aren't those of this call.
        case .finalDone, .nothingSaid: endFinal(.success(summary ?? CallSummary()))
        case .finalFailed(let request): endFinal(.failure(errors[request] ?? ClaudeError.wrongFormat))
        case .over:
            isOver = true
            lookups.stop()
            assistant.stopWaiting()
        }
    }

    private func prepareAnswer() {
        assistant.prepare(.init(instructions: Prompts.answerInstructions(spokenLanguage, microphoneOnly: configuration.microphoneOnly), prompt: "", job: .answer))
    }

    private func index(of answer: Int) -> Int? { answers.firstIndex { $0.id == answerIDs[answer] } }
    private func lines(_ span: NotesFlow.Span) -> ArraySlice<TranscriptLine> { lines.dropFirst(span.from).prefix(span.count) }

    // MARK: Requests

    /// `work` gets the reply and tells `flow`. After a `cancel` nothing of the request is told any more, even if it came.
    private func start(_ number: Int, _ request: AssistantRequest, onText: ((String) -> Void)? = nil, onReply: @escaping (AssistantReply) throws -> Void) {
        runs[number] = Task {
            do {
                var reply: AssistantReply?
                for try await part in assistant.stream(request) {
                    guard runs[number] != nil else { return }
                    switch part {
                    case .text(let text): onText?(text)
                    case .reply(let whole): reply = whole
                    }
                    if reply != nil, onText == nil { break }
                }
                // Without any text an answer is as good as skipped.
                if reply == nil, onText == nil { throw CancellationError() }
                guard runs[number] != nil else { return }
                usage += reply?.usage ?? ClaudeUsage()
                try onReply(reply ?? AssistantReply(text: "", usage: ClaudeUsage()))
            } catch {
                guard runs[number] != nil else { return }
                errors[number] = error
                tell(.failed(request: number, error is AssistantPaused ? .paused : error is CancellationError || !ClaudeError(error).mayPass ? .lasting : .mayPass))
            }
            forget(number)
        }
    }

    private func forget(_ request: Int) {
        (runs[request], asking[request], written[request], updates[request], errors[request]) = (nil, nil, nil, nil, nil)
    }

    private func askNotes(_ number: Int, byHand: Bool, context: NotesFlow.Span, new: [NotesFlow.Span], withSlide: Bool, seconds: Int) {
        isUpdatingNotes = true
        let slide = withSlide ? slide : nil
        sentSlide = slide.flatMap { slide in slideNumber.map { ($0, slide) } }
        var request = AssistantRequest(
            instructions: Prompts.notesInstructions(configuration.language, spoken: spokenLanguage, microphoneOnly: configuration.microphoneOnly),
            prompt: Prompts.notesPrompt(background: background, userName: configuration.userName, participants: configuration.participants, previous: notes, memory: memory,
                                        context: Array(lines(context)), new: new.flatMap { lines($0) }, slide: slide),
            jpeg: slide?.jpeg, jsonSchema: Prompts.notesSchema, timeout: .seconds(seconds), job: .notes)
        request.isByHand = byHand
        updates[number] = (memory.isFull, nil)
        start(number, request) { [self] reply in
            let update = try decode(NotesUpdate.self, from: reply), isWhole = updates[number]?.memoryIsFull ?? false
            updates[number] = (isWhole, update)
            tell(.notesCame(request: number, memory: update.memory.map { facts in
                var after = memory
                after.update(with: facts, isWhole: isWhole)
                return !after.isEmpty
            }))
        }
    }

    private func takeNotes(_ request: Int, _ renamed: [Renaming]) {
        guard let (memoryIsFull, reply) = updates[request], let reply else { return }
        var updated = reply.notes
        updated.decisions = updated.decisions.cleaned()
        updated.followUps = Array(updated.followUps.cleaned().prefix(3))
        notes = renamed.reduce(updated) { $0.renamed($1) }
        if let facts = reply.memory { memory.update(with: facts.map { fact in renamed.reduce(fact) { $1.applied(to: $0) } }, isWhole: memoryIsFull) }
        notesError = nil
    }

    private func askFinal(_ number: Int, seconds: Int) {
        // The second try is the same as the first.
        var request = finalRequest ?? AssistantRequest(
            instructions: Prompts.summaryInstructions(configuration.language, microphoneOnly: configuration.microphoneOnly),
            prompt: Prompts.summaryPrompt(background: background, userName: configuration.userName, participants: configuration.participants, transcript: lines, slides: slideTexts),
            jsonSchema: Prompts.summarySchema, effort: .high, timeout: .seconds(seconds), job: .finalNotes)
        request.isByHand = true
        finalRequest = request
        start(number, request) { [self] reply in
            summary = cleaned(try decode(CallSummary.self, from: reply))
            tell(.finalCame(request: number))
        }
    }

    private func endFinal(_ result: Result<CallSummary, any Error>) {
        let waiting = waitingForFinal.values
        (waitingForFinal, finalRequest, summary) = ([:], nil, nil)
        for one in waiting { one.resume(with: result) }
    }

    private func cleaned(_ summary: CallSummary) -> CallSummary {
        var summary = summary
        summary.title = summary.title?.cleaned()
        summary.decisions = summary.decisions.cleaned()
        // Only what is really in the transcript, and never a whole sentence: this repairs words, it doesn't rewrite.
        summary.corrections = summary.corrections?.filter { fix in
            !fix.meant.isEmpty && fix.heard != fix.meant && fix.heard.split(separator: " ").count <= 4
                && lines.contains { Correction.isHeard(fix.heard, in: $0.text) }
        }
        summary.actionItems = summary.actionItems.compactMap { item in
            guard let task = item.task.cleaned() else { return nil }
            return ActionItem(task: task, owner: item.owner?.cleaned(), due: item.due?.cleaned())
        }
        return summary
    }

    private func askAnswer(_ number: Int, _ answer: Int, detected: Bool, _ question: NotesFlow.Question, _ recent: NotesFlow.Span, _ now: NotesFlow.Moment) {
        var language: NotesLanguage?
        let words: String?
        switch question {
        case .none: words = nil
        case .given(let number): words = asked[number]
        case .heard(let numbers):
            let said = numbers.map { heard[$0].text }.joined(separator: " ")
            // In a Hebrew question the only Hebrew words may be those that are in Latin letters now.
            let spoken = spoken(in: numbers.map { heard[$0].asHeard }.joined(separator: " "))
            language = spoken
            words = questions.question(in: said, language: spoken, userName: configuration.userName) ?? said
        }
        var entry = Answer(question: words)
        if let id = answerIDs[answer] { entry.id = id } else { answerIDs[answer] = entry.id }
        entry.askedAt = Date(timeIntervalSinceReferenceDate: now.date)
        (asking[number], written[number]) = (entry, "")
        var request = AssistantRequest(
            instructions: Prompts.answerInstructions(language ?? spoken(in: words ?? ""), microphoneOnly: configuration.microphoneOnly),
            prompt: Prompts.answerPrompt(background: background, notes: notes, memory: memory, recent: Array(lines(recent)), slide: slide, question: words, userName: configuration.userName,
                                         participants: configuration.participants, detected: detected, found: found, files: fileText(for: words)),
            jpeg: slide?.jpeg, timeout: .seconds(40), job: .answer)
        request.isByHand = !detected
        trace?(.asked(entry.id, question: words, detected: detected))
        start(number, request) { [self] text in
            written[number, default: ""] += text
            // Only a detected one can turn out to be no question.
            tell(.wrote(request: number, text: detected ? text : ""))
        } onReply: { [self] in tellReply($0, to: number) }
    }

    private func tellReply(_ reply: AssistantReply, to number: Int) {
        let text = reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
        written[number] = text
        tell(.replied(request: number, text: text))
    }

    private func show(_ shown: NotesFlow.Shown) {
        guard var entry = asking[shown.request] else { return }
        entry.text = written[shown.request] ?? ""
        entry.askedAt = Date(timeIntervalSinceReferenceDate: shown.askedAt)
        (entry.firstWordAfter, entry.finishedAfter) = (shown.firstWordAfter, shown.finishedAfter)
        entry.state = switch shown.state {
        case .writing: .writing
        case .done: .done
        case .failed: .failed(errors[shown.request].map(ClaudeError.init) ?? .wrongFormat)
        }
        if let index = index(of: shown.answer) {
            entry.repliedAt = answers[index].repliedAt
            answers[index] = entry
        } else { answers.append(entry) }
    }

    private func askHints(_ number: Int, _ answer: Int, _ recent: NotesFlow.Span) {
        guard let index = index(of: answer) else { return }
        let answer = answers[index]
        start(number, AssistantRequest(
            instructions: Prompts.hintsInstructions(spoken(in: answer.question ?? ""), microphoneOnly: configuration.microphoneOnly),
            prompt: Prompts.hintsPrompt(background: background, notes: notes, memory: memory, recent: Array(lines(recent)), slide: slide, question: answer.question, userName: configuration.userName,
                                        participants: configuration.participants, hints: answer.text, found: found, files: fileText(for: answer.question)),
            jpeg: slide?.jpeg, timeout: .seconds(40), job: .hints)) { [self] in tellReply($0, to: number) }
    }

    private func decode<T: Decodable>(_ type: T.Type, from reply: AssistantReply) throws -> T {
        guard let json = reply.json, let value = try? JSONDecoder().decode(type, from: json) else { throw ClaudeError.wrongFormat }
        return value
    }
}

private extension Duration {
    /// At least one: nothing may be due again at once.
    var milliseconds: Int { Int(max(1, min(components.seconds, 1_000_000_000) * 1000 + components.attoseconds / 1_000_000_000_000_000)) }
}

private extension ClaudeError {
    init(_ error: any Error) { self = error as? ClaudeError ?? .failed(error.localizedDescription) }
}

extension String {
    /// One line without stray spaces, or nil if nothing is left.
    func cleaned() -> String? {
        let text = split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.isEmpty ? nil : text
    }
}

private extension LiveNotes {
    func renamed(_ renaming: Renaming) -> LiveNotes {
        var notes = self
        notes.summary = renaming.applied(to: summary)
        notes.decisions = decisions.map(renaming.applied)
        notes.followUps = followUps.map(renaming.applied)
        return notes
    }
}

extension [String] {
    func cleaned() -> [String] { compactMap { $0.cleaned() } }
}
