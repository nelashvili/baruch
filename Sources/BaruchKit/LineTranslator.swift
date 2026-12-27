import BaruchCore
import BaruchNotes
import BaruchUI
import Foundation
import NaturalLanguage
import Observation
import Synchronization
import Translation

/// Whoever turns a line of a call into another language.
protocol Translating: Sendable {
    func availability(from: Locale.Language, to: Locale.Language) async -> TranslationAvailability
    func translate(_ text: String, from: Locale.Language, to: Locale.Language) async throws -> String
}

enum TranslationAvailability: Sendable { case installed, needsDownload, unsupported }

/// Apple's translator, on this Mac. Nothing leaves it.
actor AppleTranslator: Translating {
    struct Pair: Hashable { let from, to: Locale.Language }
    /// What a session does with a text.
    typealias Work = @Sendable (String) async throws -> String
    /// Kept, because the first text of a session takes seconds longer than the rest.
    private var sessions: [Pair: Session] = [:]
    private final class Session: Sendable {
        let work: Work
        /// It failed or was given up on. It may be the session that is broken, so the next text gets a new one.
        let isSpent = Mutex(false)
        init(_ work: @escaping Work) { self.work = work }
    }
    private let newSession: @Sendable (Pair) -> Work

    /// Tests give sessions of their own.
    init(newSession: @escaping @Sendable (Pair) -> Work = AppleTranslator.newSession) { self.newSession = newSession }

    // The engine is always named. By default macOS goes by the SDK an app says it was built with, which for Baruch means the
    // older engine, without Hebrew. Before macOS 26.4 there is no choice.
    private static func languages() -> LanguageAvailability {
        if #available(macOS 26.4, *) { LanguageAvailability(preferredStrategy: .highFidelity) } else { LanguageAvailability() }
    }

    @Sendable private static func newSession(_ pair: Pair) -> Work {
        // Apple doesn't say whether a session can be shared. `LineTranslator` gives it one text at a time.
        nonisolated(unsafe) let session = if #available(macOS 26.4, *) {
            TranslationSession(installedSource: pair.from, target: pair.to, preferredStrategy: .highFidelity)
        } else {
            TranslationSession(installedSource: pair.from, target: pair.to)
        }
        return { try await session.translate($0).targetText }
    }

    func availability(from: Locale.Language, to: Locale.Language) async -> TranslationAvailability {
        switch await Self.languages().status(from: from, to: to) {
        case .installed: .installed
        case .supported: .needsDownload
        case .unsupported: .unsupported
        @unknown default: .unsupported
        }
    }

    func translate(_ text: String, from: Locale.Language, to: Locale.Language) async throws -> String {
        let pair = Pair(from: from, to: to)
        let session = sessions[pair].flatMap { $0.isSpent.withLock { $0 } ? nil : $0 } ?? Session(newSession(pair))
        sessions[pair] = session
        // One that hangs may never throw, so it is given up as soon as nobody waits for it.
        return try await withTaskCancellationHandler {
            do { return try await session.work(text) } catch {
                session.isSpent.withLock { $0 = true }
                throw error
            }
        } onCancel: { session.isSpent.withLock { $0 = true } }
    }
}

/// Translates what is said in a call to the language the user reads in, one text at a time: questions first, since they are
/// on screen now, then new lines in order, then lines from before the user asked for a translation and those that waited for
/// a download, newest first. What can't be translated is left as it was said.
@MainActor @Observable
final class LineTranslator {
    struct Result: Equatable { let text: String, at: Date }

    private struct Job {
        enum Target: Hashable { case line(UUID), question(String) }
        let target: Target
        let text: String
        let language: CallLanguage
        /// A line that new ones go ahead of.
        var isEarlier = false
    }

    /// Nil while nothing is translated.
    private(set) var into: CallLanguage?
    private(set) var lines: [UUID: Result] = [:]
    /// By the original.
    private(set) var questions: [String: String] = [:]
    /// Whether each language heard can be translated to `into`. Missing until it was needed.
    private var availability: [CallLanguage: TranslationAvailability] = [:]

    @ObservationIgnored private var newQuestions: [Job] = []
    @ObservationIgnored private var newLines: [Job] = []
    @ObservationIgnored private var earlierLines: [Job] = []
    /// The one being translated. Nil once its line is gone.
    @ObservationIgnored private var current: Job.Target?
    @ObservationIgnored private var questionsOnScreen: Set<String> = []
    /// How often each failed though it could be translated. After the second time the original stays.
    @ObservationIgnored private var failures: [Job.Target: Int] = [:]
    /// Counts the times availability was asked for, and which of them each language's answer is from. 0 is none yet.
    @ObservationIgnored private var asks = 0
    @ObservationIgnored private var answered: [CallLanguage: Int] = [:]
    @ObservationIgnored private var worker: Task<Void, Never>?
    /// Changes with every new start, so what comes late for the last one is thrown away.
    @ObservationIgnored private var run = 0
    @ObservationIgnored private let translator: any Translating
    /// For one text. The longest took 5 seconds, the first of a session. Shorter in tests.
    @ObservationIgnored var patience = Duration.seconds(20)

    init(_ translator: any Translating) { self.translator = translator }

    /// Forgets everything, and translates to `language` from now on, or not at all.
    func start(into language: CallLanguage?) {
        run += 1
        worker?.cancel()
        worker = nil
        into = language
        (lines, questions, availability) = ([:], [:], [:])
        (newQuestions, newLines, earlierLines, current) = ([], [], [], nil)
        (questionsOnScreen, failures, answered) = ([], [:], [:])
    }

    /// Translates nothing more. What is translated can still be read.
    func stop() {
        let done = (lines, questions)
        start(into: nil)
        (lines, questions) = done
    }

    /// Takes a finished line. `isEarlier` is for one said before the translation began: give those oldest first.
    func add(_ id: UUID, _ text: String, in language: CallLanguage, isEarlier: Bool = false) {
        guard let into, language != into else { return }
        let job = Job(target: .line(id), text: text, language: language, isEarlier: isEarlier)
        if isEarlier { earlierLines.append(job) } else { newLines.append(job) }
        if let known = availability[language], known != .installed { recheck() } else { work() }
    }

    /// The line is gone from the call.
    func drop(_ ids: Set<UUID>) {
        func isGone(_ job: Job) -> Bool { if case .line(let id) = job.target { ids.contains(id) } else { false } }
        newLines.removeAll(where: isGone)
        earlierLines.removeAll(where: isGone)
        for id in ids { lines[id] = nil }
        if case .line(let id) = current, ids.contains(id) { current = nil }
    }

    /// The questions on screen, the most pressing first. Those from before that still wait are no longer needed.
    func setQuestions(_ texts: [String]) {
        // For a reader of another language, one in that language would be taken for English or Hebrew.
        guard let into, [.english, .hebrew].contains(into) else { return }
        questionsOnScreen = Set(texts)
        newQuestions = texts.filter { questions[$0] == nil && failures[.question($0), default: 0] < 2 && current != .question($0) }.compactMap { text in
            let language = Self.language(of: text)
            return language == nil || language == into ? nil : Job(target: .question(text), text: text, language: language!)
        }
        work()
    }

    /// Whether text in this language gets a translation, as far as is known.
    func translates(_ language: CallLanguage) -> Bool {
        into != nil && language != into && (availability[language].map { $0 != .unsupported } ?? false)
    }

    /// Nothing that was tried can be translated.
    var isUnsupported: Bool { !availability.isEmpty && availability.values.allSatisfy { $0 == .unsupported } }

    /// Languages the user has to download before the rest can be translated.
    var neededDownload: (from: String, to: String)? {
        guard let into, let from = availability.first(where: { $0.value == .needsDownload })?.key else { return nil }
        return (from.forTranslation.minimalIdentifier, into.forTranslation.minimalIdentifier)
    }

    /// The languages may be there now.
    func downloaded() { recheck() }

    /// Asks again about what couldn't be translated: another translator may be there now, or the one that was may be gone.
    /// The old answers hold until then, so the tab doesn't come and go.
    @discardableResult
    func recheck() -> Task<Void, Never> {
        let (run, languages) = (run, Array(answered.keys))  // Also those whose first answer is still to come.
        return Task { [weak self] in
            for language in languages { await self?.ask(about: language, in: run) }
            if self?.run == run { self?.work() }
        }
    }

    /// Whether a language can be translated now. Of answers that overlap, the one asked for last counts.
    private func ask(about language: CallLanguage, in run: Int) async {
        guard run == self.run, let into else { return }
        asks += 1
        let ask = asks
        if answered[language] == nil { answered[language] = 0 }
        let found = await translator.availability(from: language.forTranslation, to: into.forTranslation)
        guard run == self.run, ask > answered[language, default: 0] else { return }
        answered[language] = ask
        if found == .installed, let before = availability[language], before != .installed {
            // What is said next must not wait behind all that waited.
            for var job in newLines where job.language == language {
                job.isEarlier = true
                earlierLines.append(job)
            }
            newLines.removeAll { $0.language == language }
        }
        availability[language] = found
    }

    /// Waits until every line is done, at most this long. Returns at once while a download is needed.
    func finish(within limit: Duration) async {
        let end = ContinuousClock.now + limit
        func isLine(_ target: Job.Target?) -> Bool { if case .line = target { true } else { false } }
        while isLine(current) || (newLines + earlierLines).contains(where: { canTry($0) }) {
            guard ContinuousClock.now < end else { return }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
    }

    /// Only English and Hebrew are told apart in a call, so a question is in one of those.
    static func language(of text: String) -> CallLanguage? {
        let candidates: [NLLanguage: CallLanguage] = [.english: .english, .hebrew: .hebrew]
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = Array(candidates.keys)
        recognizer.processString(text)
        return recognizer.dominantLanguage.flatMap { candidates[$0] }
    }

    // MARK: The queue

    private func canTry(_ job: Job) -> Bool { availability[job.language] == nil || availability[job.language] == .installed }

    private func next() -> Job? {
        if let i = newQuestions.firstIndex(where: canTry) { return newQuestions.remove(at: i) }
        if let i = newLines.firstIndex(where: canTry) { return newLines.remove(at: i) }
        return earlierLines.lastIndex(where: canTry).map { earlierLines.remove(at: $0) }
    }

    private func work() {
        guard worker == nil, into != nil else { return }
        let run = run
        worker = Task { [weak self] in while await self?.step(of: run) == true {} }
    }

    /// Nil when it failed or took too long: one that never comes back must not hold up the rest of the call.
    private func translate(_ text: String, from: Locale.Language, to: Locale.Language) async -> String? {
        let (results, result) = AsyncStream.makeStream(of: String?.self)
        let work = Task { [translator] in result.yield(try? await translator.translate(text, from: from, to: to)) }
        let limit = Task { [patience] in
            try await Task.sleep(for: patience)
            result.yield(nil)
        }
        defer { work.cancel(); limit.cancel() }
        for await first in results { return first }
        return nil
    }

    /// Does one job. False when there is none left to do.
    private func step(of run: Int) async -> Bool {
        guard run == self.run, let into else { return false }
        guard let job = next() else {
            worker = nil
            return false
        }
        current = job.target
        if availability[job.language] == nil {
            await ask(about: job.language, in: run)
            guard run == self.run else { return false }
        }
        var translation: String?
        if availability[job.language] == .installed {
            let text = await translate(job.text, from: job.language.forTranslation, to: into.forTranslation)
            guard run == self.run else { return false }
            translation = text.flatMap { $0.isEmpty ? nil : $0 }
            if translation == nil {  // Whoever could translate it may be gone.
                await ask(about: job.language, in: run)
                guard run == self.run else { return false }
            }
        }
        guard current == job.target else { return true }  // The line is gone.
        current = nil
        guard let translation else {
            putBack(job)
            return true
        }
        switch job.target {
        case .line(let id): lines[id] = Result(text: translation, at: Date())
        case .question(let text): questions[text] = translation
        }
        return true
    }

    /// One that nobody can translate now waits in its place, for a download or another translator. One that failed all the same
    /// gets a second try, a line after the new ones.
    private func putBack(_ job: Job) {
        var job = job
        let hasFailed = availability[job.language] == .installed
        if hasFailed {
            failures[job.target, default: 0] += 1
            guard failures[job.target] == 1 else { return }
            job.isEarlier = true
        }
        switch job.target {
        case .question(let text):
            if questionsOnScreen.contains(text) { newQuestions.insert(job, at: hasFailed ? newQuestions.endIndex : 0) }
        case .line: if job.isEarlier { earlierLines.append(job) } else { newLines.insert(job, at: 0) }
        }
    }
}

extension CallLanguage {
    var forTranslation: Locale.Language {
        let locale = (NotesLanguage(rawValue: rawValue) ?? .english).locale
        return Locale.Language(identifier: locale.language.minimalIdentifier)
    }
}
