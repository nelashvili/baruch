@testable import BaruchCore
import BaruchNotes
@testable import BaruchUI
import Foundation
import Synchronization
import Testing
@testable import BaruchKit

/// Whole calls with a store and an AI made up here. Nothing is recorded.
@MainActor
struct CallTests {
    private final class FakeStore: CallStore {
        struct Broken: LocalizedError { var errorDescription: String? { "the store is locked" } }
        let saved: Mutex<[UUID: SavedCall]>
        let isBroken = Mutex(false)
        /// How often a call was to be saved.
        let tries = Mutex(0)
        let problem: String?

        init(_ calls: [SavedCall] = [], problem: String? = nil) {
            saved = Mutex(Dictionary(uniqueKeysWithValues: calls.map { ($0.id, $0) }))
            self.problem = problem
        }

        func load() async -> (calls: [SavedCall], problem: String?) { (saved.withLock { Array($0.values) }, problem) }
        func read(_ id: UUID) throws -> SavedCall? { saved.withLock { $0[id] } }
        func save(_ call: SavedCall) throws {
            tries.withLock { $0 += 1 }
            if isBroken.withLock({ $0 }) { throw Broken() }
            saved.withLock { $0[call.id] = call }
        }
        func delete(_ id: UUID, isPrivate: Bool) throws {
            if isBroken.withLock({ $0 }) { throw Broken() }
            saved.withLock { $0[id] = nil }
        }
    }

    nonisolated private static let summary = #"{"title":"Beta","summary":"Beta went well.","decisions":["Ship it"],"followUps":[],"actionItems":[],"corrections":[]}"#

    private func call(_ title: String, at seconds: Double) -> SavedCall {
        SavedCall(id: UUID(), title: title, appName: "Zoom", began: Date(timeIntervalSince1970: seconds), duration: 60, isHebrew: false)
    }

    private func make(_ store: FakeStore, assistant: ScriptedAssistant) -> AppModel {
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

    @Test func aCallThatCouldNotBeSavedIsSavedLaterByItself() async throws {
        let store = FakeStore(), library = CallLibrary(store: store) { throw ClaudeError.notInstalled }, session = CallSession(library: library)
        library.retryInterval = .milliseconds(200)
        session.takesNotes = false
        store.isBroken.withLock { $0 = true }
        session.beginCall()
        let id = try #require(session.callID)
        say("We start on Monday.", .them, in: session)
        await session.stop()
        library.rename(id, to: "The newest title")
        #expect(library.problem?.contains("the store is locked") == true)
        let tries = store.tries.withLock { $0 }, began = ContinuousClock.now
        try await Task.sleep(for: .seconds(1))
        #expect(await eventually { store.tries.withLock { $0 } > tries })
        // One each 200 ms at most, however long it really took, and one that was already on its way.
        #expect(Double(store.tries.withLock { $0 } - tries) <= (ContinuousClock.now - began) / .milliseconds(200) + 1)
        store.isBroken.withLock { $0 = false }
        #expect(await eventually { library.problem == nil })
        #expect(store.saved.withLock { $0[id]?.title == "The newest title" && $0[id]?.transcript.map(\.text) == ["We start on Monday."] })
        // Once is enough.
        let all = store.tries.withLock { $0 }
        try await Task.sleep(for: .milliseconds(600))
        #expect(store.tries.withLock { $0 } == all)
    }

    @Test func aCallThatGoesOnIsSavedAgainThoughNothingNewWasSaid() async throws {
        let store = FakeStore(), library = CallLibrary(store: store) { throw ClaudeError.notInstalled }, session = CallSession(library: library)
        session.takesNotes = false
        session.beginCall()
        let id = try #require(session.callID)
        say("We start on Monday.", .them, in: session)
        store.isBroken.withLock { $0 = true }
        session.save()
        store.isBroken.withLock { $0 = false }
        session.save()
        #expect(store.saved.withLock { $0[id] } != nil && library.problem == nil)
        let tries = store.tries.withLock { $0 }
        session.save()
        #expect(store.tries.withLock { $0 } == tries)
        await session.stop()
    }

    @Test func openingItOrQuittingTriesAtOnce() {
        for quits in [false, true] {
            let store = FakeStore(), library = CallLibrary(store: store) { throw ClaudeError.notInstalled }
            let model = AppModel(session: CallSession(library: library), library: library), lost = call("Lost", at: 2), other = call("Other", at: 1)
            library.save(other)
            store.isBroken.withLock { $0 = true }
            library.save(lost)
            store.isBroken.withLock { $0 = false }
            library.rename(other.id, to: "Renamed")
            #expect(library.problem != nil)  // The other one still isn't saved.
            if quits { model.willQuit() } else { model.selection = lost.id }
            #expect(store.saved.withLock { $0[lost.id] } == lost && library.problem == nil)
        }
    }

    @Test func whetherAllIsSavedIsKnownAndTriedOnceMore() {
        let store = FakeStore(), library = CallLibrary(store: store) { throw ClaudeError.notInstalled }
        let model = AppModel(session: CallSession(library: library), library: library), lost = call("Lost", at: 1)
        #expect(!model.hasUnsaved && model.saveAll() == nil)
        store.isBroken.withLock { $0 = true }
        library.save(lost)
        #expect(model.hasUnsaved && !model.isBusy)
        #expect(model.report(lost.id)?.isUnsaved == true)
        #expect(model.saveAll()?.contains("the store is locked") == true)
        store.isBroken.withLock { $0 = false }
        #expect(model.saveAll() == nil && !model.hasUnsaved)
        #expect(model.report(lost.id)?.isUnsaved == false)
        #expect(store.saved.withLock { $0[lost.id] } == lost)
    }

    @Test func aDeletedCallIsNotSavedAgain() async throws {
        let store = FakeStore(), library = CallLibrary(store: store) { throw ClaudeError.notInstalled }, lost = call("Lost", at: 1)
        library.retryInterval = .milliseconds(50)
        store.isBroken.withLock { $0 = true }
        library.save(lost)
        store.isBroken.withLock { $0 = false }
        library.delete([lost.id])
        #expect(library.problem == nil)
        library.saveAgain()
        try await Task.sleep(for: .milliseconds(300))
        #expect(store.saved.withLock { $0.isEmpty } && library.calls.isEmpty)
    }

    @Test func aCallFromTheFirstQuestionToTheNotes() async throws {
        let prompts = Mutex<[String]>([])
        let assistant = ScriptedAssistant { request in
            prompts.withLock { $0.append(request.prompt) }
            return AsyncThrowingStream {
                $0.yield(request.jsonSchema == nil ? "About 340 people." : Self.summary)
                $0.finish()
            }
        }
        let store = FakeStore(), model = make(store, assistant: assistant), session = model.session
        session.background = "We sell boats"
        session.beginCall()
        let id = try #require(session.callID)
        #expect(await eventually { session.notes != nil })
        say("So how many people were in the beta?", .them, in: session)
        #expect(await eventually { model.liveCall?.answers.last?.state == .done })
        #expect(prompts.withLock { $0.last?.contains("We sell boats") } == true)
        #expect(session.briefing == nil)

        say("About 340 people joined it.", .me, in: session)
        #expect(session.transcript.map(\.text) == ["So how many people were in the beta?", "About 340 people joined it."])
        await model.stop()
        let saved = store.saved.withLock { $0[id] }
        #expect(saved?.transcript.map(\.text) == ["So how many people were in the beta?", "About 340 people joined it."])
        #expect(saved?.background == "We sell boats")
        #expect(saved?.final?.summary == "Beta went well." && saved?.final?.decisions == ["Ship it"])
    }

    /// The final notes wait for the last names, up to 20 seconds. Live notes have nothing to say in that time, and nobody would see them.
    @Test func noLiveNotesOnceTheCallIsOver() async throws {
        let asked = Mutex<[RequestJob]>([])
        let assistant = ScriptedAssistant { request in
            asked.withLock { $0.append(request.job) }
            if request.job == .notes { try await Task.sleep(for: .seconds(60)) }
            return AsyncThrowingStream { $0.yield(Self.summary); $0.finish() }
        }
        let library = CallLibrary(store: FakeStore()) { assistant }, session = CallSession(library: library)
        session.answersAutomatically = false
        session.beginCall()
        #expect(await eventually { session.notes != nil })
        let notes = try #require(session.notes)
        say("We start on Monday.", .them, in: session)
        Task { await notes.updateNotes() }
        #expect(await eventually { asked.withLock { $0.contains(.notes) } })
        var wasUpdating: Bool?
        session.onEnd = {
            wasUpdating = notes.isUpdatingNotes
            Task { await notes.updateNotes() }
        }
        await session.stop()
        #expect(wasUpdating == false)
        #expect(asked.withLock { $0.count { $0 == .notes } } == 1 && session.finalNotes?.summary == "Beta went well.")
    }

    /// Questions and notes in a language that the form doesn't offer, and what is shown when the notes can't be written.
    @Test func aCallInGermanWhoseNotesFail() async throws {
        let asked = Mutex<[String]>([])
        let assistant = ScriptedAssistant { request in
            asked.withLock { $0.append(request.instructions) }
            return AsyncThrowingStream {
                if request.jsonSchema == nil { $0.yield("Etwa 340."); $0.finish() } else { $0.finish(throwing: ClaudeError.failed("Kein Netz.")) }
            }
        }
        let store = FakeStore(), model = make(store, assistant: assistant), session = model.session
        session.languageChoice = .german
        session.language = .german
        session.beginCall()
        let id = try #require(session.callID)
        #expect(await eventually { session.notes != nil })
        say("Wie viele Leute waren in der Beta?", .them, in: session)
        #expect(await eventually { model.liveCall?.answers.last?.state == .done })
        #expect(model.isBusy)
        await model.stop()
        guard case .failed(.notesFailed(let why)) = model.report(id)?.state else { Issue.record("The call should say why it has no notes."); return }
        #expect(why.contains("Kein Netz."))
        #expect(!model.isBusy)
        #expect(asked.withLock { !$0.isEmpty && $0.allSatisfy { $0.contains("Write in German") } })
        #expect(store.saved.withLock { $0.values.first?.language } == .german)
    }

    /// Finds one fact on the web.
    private final class Looker: Assistant {
        let prompts = Mutex<[String]>([])
        var lookups: Set<LookupKind> { [.web] }
        var canLookUp: Bool { false }
        func account() async throws -> BaruchNotes.ClaudeAccount { try await ScriptedAssistant { _ in AsyncThrowingStream { $0.finish() } }.account() }
        func prepare(_ request: AssistantRequest) {}
        func stopWaiting() {}
        func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { throw ClaudeError.notInstalled }
        func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
            prompts.withLock { $0.append(request.prompt) }
            let text = request.prompt.hasPrefix("<query>") ? "- Swift 6.4 [swift.org]"
                : request.instructions.contains("decide whether looking something up") ? #"{"kind":"web","query":"latest Swift release"}"#
                : request.jsonSchema == nil ? "Let me see." : CallTests.summary
            return ScriptedAssistant { _ in AsyncThrowingStream { $0.yield(text); $0.finish() } }.stream(request)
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
        let model = make(FakeStore(), assistant: ScriptedAssistant { _ in AsyncThrowingStream { $0.finish() } }), session = model.session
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
        let model = make(store, assistant: ScriptedAssistant { request in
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
        func account() async throws -> BaruchNotes.ClaudeAccount { try await ScriptedAssistant { _ in AsyncThrowingStream { $0.finish() } }.account() }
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
        let session = make(FakeStore(), assistant: ScriptedAssistant { _ in AsyncThrowingStream { $0.finish() } }).session
        (session.writesBriefing, session.looksThingsUp, session.answersAutomatically) = (true, true, true)
        #expect(session.wantsBriefing)
        session.answersAutomatically = false
        #expect(!session.wantsBriefing)
        (session.looksThingsUp, session.answersAutomatically) = (false, true)
        #expect(!session.wantsBriefing)
        (session.writesBriefing, session.looksThingsUp) = (false, true)
        #expect(!session.wantsBriefing)
    }

    @Test func anAssistantThatCannotLookUpOffersNoLookups() async {
        let model = make(FakeStore(), assistant: ScriptedAssistant { _ in AsyncThrowingStream { $0.finish() } })
        model.session.beginCall()
        #expect(await eventually { model.session.notes != nil })
        #expect(model.liveCall?.lookupPlaces.isEmpty == true)
        await model.stop()
    }

    @Test func anEchoIsNotInTheCall() async {
        let store = FakeStore(), model = make(store, assistant: ScriptedAssistant { _ in AsyncThrowingStream { $0.finish() } })
        model.session.takesNotes = false
        model.session.beginCall()
        say("What kinds of notifications are we talking about?", .me, in: model.session)
        say("What kinds of notifications are we talking about?", .them, in: model.session)
        await model.stop()
        #expect(store.saved.withLock { $0.values.first?.transcript.map(\.isMe) } == [false])
    }

    @Test func aSpeakerNamedDuringTheCallKeepsTheNameToTheEnd() async throws {
        let prompts = Mutex<[String]>([])
        // Still says "Dana" in the final notes, as if they were asked for before the last change.
        let assistant = ScriptedAssistant { request in
            prompts.withLock { $0.append(request.prompt) }
            return AsyncThrowingStream {
                $0.yield(request.jsonSchema == nil ? "Yes." : #"{"title":"Beta","summary":"Dana starts.","decisions":[],"followUps":[],"actionItems":[{"task":"Start","owner":"Dana"}],"corrections":[]}"#)
                $0.finish()
            }
        }
        let store = FakeStore(), model = make(store, assistant: assistant), session = model.session
        session.beginCall()
        let id = try #require(session.callID), rename = try #require(model.liveActions.renameSpeaker)
        #expect(await eventually { session.notes != nil })
        say("We start on Monday.", .them, in: session)
        rename(TranscriptLine.unnamed, "  Dana \n Levi ")
        rename("Dana Levi", "Dana")
        rename("Nobody", "Omar")
        rename("Dana", " ")
        for name in ["Me", " them", "SOMEONE", TranscriptLine(side: .me, time: .now, text: "").label] { rename("Dana", name) }
        #expect(session.transcript.map(\.speaker) == ["Dana"])
        say("And then we hire two people.", .them, in: session)
        #expect(session.transcript.map(\.speaker) == ["Dana", "Dana"])
        #expect(await eventually { store.saved.withLock { $0[id]?.transcript.map(\.name) == ["Dana", "Dana"] } })
        await session.notes?.updateNotes()
        #expect(prompts.withLock { $0.last?.contains("Dana") } == true && model.liveCall?.notes.summary == "Dana starts.")
        rename("Dana", "Dina")
        #expect(model.liveCall?.notes.summary == "Dina starts.")

        await model.stop()
        #expect(session.transcript.map(\.speaker) == ["Dina", "Dina"])
        #expect(store.saved.withLock { $0[id]?.final != nil && $0[id]?.transcript.map(\.name) == ["Dina", "Dina"] })
        // Once it is over, in what was saved.
        model.reportActions(id).renameSpeaker?("Dina", "Dana")
        model.reportActions(id).renameSpeaker?("Dana", "Lea")
        let saved = try #require(store.saved.withLock { $0[id] })
        #expect(saved.transcript.map(\.name) == ["Lea", "Lea"] && saved.final?.summary == "Lea starts." && saved.final?.actionItems.first?.owner == "Lea")
        #expect(model.report(id)?.transcript.first?.label == "Lea")
    }

    @Test func aNameGivenWhileTheFinalNotesAreWrittenIsInThem() async throws {
        let isAsked = Mutex(false), mayAnswer = Mutex(false)
        let assistant = ScriptedAssistant { _ in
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
        let library = CallLibrary(store: FakeStore([old])) { assistant }
        let model = AppModel(session: CallSession(library: library), library: library)
        await library.load()
        let writing = Task { await library.writeNotes(for: old.id) }
        #expect(await eventually { isAsked.withLock { $0 } })
        model.reportActions(old.id).renameSpeaker?("Speaker 2", "Dana")
        mayAnswer.withLock { $0 = true }
        await writing.value
        let new = try #require(library.call(old.id))
        #expect(new.final?.summary == "Dana starts." && new.title == "Dana starts" && new.transcript.map(\.name) == ["Dana", nil])
    }
}
