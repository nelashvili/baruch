import BaruchCore
import Foundation
import NaturalLanguage
import Synchronization
import Translation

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

extension LineTranslator {
    /// Only English and Hebrew are told apart in a call, so a question is in one of those.
    static func language(of text: String) -> CallLanguage? {
        let candidates: [NLLanguage: CallLanguage] = [.english: .english, .hebrew: .hebrew]
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = Array(candidates.keys)
        recognizer.processString(text)
        return recognizer.dominantLanguage.flatMap { candidates[$0] }
    }
}
