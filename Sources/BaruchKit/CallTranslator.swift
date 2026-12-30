import BaruchCore
import BaruchNotes
import Foundation
import os
import Synchronization

/// Asks the user's AI where it translates and the user lets it, because it gets idioms and jargon right far more often. macOS
/// translates otherwise, and whenever the AI fails.
final class CallTranslator: Translating {
    private struct State {
        var assistant: (any Assistant)?
        var isAllowed = true
        var rests = TranslationRests()

        func active(at now: Int) -> (any Assistant)? {
            guard isAllowed, rests.until.map({ $0 < now }) ?? true, let assistant else { return nil }
            return (assistant as? PausingAssistant)?.isPaused(.translation) == true ? nil : assistant
        }
    }

    private let state = Mutex(State())
    private let macOS: any Translating
    /// How long the AI is left alone after it failed twice in a row.
    private let pause: Duration
    private let clock: FlowClock
    private var now: Int { clock.now().inMilliseconds }

    /// The phone, where nobody else translates Hebrew, gives one that can't translate and a short pause.
    init(macOS: any Translating, pause: Duration = .seconds(120), clock: FlowClock = .real) { (self.macOS, self.pause, self.clock) = (macOS, pause, clock) }

    /// The AI of the call going on. Nil once it is over.
    func use(_ assistant: (any Assistant)?) {
        state.withLock { $0 = State(assistant: assistant?.translatesLines == true ? assistant : nil, isAllowed: $0.isAllowed) }
    }

    /// Why the AI didn't translate some lines, since this was last asked.
    func takeFailures() -> [any Error] { failed.withLock { let all = $0; $0 = []; return all } }
    private let failed = Mutex<[any Error]>([])

    func allow(_ isAllowed: Bool) { state.withLock { $0.isAllowed = isAllowed } }

    private var active: (any Assistant)? { state.withLock { $0.active(at: now) } }

    func availability(from: Locale.Language, to: Locale.Language) async -> TranslationAvailability {
        guard let assistant = active, let pair = Self.names(from, to) else { return await macOS.availability(from: from, to: to) }
        assistant.prepareToTranslate(from: pair.from, to: pair.to)
        return .installed
    }

    func translate(_ text: String, from: Locale.Language, to: Locale.Language) async throws -> String {
        if let assistant = active, let pair = Self.names(from, to) {
            do {
                let translation = try await assistant.translate(text, from: pair.from, to: pair.to)
                state.withLock { $0.rests.failures = 0 }
                active?.prepareToTranslate(from: pair.from, to: pair.to)  // Not once the call is over: nobody would stop it.
                return translation
            } catch {
                try Task.checkCancellation()
                if error is AssistantPaused { return try await macOS.translate(text, from: from, to: to) }
                failed.withLock { if $0.count < 10 { $0.append(error) } }
                rest(after: error)
            }
        }
        return try await macOS.translate(text, from: from, to: to)
    }

    private func rest(after error: any Error) {
        let problem: TranslationRests.Problem = switch error as? ClaudeError {
        case .usageLimit: .usageLimit
        case .notLoggedIn, .keyRefused: .notLoggedIn
        case .notInstalled: .notInstalled
        case .unavailable: .unavailable
        default: .other
        }
        let now = now
        let rests = state.withLock {
            let before = $0.rests.until
            $0.rests.failed(problem, pause: pause.inMilliseconds, now: now)
            return $0.rests.until != before
        }
        Logger.kit("translation").notice("The AI didn't translate a line, so macOS does\(rests ? ", and the next ones for a while" : "", privacy: .public)")
    }

    private static func names(_ from: Locale.Language, _ to: Locale.Language) -> (from: NotesLanguage, to: NotesLanguage)? {
        func name(_ language: Locale.Language) -> NotesLanguage? {
            CallLanguage.allCases.first { $0.forTranslation == language }.flatMap { NotesLanguage(rawValue: $0.rawValue) }
        }
        guard let from = name(from), let to = name(to) else { return nil }
        return (from, to)
    }
}
