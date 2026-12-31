import BaruchCore
import BaruchNotes
import Foundation
import Observation

/// Whoever turns a line of a call into another language.
protocol Translating: Sendable {
    func availability(from: Locale.Language, to: Locale.Language) async -> TranslationAvailability
    func translate(_ text: String, from: Locale.Language, to: Locale.Language) async throws -> String
}

enum TranslationAvailability: Sendable, CaseIterable { case installed, needsDownload, unsupported }

/// Translates what is said in a call to the language the user reads in, one text at a time. What can't be translated is left as it was said.
/// What comes next, and when to ask whether a language can be translated, is decided in `TranslationQueue`, which runs in Blood. Here are the
/// texts, the requests and the time.
@MainActor @Observable
final class LineTranslator {
    struct Result: Equatable { let text: String, at: Date }

    /// Nil while nothing is translated.
    private(set) var into: CallLanguage?
    private(set) var lines: [UUID: Result] = [:]
    /// By the original.
    private(set) var questions: [String: String] = [:]
    /// Whether each language heard can be translated to `into`. Missing until it was needed.
    private var availability: [(language: CallLanguage, status: TranslationAvailability)] = []

    @ObservationIgnored private var queue = TranslationQueue()
    @ObservationIgnored private var hasLinesLeft = false
    /// Lines and questions by the number the queue knows them by.
    @ObservationIgnored private var numbers: [UUID: Int] = [:]
    @ObservationIgnored private var texts: [Int: (id: UUID, text: String)] = [:]
    @ObservationIgnored private var asked: [(text: String, language: CallLanguage?)] = []
    /// Translations on their way. Whatever comes for one that isn't here any more is dropped.
    @ObservationIgnored private var requests: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var brought: String?
    @ObservationIgnored private var timer: (at: Int, task: Task<Void, Never>)?
    /// Who waits for the end of a recheck.
    @ObservationIgnored private var waiting: [(check: Int, end: CheckedContinuation<Void, Never>)] = []
    @ObservationIgnored private let translator: any Translating
    /// For one text. The longest took 5 seconds, the first of a session. Shorter in tests.
    @ObservationIgnored var patience = Duration.seconds(20)
    @ObservationIgnored var clock = FlowClock.real
    /// For tests, as in `CallLookups`.
    @ObservationIgnored var trapsCore = false

    init(_ translator: any Translating) { self.translator = translator }

    /// Forgets everything, and translates to `language` from now on, or not at all.
    func start(into language: CallLanguage?) {
        tell(.start(into: language))
        into = language
        (lines, questions) = ([:], [:])
        (numbers, texts, asked) = ([:], [:], [])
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
        let number = numbers.count + 1
        numbers[id] = number
        texts[number] = (id, text)
        tell(.line(number, language, isEarlier: isEarlier))
    }

    /// The words of a line changed. If it still waits, the new ones are translated, and what is translated stays.
    func rewrite(_ id: UUID, to text: String) {
        if let number = numbers[id], texts[number] != nil { texts[number]?.text = text }
    }

    /// The line is gone from the call.
    func drop(_ ids: Set<UUID>) {
        tell(.gone(ids.compactMap { numbers[$0] }.sorted()))
        for id in ids { lines[id] = nil }
    }

    /// The questions on screen, the most pressing first. Those from before that still wait are no longer needed.
    func setQuestions(_ texts: [String]) {
        guard into != nil else { return }
        tell(.questions(texts.map { text in
            let place = asked.firstIndex { $0.text == text } ?? asked.endIndex
            if place == asked.endIndex { asked.append((text, Self.language(of: text))) }
            return .init(id: place, language: asked[place].language)
        }))
    }

    /// Whether text in this language gets a translation, as far as is known.
    func translates(_ language: CallLanguage) -> Bool {
        into != nil && language != into && availability.contains { $0.language == language && $0.status != .unsupported }
    }

    /// Nothing that was tried can be translated.
    var isUnsupported: Bool { !availability.isEmpty && availability.allSatisfy { $0.status == .unsupported } }

    /// Languages the user has to download before the rest can be translated.
    var neededDownload: (from: String, to: String)? {
        guard let into, let from = availability.first(where: { $0.status == .needsDownload })?.language else { return nil }
        return (from.forTranslation.minimalIdentifier, into.forTranslation.minimalIdentifier)
    }

    /// The languages may be there now.
    func downloaded() { recheck() }

    /// Asks again about what couldn't be translated: another translator may be there now, or the one that was may be gone.
    @discardableResult
    func recheck() -> Task<Void, Never> {
        tell(.recheck)
        let check = queue.checks.last!.id
        return Task { [weak self] in
            await withCheckedContinuation { end in
                guard let self, self.queue.checks.contains(where: { $0.id == check }) else { return end.resume() }
                self.waiting.append((check, end))
            }
        }
    }

    /// Waits until every line is done, at most this long. Returns at once while a download is needed.
    func finish(within limit: Duration) async {
        let end = clock.now() + limit
        while hasLinesLeft {
            guard clock.now() < end else { return }
            do { try await clock.sleep(.milliseconds(50)) } catch { return }
        }
    }

    // MARK: The queue

    private func tell(_ event: TranslationQueue.Event) {
        let next = queue.step(event, patience: patience.inMilliseconds, now: clock.now().inMilliseconds, traps: trapsCore)
        hasLinesLeft = next.hasLinesLeft
        wake(at: next.wakeAt)
        let known = queue.known.compactMap { known in known.availability.map { (language: known.language, status: $0) } }
        if !known.elementsEqual(availability, by: ==) { availability = known }
        for action in next.actions { perform(action) }
        waiting.removeAll { one in
            guard !queue.checks.contains(where: { $0.id == one.check }) else { return false }
            one.end.resume()
            return true
        }
    }

    private func perform(_ action: TranslationQueue.Action) {
        switch action {
        case .takeTurn: Task { [weak self] in self?.tell(.turn) }
        case .askAbout(let request, let language):
            guard let into = queue.into else { return }
            Task { [weak self, translator] in
                let found = await translator.availability(from: language.forTranslation, to: into.forTranslation)
                self?.tell(.answered(request: request, found))
            }
        case .translate(let request, let target, let language):
            guard let into = queue.into, let text = text(of: target) else { return }
            requests[request] = Task { [weak self, translator] in
                let translation = try? await translator.translate(text, from: language.forTranslation, to: into.forTranslation)
                guard let self, requests.removeValue(forKey: request) != nil else { return }
                brought = translation
                tell(.translated(request: request, hasText: translation?.isEmpty == false))
                brought = nil
            }
        case .cancel(let request): requests.removeValue(forKey: request)?.cancel()
        case .show(let target, _):
            guard let brought else { return }
            switch target {
            case .line(let number): if let line = texts.removeValue(forKey: number) { lines[line.id] = Result(text: brought, at: Date()) }
            case .question(let place): questions[asked[place].text] = brought
            }
        }
    }

    private func text(of target: TranslationQueue.Target) -> String? {
        switch target {
        case .line(let number): texts[number]?.text
        case .question(let place): asked.indices.contains(place) ? asked[place].text : nil
        }
    }

    private func wake(at time: Int?) {
        if let timer, timer.at == time { return }
        timer?.task.cancel()
        timer = time.map { time in
            (time, Task { [weak self, clock] in
                try? await clock.sleep(.milliseconds(time) - clock.now())
                guard !Task.isCancelled, let self else { return }
                timer = nil
                tell(.tick)
            })
        }
    }
}

extension CallLanguage {
    var forTranslation: Locale.Language {
        let locale = (NotesLanguage(rawValue: rawValue) ?? .english).locale
        return Locale.Language(identifier: locale.language.minimalIdentifier)
    }
}

extension CallNotes {
    /// Those on screen: the one asked last, what the user could ask, and then earlier ones.
    var questionsOnScreen: [String] {
        let asked = Array(answers.compactMap(\.question).reversed())
        return asked.prefix(1) + notes.followUps + asked.dropFirst()
    }
}
