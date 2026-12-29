@testable import BaruchCore
import BaruchNotes
@testable import BaruchUI
import Foundation
import Synchronization
import Testing
@testable import BaruchKit

/// What another app relies on: its own store, its own AI, and what it hears about a call. Nothing is recorded.
@MainActor
struct HostTests {
    private final class FakeStore: CallStore {
        struct Broken: LocalizedError { var errorDescription: String? { "the store is locked" } }
        let saved: Mutex<[UUID: SavedCall]>
        let isBroken = Mutex(false)
        let problem: String?

        init(_ calls: [SavedCall] = [], problem: String? = nil) {
            saved = Mutex(Dictionary(uniqueKeysWithValues: calls.map { ($0.id, $0) }))
            self.problem = problem
        }

        func load() async -> (calls: [SavedCall], problem: String?) { (saved.withLock { Array($0.values) }, problem) }
        func save(_ call: SavedCall) throws {
            if isBroken.withLock({ $0 }) { throw Broken() }
            saved.withLock { $0[call.id] = call }
        }
        func delete(_ id: UUID) throws {
            if isBroken.withLock({ $0 }) { throw Broken() }
            saved.withLock { $0[id] = nil }
        }
    }

    nonisolated private static let summary = #"{"title":"Beta","summary":"Beta went well.","decisions":["Ship it"],"followUps":[],"actionItems":[],"corrections":[]}"#

    private func call(_ title: String, at seconds: Double) -> SavedCall {
        SavedCall(id: UUID(), title: title, appName: "Zoom", began: Date(timeIntervalSince1970: seconds), duration: 60, isHebrew: false)
    }

    private func make(_ store: FakeStore, assistant: HostAssistant) -> AppModel {
        let library = CallLibrary(store: store) { assistant }
        return AppModel(session: CallSession(library: library), library: library)
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    private func say(_ text: String, _ speaker: Speaker, in session: CallSession) {
        session.apply(TranscriptUpdate(text: text, isFinal: true, began: Date(), language: .english), from: speaker)
    }

    @Test func aStoreGivesKeepsAndDeletesCalls() async {
        let old = call("Old", at: 1), new = call("New", at: 2)
        let store = FakeStore([old, new], problem: "One call is locked.")
        let library = CallLibrary(store: store) { throw ClaudeError.notInstalled }
        await library.load()
        #expect(library.calls == [new, old] && library.problem == "One call is locked.")
        library.rename(old.id, to: "Renamed")
        library.delete([new.id])
        #expect(store.saved.withLock { $0.values.map(\.title) } == ["Renamed"])
        #expect(library.problem == nil)
    }

    @Test func aStoreThatFailsLosesNothingInMemory() async {
        let kept = call("Kept", at: 1), store = FakeStore([kept]), library = CallLibrary(store: store) { throw ClaudeError.notInstalled }
        await library.load()
        store.isBroken.withLock { $0 = true }
        #expect(library.delete([kept.id]) == (kept: [kept.id], why: "the store is locked"))
        #expect(library.calls == [kept])
        let new = call("New", at: 2)
        library.save(new)
        #expect(library.calls == [new, kept] && library.problem?.contains("the store is locked") == true)
    }

    @Test func aCallWithTheHostsAIAndLateBackground() async throws {
        let prompts = Mutex<[String]>([])
        let assistant = HostAssistant { request in
            prompts.withLock { $0.append(request.prompt) }
            return AsyncThrowingStream {
                $0.yield(request.jsonSchema == nil ? "About 340 people." : "```json\n\(Self.summary)\n```")
                $0.finish()
            }
        }
        let store = FakeStore(), model = make(store, assistant: assistant), session = model.session
        var heard: [String] = []
        model.events.began = { _ in heard.append("began") }
        model.events.lineFinished = { _, line in heard.append("\(line.side == .me ? "Me" : "Them"): \(line.text)") }
        model.events.ended = { _ in heard.append("ended") }
        model.events.notesReady = { heard.append("notes: \($0.final?.summary ?? "")") }

        session.addBackground("Too early")
        #expect(session.background.isEmpty)
        session.background = "We sell boats"
        session.beginCall()
        let id = try #require(session.callID)
        session.addBackground("Rafi leads sales")  // Before the assistant is ready.
        #expect(await eventually { session.notes != nil })
        session.addBackground("The beta had 340 people")
        say("So how many people were in the beta?", .them, in: session)
        #expect(await eventually { model.liveCall?.answers.last?.state == .done })
        #expect(prompts.withLock { $0.last?.contains("Rafi leads sales\n\nThe beta had 340 people") } == true)
        #expect(session.briefing == nil)

        say("About 340 people joined it.", .me, in: session)
        #expect(session.transcript.map(\.text) == ["So how many people were in the beta?", "About 340 people joined it."])
        await model.stop()
        #expect(heard == ["began", "Them: So how many people were in the beta?", "Me: About 340 people joined it.", "ended", "notes: Beta went well."])
        let saved = store.saved.withLock { $0[id] }
        #expect(saved?.background == "We sell boats\n\nRafi leads sales\n\nThe beta had 340 people")
        #expect(saved?.final?.decisions == ["Ship it"])
    }

    /// Questions and notes in a language Baruch itself doesn't offer, and what a host hears when the notes can't be written.
    @Test func aCallInGermanWhoseNotesFail() async throws {
        let asked = Mutex<[String]>([])
        let assistant = HostAssistant { request in
            asked.withLock { $0.append(request.instructions) }
            return AsyncThrowingStream {
                if request.jsonSchema == nil { $0.yield("Etwa 340."); $0.finish() } else { $0.finish(throwing: ClaudeError.failed("Kein Netz.")) }
            }
        }
        let store = FakeStore(), model = make(store, assistant: assistant), session = model.session
        var heard: [String] = []
        model.events.ended = { _ in heard.append("ended") }
        model.events.notesFailed = { heard.append("\($1) \($0 == session.callID)") }
        session.languageChoice = .german
        session.language = .german
        session.beginCall()
        #expect(await eventually { session.notes != nil })
        say("Wie viele Leute waren in der Beta?", .them, in: session)
        #expect(await eventually { model.liveCall?.answers.last?.state == .done })
        #expect(model.isBusy)
        await model.stop()
        #expect(heard.first == "ended" && heard.count == 2 && heard.last?.contains("Kein Netz.") == true && heard.last?.hasSuffix("true") == true)
        #expect(!model.isBusy)
        #expect(asked.withLock { !$0.isEmpty && $0.allSatisfy { $0.contains("Write in German") } })
        #expect(store.saved.withLock { $0.values.first?.language } == .german)
    }

    /// An assistant of the app's own, seen from outside `BaruchNotes`: only what is public.
    private final class Looker: Assistant {
        let prompts = Mutex<[String]>([])
        var lookups: Set<LookupKind> { [.web] }
        var canLookUp: Bool { false }
        func account() async throws -> BaruchNotes.ClaudeAccount { try await HostAssistant { _ in AsyncThrowingStream { $0.finish() } }.account() }
        func prepare(_ request: AssistantRequest) {}
        func stopWaiting() {}
        func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { throw ClaudeError.notInstalled }
        func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
            prompts.withLock { $0.append(request.prompt) }
            let text = request.prompt.hasPrefix("<query>") ? "- Swift 6.4 [swift.org]"
                : request.instructions.contains("decide whether looking something up") ? #"{"kind":"web","query":"latest Swift release"}"#
                : request.jsonSchema == nil ? "Let me see." : HostTests.summary
            return HostAssistant { _ in AsyncThrowingStream { $0.yield(text); $0.finish() } }.stream(request)
        }
    }

    @Test func whatIsLookedUpIsShownAndSavedButNotInTheNotes() async throws {
        let assistant = Looker(), store = FakeStore(), library = CallLibrary(store: store) { assistant }
        let session = CallSession(library: library), model = AppModel(session: session, library: library)
        (session.looksThingsUp, session.searchesWeb) = (true, true)
        session.beginCall()
        let id = try #require(session.callID)
        #expect(await eventually { session.notes != nil })
        #expect(model.liveCall?.lookupPlaces == .init(web: true))
        say("What is the latest Swift release?", .them, in: session)
        #expect(await eventually { model.liveCall?.lookups.last?.state == .found })
        #expect(model.liveCall?.lookups.last?.facts == [.init(text: "Swift 6.4", source: "swift.org")])

        session.searchesWeb = false  // Nowhere left to look.
        model.liveActions.lookUp?()
        #expect(session.notes?.lookups.isLooking == false)
        session.searchesWeb = true

        await model.stop()
        let saved = try #require(store.saved.withLock { $0[id] })
        #expect(saved.lookups?.map(\.query) == ["latest Swift release"] && saved.lookups?.first?.isWeb == true)
        #expect(saved.final != nil && model.report(id)?.lookups.first?.facts.first?.source == "swift.org")
        #expect(assistant.prompts.withLock { $0.last?.contains("6.4") } == false)
        session.notes?.lookups.lookUpNow()
        #expect(session.notes?.lookups.isLooking == false)  // Over with the call.
    }

    @Test func whatIsSwitchedDuringACallIsForThatCallOnly() async {
        let model = make(FakeStore(), assistant: HostAssistant { _ in AsyncThrowingStream { $0.finish() } }), session = model.session
        let before = model.setup, keys = [CallSession.lookupsKey, CallSession.webKey, CallSession.proactiveKey]
        let stored = keys.map { HostSettings.defaults.object(forKey: $0) as? Bool }
        session.takesNotes = false
        session.beginCall()
        let usual = [session.looksThingsUp, session.searchesWeb, session.answersAutomatically]
        model.liveActions.setLooksThingsUp?(!usual[0])
        model.liveActions.setSearchesWeb?(!usual[1])
        model.liveActions.setSearchesWeb?(!usual[1])
        model.liveActions.answerAutomatically(!usual[2])
        #expect([session.looksThingsUp, session.searchesWeb, session.answersAutomatically] == usual.map { !$0 })
        #expect(model.setup == before && keys.map { HostSettings.defaults.object(forKey: $0) as? Bool } == stored)
        await model.stop()
        #expect([session.looksThingsUp, session.searchesWeb, session.answersAutomatically] == usual)
        model.liveActions.answerAutomatically(!usual[2])  // From a menu that was still open.
        #expect(session.answersAutomatically == usual[2])

        // In the settings it is for good, also when it was switched in the call before. No waiting here: other tests read these.
        session.beginCall()
        model.liveActions.answerAutomatically(!usual[2])
        model.setup.isProactive = !usual[2]
        #expect(HostSettings.defaults.object(forKey: CallSession.proactiveKey) as? Bool == !usual[2])
        for (key, value) in zip(keys, stored) { HostSettings.defaults.set(value, forKey: key) }
        await model.stop()
        #expect(session.answersAutomatically == !usual[2])
    }

    @Test(arguments: [true, false]) func withoutProactiveModeOnlyTheFinalNotesAreWritten(fromTheStart: Bool) async throws {
        let jobs = Mutex<[RequestJob]>([]), store = FakeStore()
        let model = make(store, assistant: HostAssistant { request in
            jobs.withLock { $0.append(request.job) }
            return AsyncThrowingStream { $0.yield(Self.summary); $0.finish() }
        }), session = model.session
        session.answersAutomatically = !fromTheStart
        session.beginCall()
        let id = try #require(session.callID)
        #expect(await eventually { session.notes != nil })
        if !fromTheStart { model.liveActions.answerAutomatically(false) }  // Goes back when the call ends.
        #expect(session.notes?.isQuiet == true && model.liveCall?.answersAutomatically == false)
        say("So how many people were in the beta?", .them, in: session)
        await session.notes?.updateNotes(byItself: true)
        await model.stop()
        #expect(session.answersAutomatically == !fromTheStart)
        #expect(store.saved.withLock { $0[id]?.final?.summary } == "Beta went well.")
        #expect(jobs.withLock { $0.filter { $0 != .names } } == [.finalNotes])
    }

    /// Its briefing never ends by itself.
    private final class SlowReader: Assistant {
        let briefings = Mutex((begun: 0, cancelled: 0))
        var lookups: Set<LookupKind> { [] }
        var canLookUp: Bool { true }
        func account() async throws -> BaruchNotes.ClaudeAccount { try await HostAssistant { _ in AsyncThrowingStream { $0.finish() } }.account() }
        func prepare(_ request: AssistantRequest) {}
        func stopWaiting() {}
        func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp {
            briefings.withLock { $0.begun += 1 }
            do { try await Task.sleep(for: .seconds(60)) } catch {
                briefings.withLock { $0.cancelled += 1 }
                throw error
            }
            throw ClaudeError.notInstalled
        }
        func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> { AsyncThrowingStream { $0.finish() } }
    }

    @Test(arguments: [true, false]) func aBriefingStopsWhenItIsTurnedOffDuringTheCall(lookups: Bool) async {
        let assistant = SlowReader(), library = CallLibrary(store: FakeStore()) { assistant }
        let session = CallSession(library: library), model = AppModel(session: session, library: library)
        (session.writesBriefing, session.looksThingsUp, session.answersAutomatically) = (true, true, true)
        session.beginCall()
        #expect(await eventually { assistant.briefings.withLock { $0.begun } == 1 })
        model.liveActions.setSearchesWeb?(false)  // Says nothing about the briefing.
        try? await Task.sleep(for: .milliseconds(100))  // A cancelled one takes a moment to tell.
        #expect(assistant.briefings.withLock { $0.cancelled } == 0)
        if lookups { model.liveActions.setLooksThingsUp?(false) } else { model.liveActions.answerAutomatically(false) }
        #expect(await eventually { assistant.briefings.withLock { $0.cancelled } == 1 })
        #expect(session.briefing == nil)
        await model.stop()
    }

    @Test func aBriefingNeedsProactiveModeAndLookups() {
        let session = make(FakeStore(), assistant: HostAssistant { _ in AsyncThrowingStream { $0.finish() } }).session
        (session.writesBriefing, session.looksThingsUp, session.answersAutomatically) = (true, true, true)
        #expect(session.wantsBriefing)
        session.answersAutomatically = false
        #expect(!session.wantsBriefing)
        (session.looksThingsUp, session.answersAutomatically) = (false, true)
        #expect(!session.wantsBriefing)
        (session.writesBriefing, session.looksThingsUp) = (false, true)
        #expect(!session.wantsBriefing)
    }

    @Test func aHostsAssistantOffersNoLookups() async {
        let model = make(FakeStore(), assistant: HostAssistant { _ in AsyncThrowingStream { $0.finish() } })
        model.session.beginCall()
        #expect(await eventually { model.session.notes != nil })
        #expect(model.liveCall?.lookupPlaces.isEmpty == true)
        await model.stop()
    }

    @Test func anEchoIsNeverReported() async {
        let model = make(FakeStore(), assistant: HostAssistant { _ in AsyncThrowingStream { $0.finish() } })
        var heard: [String] = []
        model.events.lineFinished = { heard.append($1.side == .me ? "Me" : "Them") }
        model.session.takesNotes = false
        model.session.beginCall()
        say("What kinds of notifications are we talking about?", .me, in: model.session)
        say("What kinds of notifications are we talking about?", .them, in: model.session)
        await model.stop()
        #expect(heard == ["Them"])
    }

    @Test func aPreparedCallKeepsWhatTheHostLeavesOut() {
        let model = make(FakeStore(), assistant: HostAssistant { _ in AsyncThrowingStream { $0.finish() } })
        let before = model.setup
        model.fill(app: "us.zoom.xos", language: nil, participants: ["Levi, Dana", "Rafi"], background: "Budget", userName: nil)
        #expect(model.setup.appID == "us.zoom.xos" && model.setup.background == "Budget")
        #expect(model.setup.language == before.language && model.setup.userName == before.userName)
        #expect(AppModel.names(in: model.setup.participants) == ["Levi Dana", "Rafi"])
    }

    @Test func aSpeakerNamedDuringTheCallKeepsTheNameToTheEnd() async throws {
        let prompts = Mutex<[String]>([])
        // Still says "Dana" in the final notes, as if they were asked for before the last change.
        let assistant = HostAssistant { request in
            prompts.withLock { $0.append(request.prompt) }
            return AsyncThrowingStream {
                $0.yield(request.jsonSchema == nil ? "Yes." : #"{"title":"Beta","summary":"Dana starts.","decisions":[],"followUps":[],"actionItems":[{"task":"Start","owner":"Dana"}],"corrections":[]}"#)
                $0.finish()
            }
        }
        let store = FakeStore(), model = make(store, assistant: assistant), session = model.session
        var heard: [String] = [], lines: [String?] = [], atTheEnd: [String?] = [], notes: SavedCall?
        model.events.speakerRenamed = { heard.append("\($0 == session.callID) \($1) \($2)") }
        model.events.lineFinished = { lines.append($1.speaker) }
        model.events.ended = { _ in atTheEnd = session.transcript.map(\.speaker) }
        model.events.notesReady = { notes = $0 }
        session.beginCall()
        let id = try #require(session.callID), rename = try #require(model.liveActions.renameSpeaker)
        #expect(await eventually { session.notes != nil })
        say("We start on Monday.", .them, in: session)
        rename(TranscriptLine.unnamed, "  Dana \n Levi ")
        rename("Dana Levi", "Dana")
        rename("Nobody", "Omar")
        rename("Dana", " ")
        rename("Dana", TranscriptLine(side: .me, time: .now, text: "").label)
        #expect(heard == ["true \(TranscriptLine.unnamed) Dana Levi", "true Dana Levi Dana"])
        say("And then we hire two people.", .them, in: session)
        #expect(lines == [nil, "Dana"] && session.transcript.map(\.speaker) == ["Dana", "Dana"])
        #expect(await eventually { store.saved.withLock { $0[id]?.transcript.map(\.name) == ["Dana", "Dana"] } })
        await session.notes?.updateNotes()
        #expect(prompts.withLock { $0.last?.contains("Dana") } == true && model.liveCall?.notes.summary == "Dana starts.")
        rename("Dana", "Dina")
        #expect(model.liveCall?.notes.summary == "Dina starts.")

        await model.stop()
        #expect(atTheEnd == ["Dina", "Dina"] && notes?.transcript.map(\.name) == ["Dina", "Dina"])
        // Once it is over, in what was saved.
        model.reportActions(id).renameSpeaker?("Dina", "Dana")
        model.reportActions(id).renameSpeaker?("Dana", "Lea")
        let saved = try #require(store.saved.withLock { $0[id] })
        #expect(saved.transcript.map(\.name) == ["Lea", "Lea"] && saved.final?.summary == "Lea starts." && saved.final?.actionItems.first?.owner == "Lea")
        #expect(model.report(id)?.transcript.first?.label == "Lea" && heard.last == "true Dana Lea")
    }

    @Test func aNameGivenWhileTheFinalNotesAreWrittenIsInThem() async throws {
        let isAsked = Mutex(false), mayAnswer = Mutex(false)
        let assistant = HostAssistant { _ in
            isAsked.withLock { $0 = true }
            return AsyncThrowingStream { stream in
                Task {
                    while !mayAnswer.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(10)) }
                    stream.yield(#"{"title":"Speaker 2 starts","summary":"Speaker 2 starts.","decisions":[],"actionItems":[],"corrections":[]}"#)
                    stream.finish()
                }
            }
        }
        var old = call("", at: 1)
        old.title = old.firstTitle
        old.transcript = [.init(id: UUID(), isMe: false, time: .now, text: "I start.", name: "Speaker 2"), .init(id: UUID(), isMe: true, time: .now, text: "Good.")]
        let library = CallLibrary(store: FakeStore([old])) { assistant }, hosted = HostCalls()
        let model = AppModel(session: CallSession(library: library), library: library, hostCalls: hosted)
        await library.load()
        model.show([HostCall(id: old.id, title: "Now", date: .now, notes: .writing)])
        var told: [String] = [], asked: [String] = []
        model.events.speakerRenamed = { told.append("\($1) \($2)") }
        hosted.actions.renameSpeaker = { asked.append("\($1) \($2)") }
        let writing = Task { await library.writeNotes(for: old.id) }
        #expect(await eventually { isAsked.withLock { $0 } })
        model.reportActions(old.id).renameSpeaker?("Speaker 2", "Dana")
        #expect(told == ["Speaker 2 Dana"] && asked.isEmpty)
        mayAnswer.withLock { $0 = true }
        await writing.value
        let new = try #require(library.call(old.id))
        #expect(new.final?.summary == "Dana starts." && new.title == "Dana starts" && new.transcript.map(\.name) == ["Dana", nil])
        // From here on it is the host's.
        model.reportActions(old.id).renameSpeaker?("Dana", "Dina")
        #expect(told.count == 1 && asked == ["Dana Dina"] && library.call(old.id)?.transcript.first?.name == "Dana")
    }

    @Test func helpFromTheHostIsShownAndNeverSaid() async throws {
        let prompts = Mutex<[String]>([])
        let assistant = HostAssistant { request in
            prompts.withLock { $0.append(request.prompt) }
            return AsyncThrowingStream { $0.yield(request.jsonSchema == nil ? "Yes." : Self.summary); $0.finish() }
        }
        let store = FakeStore(), model = make(store, assistant: assistant), session = model.session
        session.beginCall()
        let id = try #require(session.callID)
        #expect(await eventually { session.notes != nil })
        model.showHelp("Elsewhere", call: UUID())
        #expect(model.liveCall?.help == "")
        model.showHelp("**Budget**", call: id)
        model.showHelp("**Budget**: 4217 dollars a seat", call: id)
        #expect(model.liveCall?.help == "**Budget**: 4217 dollars a seat")
        say("So how many people were in the beta?", .them, in: session)
        #expect(await eventually { model.liveCall?.answers.last?.state == .done })
        await session.notes?.updateNotes()
        // What the user put away stays away, whatever comes before or after it, also when it was half written.
        model.showHelp("**Price**\n4217 a seat\n\n- Maya wai", call: id)
        model.liveActions.hideHelp?()
        #expect(model.liveCall?.help == "")
        model.showHelp("**Owner**\nTom\n\n**Price**\n4217 a seat\n\n- Maya waits\n- 14 users", call: id)
        #expect(model.liveCall?.help == "**Owner**\nTom\n- 14 users")
        session.answersAutomatically = false
        #expect(model.liveCall?.help == "")
        model.showHelp("Too late", call: id)
        #expect(model.liveCall?.help == "")
        session.answersAutomatically = true
        model.showHelp(" \n", call: id)
        #expect(model.liveCall?.help == "")
        model.showHelp("4217 again", call: id)
        await model.stop()
        #expect(prompts.withLock { $0.count >= 3 && !$0.contains { $0.contains("4217") } })
        let saved = try #require(store.saved.withLock { $0[id] })
        #expect(!saved.markdown.contains("4217") && !session.plainText.contains("4217"))
        model.showHelp("Too late", call: id)
        session.takesNotes = false
        session.beginCall()
        #expect(model.liveCall?.help == "")
        model.couldNotRename(session.callID!, why: "No room.")
        #expect(model.liveCall?.problems == [.failure(title: "The name couldn't be changed", detail: "No room.")])
        await model.stop()
    }

    @Test func helpComesInPieces() {
        func texts(_ help: String) -> [String] { HelpItems(help).texts }
        #expect(texts("**A**\nb\n\nc\n* d\n  - e\n+ f") == ["**A**\nb", "c", "* d\n  - e", "+ f"])
        #expect(texts("```\n- x\n\ny\n```\n\nz") == ["```\n- x\n\ny\n```", "z"] && texts(" \n").isEmpty)
        #expect(texts("**Bold** words") == ["**Bold** words"])
        let help = "a\n\nb\n- c\n- d"
        #expect(HelpItems(help).without([], growing: nil) == help && HelpItems(help).without(["b"], growing: nil) == "a\n- c\n- d")
    }

    @Test func helpIsWantedOnlyWithTheHostsAIAndInProactiveMode() async {
        let model = make(FakeStore(), assistant: HostAssistant { _ in AsyncThrowingStream { $0.finish() } }), session = model.session
        let before = model.setup.provider
        defer { model.setup.provider = before }
        session.takesNotes = false
        var heard: [String] = []
        model.events.began = { _ in heard.append("began") }
        model.events.helpWanted = { heard.append("\($0 == session.callID) \($1)") }
        model.setup.provider = .host
        session.beginCall()
        #expect(model.liveCall?.usesHostAssistant == true)
        session.answersAutomatically = false
        session.answersAutomatically = false
        model.setup.provider = .claude  // For the next call.
        session.answersAutomatically = true
        await model.stop()
        session.answersAutomatically = false
        #expect(heard == ["began", "true true", "true false", "true true"])
        heard = []
        session.answersAutomatically = true
        session.beginCall()
        session.answersAutomatically = false
        await model.stop()
        #expect(heard == ["began", "true false"])  // The user's own choice of AI: never.
    }
}
