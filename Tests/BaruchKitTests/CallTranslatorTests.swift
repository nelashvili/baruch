import BaruchCore
@testable import BaruchNotes
import Foundation
import Synchronization
import Testing
@testable import BaruchKit

/// Answers every request with one text, or fails.
private final class FakeAssistant: Assistant {
    let asked = Mutex(0), prepared = Mutex(0)
    let failure: Mutex<ClaudeError?>
    let translatesLines: Bool

    init(failing failure: ClaudeError? = nil, translatesLines: Bool = true) {
        self.failure = Mutex(failure)
        self.translatesLines = translatesLines
    }

    func account() async throws -> ClaudeAccount { throw ClaudeError.notInstalled }
    func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
        asked.withLock { $0 += 1 }
        let failure = failure.withLock { $0 }
        return AsyncThrowingStream {
            if let failure { return $0.finish(throwing: failure) }
            $0.yield(.reply(AssistantReply(text: "from the AI", usage: ClaudeUsage())))
            $0.finish()
        }
    }
    func prepare(_ request: AssistantRequest) { prepared.withLock { $0 += 1 } }
    func stopWaiting() {}
    var canLookUp: Bool { false }
    func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { throw ClaudeError.notInstalled }
    var count: Int { asked.withLock { $0 } }
}

/// Fails until the languages are there, as macOS does.
private final class LacksLanguages: Translating {
    let isThere = Mutex(false)
    func availability(from: Locale.Language, to: Locale.Language) async -> TranslationAvailability { isThere.withLock { $0 } ? .installed : .needsDownload }
    func translate(_ text: String, from: Locale.Language, to: Locale.Language) async throws -> String {
        guard isThere.withLock({ $0 }) else { throw CocoaError(.featureUnsupported) }
        return "macOS: \(text)"
    }
}

@MainActor
struct CallTranslatorTests {
    private let english = Locale.Language(identifier: "en"), hebrew = Locale.Language(identifier: "he")
    private func translate(_ translator: CallTranslator, _ text: String = "Hi") async throws -> String {
        try await translator.translate(text, from: english, to: hebrew)
    }

    @Test func theAITranslatesWhenItCanAndMay() async throws {
        let ai = FakeAssistant(), translator = CallTranslator(macOS: FakeTranslator())
        #expect(try await translate(translator) == "he: Hi")
        translator.use(ai)
        #expect(try await translate(translator) == "from the AI")
        translator.allow(false)
        #expect(try await translate(translator) == "he: Hi")
        translator.allow(true)
        translator.use(FakeAssistant(translatesLines: false))
        #expect(try await translate(translator) == "he: Hi")
        translator.use(nil)
        #expect(try await translate(translator) == "he: Hi")
        #expect(ai.count == 1)
    }

    @Test func aLineTheAIFailedOnIsTranslatedByMacOS() async throws {
        let ai = FakeAssistant(failing: .timedOut), translator = CallTranslator(macOS: FakeTranslator())
        translator.use(ai)
        #expect(try await translate(translator) == "he: Hi")
        ai.failure.withLock { $0 = nil }
        #expect(try await translate(translator) == "from the AI")  // Once can happen.
        ai.failure.withLock { $0 = .timedOut }
        for _ in 0..<4 { #expect(try await translate(translator) == "he: Hi") }
        #expect(ai.count == 4)  // After twice in a row it is left alone.
    }

    @Test(arguments: [(nil, 120), (20, 20)]) func afterItsRestTheAIIsAskedAgain(pause: Int?, seconds: Int) async throws {
        let ai = FakeAssistant(failing: .timedOut), time = TestClock()
        let translator = pause.map { CallTranslator(macOS: FakeTranslator(), pause: .seconds($0), clock: time.clock) } ?? CallTranslator(macOS: FakeTranslator(), clock: time.clock)
        translator.use(ai)
        for _ in 0..<2 { _ = try await translate(translator) }
        time.advance(by: .seconds(seconds))
        _ = try await translate(translator)
        #expect(ai.count == 2)
        time.advance(by: .milliseconds(1))
        _ = try await translate(translator)
        #expect(ai.count == 3)
        // It failed again, so it rests again at once.
        ai.failure.withLock { $0 = nil }
        #expect(try await translate(translator) == "he: Hi")
        time.advance(by: .seconds(seconds) + .milliseconds(1))
        #expect(try await translate(translator) == "from the AI")
        #expect(try await translate(translator) == "from the AI")
    }

    @Test func atALimitItRestsTenMinutes() async throws {
        let ai = FakeAssistant(failing: .usageLimit(resetsAt: nil)), time = TestClock(), translator = CallTranslator(macOS: FakeTranslator(), pause: .seconds(20), clock: time.clock)
        translator.use(ai)
        _ = try await translate(translator)
        time.advance(by: .seconds(600))
        _ = try await translate(translator)
        #expect(ai.count == 1)
        time.advance(by: .milliseconds(1))
        _ = try await translate(translator)
        #expect(ai.count == 2)
    }

    @Test func atTheUsageLimitTheAIIsLeftAloneAtOnce() async throws {
        let ai = FakeAssistant(failing: .usageLimit(resetsAt: nil)), translator = CallTranslator(macOS: FakeTranslator())
        translator.use(ai)
        for _ in 0..<3 { #expect(try await translate(translator) == "he: Hi") }
        #expect(ai.count == 1)
        translator.use(ai)  // The next call tries again.
        _ = try await translate(translator)
        #expect(ai.count == 2)
    }

    @Test func translationWaitsWithEverythingElse() async throws {
        let ai = FakeAssistant(failing: .usageLimit(resetsAt: Date() + 3600)), shared = PausingAssistant(ai), translator = CallTranslator(macOS: FakeTranslator())
        translator.use(shared)
        _ = try? await shared.run(.init(instructions: "", prompt: "", job: .answer))
        #expect(try await translate(translator) == "he: Hi")
        #expect(ai.count == 1 && translator.takeFailures().isEmpty)
    }

    /// The small model translates, so a limit of the big one leaves it alone.
    @Test func translationGoesOnWithoutTheBigModel() async throws {
        let ai = TwoModels(), shared = PausingAssistant(ai), translator = CallTranslator(macOS: FakeTranslator())
        translator.use(shared)
        _ = try? await shared.run(.init(instructions: "", prompt: "", job: .answer))
        #expect(shared.isPaused(.answer))
        #expect(try await translate(translator) == "from the small one")
    }

    @Test func theAIMakesUpForALanguageThatMacOSLacks() async {
        let ai = FakeAssistant(), both = CallTranslator(macOS: FakeTranslator(.unsupported)), lines = LineTranslator(both), id = UUID()
        lines.start(into: .hebrew)
        lines.add(id, "We start on Monday.", in: .english)
        #expect(await eventually { lines.isUnsupported })
        both.use(ai)
        lines.recheck()
        #expect(await eventually { lines.lines[id]?.text == "from the AI" })
        #expect(lines.translates(.english))
    }

    /// The AI fails, and macOS has to download the languages before it can take over.
    @Test func whatTheAIFailedOnWaitsForTheDownload() async {
        let ai = FakeAssistant(failing: .timedOut), macOS = LacksLanguages(), both = CallTranslator(macOS: macOS)
        let lines = LineTranslator(both), id = UUID()
        both.use(ai)
        lines.start(into: .hebrew)
        lines.setQuestions(["Who signs off on this?"])
        lines.add(id, "We start on Monday.", in: .english)
        #expect(await eventually { lines.neededDownload != nil })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(ai.count == 2)  // The first may have been bad luck. No more than that.
        #expect(lines.lines.isEmpty && lines.questions.isEmpty)
        macOS.isThere.withLock { $0 = true }
        lines.downloaded()
        #expect(await eventually { lines.lines[id]?.text == "macOS: We start on Monday." })
        #expect(lines.questions == ["Who signs off on this?": "macOS: Who signs off on this?"])
        #expect(ai.count == 2)
    }

    @Test func nothingIsStartedForACallThatIsOver() async throws {
        let ai = FakeAssistant(), translator = CallTranslator(macOS: FakeTranslator())
        translator.use(ai)
        _ = try await translate(translator)
        let before = ai.prepared.withLock { $0 }
        #expect(before == 1)
        translator.use(nil)
        _ = await translator.availability(from: english, to: hebrew)
        _ = try await translate(translator)
        #expect(ai.prepared.withLock { $0 } == before)
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return false
    }
}

private struct TwoModels: Assistant {
    var translatesLines: Bool { true }
    func prepare(_ request: AssistantRequest) {}
    func stopWaiting() {}
    var canLookUp: Bool { false }
    func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { throw ClaudeError.notInstalled }
    func modelName(for request: AssistantRequest) -> String? { request.isSmall ? "claude-haiku-5-5" : "claude-opus-5-6" }
    func account() async throws -> ClaudeAccount { throw ClaudeError.notLoggedIn }
    func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
        AsyncThrowingStream { continuation in
            guard request.isSmall else {
                return continuation.finish(throwing: ClaudeError.usageLimit(resetsAt: Date() + 3600, .init(kind: .model, model: "Opus")))
            }
            continuation.yield(.reply(.init(text: "from the small one", usage: ClaudeUsage())))
            continuation.finish()
        }
    }
}
