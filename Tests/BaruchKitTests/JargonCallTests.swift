import BaruchBlood
@testable import BaruchCore
@testable import BaruchNotes
import Foundation
import Synchronization
import Testing
@testable import BaruchKit

/// Tech words in whole calls: by their sound at once, and by the AI a little later. phone_jargon_tests.blood has the same for the phone.
@MainActor @Suite(.enabled(if: usesBlood))
final class JargonCallTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "baruch-jargon-\(UUID().uuidString)")
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Answers what is asked about tech words with `reply` once `isHeld` is over, and everything else with nothing much.
    private final class AI: Assistant {
        let asked = Mutex<[AssistantRequest]>([]), isHeld = Mutex(false), fails = Mutex(false)
        let reply: String, translatesLines: Bool
        init(_ reply: String = JargonCallTests.cache, translatesLines: Bool = true) { (self.reply, self.translatesLines) = (reply, translatesLines) }

        var jargon: [AssistantRequest] { asked.withLock { $0.filter { $0.job == .jargon } } }
        func account() async throws -> ClaudeAccount { ClaudeAccount(isLoggedIn: true, email: nil, organization: nil, plan: nil) }
        func prepare(_ request: AssistantRequest) {}
        func stopWaiting() {}
        var canLookUp: Bool { false }
        func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { throw ClaudeError.notInstalled }
        func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
            asked.withLock { $0.append(request) }
            return ScriptedAssistant { [self] request in
                if request.job == .jargon {
                    while isHeld.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(5)) }
                    if fails.withLock({ $0 }) { throw ClaudeError.usageLimit(resetsAt: nil) }
                }
                let text = request.job == .jargon ? reply : request.jsonSchema == nil ? "[skip]" : #"{"title":"A call","summary":"Talk.","decisions":[],"followUps":[],"actionItems":[]}"#
                return AsyncThrowingStream { $0.yield(text); $0.finish() }
            }.stream(request)
        }
    }

    nonisolated private static let cache = #"[{"line":2,"heard":"הכשל","meant":"ה-cache"}]"#
    private static let lines = ["אז אתמול עשינו דיפלוי", "ובסוף הכשל נפל לנו", "אז ניקינו אותו", "ועכשיו הכל עובד"]

    private func make(_ ai: AI, isPrivate: Bool = false, isQuiet: Bool = false) async -> (CallSession, CallLibrary) {
        let library = CallLibrary(store: FolderStore(folder: folder.appending(path: UUID().uuidString), trash: { try FileManager.default.removeItem(at: $0) })) { ai }
        let session = CallSession(library: library, translator: FakeTranslator())
        (session.languageChoice, session.startsPrivate, session.answersAutomatically) = (.hebrew, isPrivate, !isQuiet)
        session.beginCall()
        if !isPrivate { #expect(await eventually { session.notes != nil }) }
        return (session, library)
    }
    private func say(_ text: String, _ language: CallLanguage = .hebrew, _ speaker: Speaker = .them, isFinal: Bool = true, in session: CallSession) {
        session.apply(TranscriptUpdate(text: text, isFinal: isFinal, began: Date(), language: language), from: speaker)
    }
    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<400 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return false
    }

    @Test func aFinishedHebrewLineHasItsTechWordsEverywhere() async throws {
        let ai = AI("[]"), (session, library) = await make(ai)
        say("אז אתמול עשינו דיפלוי", isFinal: false, in: session)
        #expect(session.transcript.map(\.text) == ["אז אתמול עשינו דיפלוי"])  // The words may still change.
        say("אז אתמול עשינו דיפלוי לסטייג'ינג", in: session)
        say("We said דיפלוי", .english, in: session)
        let texts = ["אז אתמול עשינו deploy ל-staging", "We said דיפלוי"]
        #expect(session.transcript.map(\.text) == texts && session.lines.map(\.heard) == ["אז אתמול עשינו דיפלוי לסטייג'ינג", nil])
        session.save()
        #expect(library.call(session.callID)?.transcript.map(\.text) == texts)
        await session.notes?.updateNotes()
        #expect(ai.asked.withLock { $0.contains { $0.job == .notes && $0.prompt.contains(texts[0]) } })
        await session.stop()
    }

    @Test func anEchoIsToldByWhatWasHeard() async throws {
        let (session, _) = await make(AI("[]"))
        // The microphone's copy may have been taken for English.
        say("אז אתמול עשינו דיפלוי לסטייג'ינג", .english, .me, in: session)
        say("אז אתמול עשינו דיפלוי לסטייג'ינג", in: session)
        #expect(session.lines.map(\.speaker) == [.them])
        await session.stop()
    }

    @Test func theAIPutsRightWhatItWasAskedAbout() async throws {
        let ai = AI(), (session, library) = await make(ai)
        for text in Self.lines { say(text, in: session) }
        #expect(await eventually { session.transcript[1].text == "ובסוף ה-cache נפל לנו" })
        #expect(session.lines[1].heard == Self.lines[1])
        let request = try #require(ai.jargon.first)
        #expect(ai.jargon.count == 1 && request.isSmall && !request.isByHand)
        if case .none = request.tools {} else { Issue.record("It has tools") }
        #expect(request.prompt.contains("<new>\n1. אז אתמול עשינו deploy\n2. ובסוף הכשל נפל לנו\n3. "))
        await session.notes?.updateNotes()
        #expect(ai.asked.withLock { $0.contains { $0.job == .notes && $0.prompt.contains("ובסוף ה-cache נפל לנו") } })
        for text in Self.lines { say(text, in: session) }
        #expect(await eventually { ai.jargon.count == 2 })
        #expect(ai.jargon[1].prompt.contains("ובסוף ה-cache נפל לנו\nאז ניקינו אותו"))
        await session.stop()
        #expect(library.call(session.callID)?.transcript[1].text == "ובסוף ה-cache נפל לנו")
    }

    @Test(arguments: [#"[{"line":2,"heard":"הכשל","meant":"ה-database"}]"#, #"[{"line":2,"heard":"הכשל","meant":"Dana said that all is well"}]"#, "I can't do that.", ""])
    func aBadReplyChangesNothing(reply: String) async throws {
        let ai = AI(reply), (session, library) = await make(ai)
        for text in Self.lines { say(text, in: session) }
        #expect(await eventually { ai.jargon.count == 1 })
        await session.stop()
        #expect(library.call(session.callID)?.transcript[1].text == Self.lines[1] && ai.jargon.count == 1)
    }

    @Test func theEndOfTheCallWaitsForTheLastOnes() async throws {
        let ai = AI(), (session, library) = await make(ai)
        for text in Self.lines.prefix(2) { say(text, in: session) }
        #expect(ai.jargon.isEmpty)
        await session.stop()
        #expect(ai.jargon.count == 1 && library.call(session.callID)?.transcript[1].text == "ובסוף ה-cache נפל לנו")
        #expect(ai.asked.withLock { $0.last { $0.job == .finalNotes }?.prompt.contains("ה-cache") } == true)
    }

    @Test func whatComesTooLateIsDropped() async throws {
        let ai = AI(), (session, library) = await make(ai)
        ai.isHeld.withLock { $0 = true }
        session.translationPatience = .milliseconds(100)
        for text in Self.lines { say(text, in: session) }
        #expect(await eventually { ai.jargon.count == 1 })
        await session.stop()
        ai.isHeld.withLock { $0 = false }
        try await Task.sleep(for: .milliseconds(200))
        #expect(session.transcript[1].text == Self.lines[1] && library.call(session.callID)?.transcript[1].text == Self.lines[1])
    }

    @Test func nobodyIsAskedInAPrivateCall() async throws {
        let ai = AI(), (session, library) = await make(ai, isPrivate: true)
        for _ in 0..<4 { for text in Self.lines { say(text, in: session) } }
        try await Task.sleep(for: .milliseconds(2500))  // Also not by the timer.
        await session.stop()
        #expect(ai.asked.withLock { $0.isEmpty })
        #expect(library.call(session.callID)?.transcript.first?.text == "אז אתמול עשינו deploy")
    }

    @Test func nothingComesOfAReplyOnceTheCallIsPrivate() async throws {
        let ai = AI(), (session, _) = await make(ai)
        ai.isHeld.withLock { $0 = true }
        for text in Self.lines { say(text, in: session) }
        #expect(await eventually { ai.jargon.count == 1 })
        session.makePrivate()
        ai.isHeld.withLock { $0 = false }
        for text in Self.lines { say(text, in: session) }
        try await Task.sleep(for: .milliseconds(200))
        await session.stop()
        #expect(ai.jargon.count == 1 && !session.transcript.contains { $0.text.contains("cache") })
    }

    @Test func turningProactiveModeOffCallsItOff() async throws {
        let ai = AI(), (session, _) = await make(ai)
        ai.isHeld.withLock { $0 = true }
        for text in Self.lines { say(text, in: session) }
        #expect(await eventually { ai.jargon.count == 1 })
        session.answersAutomatically = false
        ai.isHeld.withLock { $0 = false }
        try await Task.sleep(for: .milliseconds(200))
        await session.stop()
        #expect(session.transcript[1].text == Self.lines[1])
    }

    /// Quiet, one that isn't asked for single lines, English, and an AI at its limit.
    @Test(arguments: ["quiet", "other", "english", "limit"]) func nobodyIsAsked(why: String) async throws {
        let ai = AI(translatesLines: why != "other"), (session, _) = await make(ai, isQuiet: why == "quiet")
        ai.fails.withLock { $0 = true }
        for text in Self.lines { say(why == "english" ? "We talk." : text, why == "english" ? .english : .hebrew, in: session) }
        if why == "limit" {
            #expect(await eventually { session.notes?.pause != nil })
            for _ in 0..<3 { for text in Self.lines { say(text, in: session) } }
        }
        await session.stop()
        #expect(ai.jargon.count == (why == "limit" ? 1 : 0))
    }
}
