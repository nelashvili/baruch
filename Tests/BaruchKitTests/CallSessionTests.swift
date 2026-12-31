@testable import BaruchCore
import BaruchNotes
@testable import BaruchUI
import Foundation
import Synchronization
import Testing
@testable import BaruchKit

/// Runs calls without recording any sound: lines are put in by hand, and a script stands in for `claude`.
@MainActor
final class CallSessionTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "baruch-tests-\(UUID().uuidString)")
    private var callsFolder: URL { folder.appending(path: "Calls") }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Live notes, the streamed answer and the final notes all come from the one script.
    private static let script = """
        #!/bin/sh
        if [ "$1" = auth ]; then echo '{"loggedIn":true,"email":"dana@example.com"}'; exit; fi
        case "$*" in *"Help the user reply"*) echo $$ >> "$(dirname "$0")/started";; esac
        cat > /dev/null
        cat <<'END'
        {"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"About 340 people."}}}
        {"type":"result","is_error":false,"result":"About 340 people.","structured_output":{"summary":"Beta went well.","decisions":["Ship it"],"followUps":["Who signs off?"],"actionItems":[{"task":"Send the plan"}]}}
        END
        """

    /// Claude is found once `isReady`, or turns out not to be installed.
    private func make(_ translator: any Translating = FakeTranslator(), hasClaude: Bool = true, isReady: @escaping @Sendable () -> Bool = { true }) throws -> (session: CallSession, library: CallLibrary) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "claude")
        try Self.script.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        let library = CallLibrary(store: FolderStore(folder: callsFolder), findAssistant: {
            while !isReady() { try await Task.sleep(for: .milliseconds(5)) }
            guard hasClaude else { throw ClaudeError.notInstalled }
            return ClaudeCLI(executable: file, environment: ["HOME": "/nowhere"])
        })
        return (CallSession(library: library, translator: translator), library)
    }

    private func onDisk() async -> [SavedCall] {
        let library = CallLibrary(store: FolderStore(folder: callsFolder)) { throw ClaudeError.notInstalled }
        await library.load()
        return library.calls
    }

    private func say(_ text: String, _ speaker: Speaker, final: Bool = true, in session: CallSession) {
        session.apply(TranscriptUpdate(text: text, isFinal: final, began: Date(), language: .english), from: speaker)
    }

    private func eventually(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<100 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    @Test func anEarlierCallHasItsNotesAndWhoWasThere() throws {
        var call = SavedCall(id: UUID(), title: "Daily", appName: "Zoom", began: .now, duration: 60, isHebrew: false, participants: ["Omar"])
        call.transcript = [.init(id: UUID(), isMe: false, time: .now, text: "Done.", name: "Dana"), .init(id: UUID(), isMe: true, time: .now, text: "Great.")]
        #expect(EarlierCall(call) == nil)  // Nothing is known of it yet.
        call.notes = .init(summary: "So far", decisions: [], followUps: ["Who signs?"])
        #expect(EarlierCall(call)?.openItems == ["Who signs?"])
        call.final = .init(summary: "All done", decisions: ["Ship it"], actionItems: [.init(task: "Send it", owner: "Dana", due: "Friday")])
        let earlier = try #require(EarlierCall(call))
        #expect(earlier.summary == "All done" && earlier.people == ["Omar", "Dana"] && earlier.decisions == ["Ship it"])
        #expect(earlier.openItems == ["Dana: Send it (Friday)"] && earlier.transcript?() == "Dana: Done.\nMe: Great.")
    }

    @Test func theCallInProgressIsNeverAmongTheEarlierOnes() async throws {
        let (session, library) = try make()
        var old = SavedCall(id: UUID(), title: "Daily", appName: "Zoom", began: Date(timeIntervalSinceNow: -86_400), duration: 60, isHebrew: false)
        old.notes.summary = "Old notes"
        library.save(old)
        session.beginCall()
        #expect(await eventually { session.notes != nil })
        let notes = try #require(session.notes)
        say("We start on Monday.", .them, in: session)
        await notes.updateNotes()
        session.save()
        #expect(library.call(session.callID)?.notes.summary == "Beta went well.")  // It has notes, so only its id keeps it out.
        #expect(notes.earlierCalls.map(\.summary) == ["Old notes"])
        library.delete([old.id])
        #expect(notes.earlierCalls.isEmpty)
        await session.stop()
    }

    @Test func quittingEndsTheProgramsThatWait() async throws {
        let (session, library) = try make()
        let model = AppModel(session: session, library: library)
        func started() -> [pid_t] { ((try? String(contentsOf: folder.appending(path: "started"), encoding: .utf8)) ?? "").split(separator: "\n").compactMap { pid_t($0) } }
        session.beginCall()
        #expect(await eventually { !started().isEmpty })  // For the first answer. Nobody has said anything.
        let waiting = try #require(started().first)
        #expect(kill(waiting, 0) == 0)
        model.willQuit()
        #expect(await eventually { kill(waiting, 0) != 0 })
        await session.stop()
    }

    /// The notes are in the language picked, or in the one most of the call was in, whatever was said last.
    @Test(arguments: [(LanguageChoice.hebrew, NotesLanguage.hebrew), (.english, .english), (.automatic, .english)])
    func theLanguageOfTheNotes(picked: LanguageChoice, expected: NotesLanguage) async throws {
        let (session, library) = try make()
        session.takesNotes = false
        session.languageChoice = picked
        #expect(session.spokenChoice == .automatic)
        session.beginCall()
        say("We start on Monday, and the beta has about 340 people in it.", .them, in: session)
        session.language = .hebrew
        session.apply(TranscriptUpdate(text: "מצוין, תודה", isFinal: true, began: Date(), language: .hebrew), from: .them)
        #expect(session.notesLanguage == expected)
        session.save()  // As when Baruch quits in the middle of the call.
        #expect(library.calls.first?.language == expected)
        await session.stop()
        #expect(session.notesLanguage == expected)
        let saved = try #require(library.calls.first)
        #expect(saved.language == expected && saved.isHebrew == (expected == .hebrew))
    }

    /// On Automatic, live notes stay in one language while each side speaks its own, and follow when most of the call does.
    @Test func liveNotesDoNotChangeLanguageWithEverySpeaker() async throws {
        let (session, _) = try make()
        session.beginCall()
        #expect(await eventually { session.notes != nil })
        let notes = try #require(session.notes)
        say("We start on Monday, and the beta has about 340 people in it.", .them, in: session)
        func sayInHebrew(_ text: String) {
            session.language = .hebrew
            session.apply(TranscriptUpdate(text: text, isFinal: true, began: Date(), language: .hebrew), from: .me)
        }
        sayInHebrew("מצוין, תודה")
        #expect(notes.language == .english && notes.spokenLanguage == .hebrew)
        sayInHebrew("אז בואו נעבור עכשיו לעברית ונדבר על כל מה שנשאר לנו לעשות עד סוף החודש הזה")
        #expect(notes.language == .hebrew)
        await session.stop()
    }

    @Test func onlyEnglishAndHebrewAreToldApart() throws {
        let (session, _) = try make()
        for choice in [LanguageChoice.automatic, .english, .hebrew] {
            session.languageChoice = choice
            #expect(session.spokenChoice == .automatic)
        }
        session.languageChoice = .german
        #expect(session.spokenChoice == .german)
    }

    /// The form's choice for the next call can come while the last one's final notes are being written.
    @Test func theNextCallsLanguageLeavesTheLastNotesAlone() async throws {
        let (session, _) = try make()
        session.languageChoice = .hebrew
        session.beginCall()
        #expect(await eventually { session.notes != nil })
        let notes = try #require(session.notes)
        session.language = .english  // Heard, so only what is said aloud follows it.
        say("Shall we start with the plan for May?", .them, in: session)
        #expect(notes.language == .hebrew && notes.spokenLanguage == .english)
        session.languageChoice = .english
        #expect(notes.language == .hebrew)
        await session.stop()
    }

    @Test func aCallIsOnDiskWhileItIsStillRunning() async throws {
        let (session, _) = try make()
        session.takesNotes = false
        session.beginCall()
        say("We start on Monday.", .them, in: session)
        #expect(await eventually { await self.onDisk().first?.transcript.map(\.text) == ["We start on Monday."] })
        #expect(session.state == .listening)
        await session.stop()
    }

    @Test func theOtherSideHeardThroughTheMicrophoneIsDropped() async throws {
        let (session, _) = try make()
        session.takesNotes = false
        session.beginCall()
        // The microphone's copy can come first or second.
        say("Good question. Assume the users are spread across the globe.", .me, in: session)
        say("Good question. Assume the users are spread across the globe.", .them, in: session)
        say("What kinds of notifications are we talking about?", .them, in: session)
        say("What kinds of notifications are we talking about?", .me, in: session)
        say("Mostly emails about payments, I think.", .me, in: session)
        say("Yes.", .me, in: session)
        #expect(session.lines.map(\.speaker) == [.them, .them, .me, .me])
        #expect(session.lines.last?.text == "Yes.")
        await session.stop()
    }

    @Test func finishedLinesGoWhereTheirSpeechBegan() async throws {
        let (session, _) = try make()
        session.takesNotes = false
        session.beginCall()
        let now = Date()
        func update(_ text: String, final: Bool, from: Double = 0, to: Double = 0) -> TranscriptUpdate {
            .init(text: text, isFinal: final, began: final ? now.addingTimeInterval(from) : nil,
                  ended: final ? now.addingTimeInterval(to) : nil, language: .english)
        }
        // Shown live first, but it began after the user's sentence, whose text came later.
        session.apply(update("Perfect, then I", final: false), from: .them)
        session.apply(update("Perfect, then I will do it.", final: true, from: 9, to: 12), from: .them)
        session.apply(update("I will add an alert.", final: true, from: 1, to: 8), from: .me)
        #expect(session.lines.map(\.text) == ["I will add an alert.", "Perfect, then I will do it."])
        await session.stop()
    }

    @Test func shortRepliesAreNeverEchoes() {
        #expect(!CallSession.repeats("Yes, okay.", "Yes, okay."))
        #expect(CallSession.repeats("And how often does a typical user get one? So are we sending SMS",
                                    "And how often does a typical user get one?") == false)
    }

    @Test func quittingKeepsEvenTheUnfinishedSentence() async throws {
        let (session, _) = try make()
        session.takesNotes = false
        session.beginCall()
        say("Monday works.", .me, in: session)
        say("And then we", .them, final: false, in: session)
        session.save()  // What the app does as it quits.
        #expect(await onDisk().first?.transcript.map(\.text) == ["Monday works.", "And then we"])
        await session.stop()
    }

    /// Other tests may run calls meanwhile, so it looks for what this one said among everything that was told.
    @Test func whatIsToldAboutACallHasNothingThatWasSaid() async throws {
        var told: [UsageEvent] = []
        let before = Usage.report
        Usage.report = { told.append($0) }
        defer { Usage.report = before }
        let (session, library) = try make()
        let model = AppModel(session: session, library: library)
        session.participants = ["Maya Quillfeather"]
        session.background = "Zanzibar renewal"
        session.beginCall()
        let id = try #require(session.callID)
        #expect(await eventually { session.notes != nil })
        say("So how many people were in the Zanzibar beta?", .them, in: session)
        #expect(await eventually { model.liveCall?.answers.last?.state == .done })
        let hebrew = DraftTests.Side(.them, of: session)
        try await hebrew.draft("כמה משתמשים היו בזנזיבר")
        #expect(await eventually { model.liveCall?.drafts.count == 1 })
        model.liveActions.answerNow()
        #expect(await eventually { model.liveCall?.answers.count == 2 && model.liveCall?.answers.last?.state == .done })
        model.renameSpeaker("Them", to: "Quillfeather", in: id)
        await model.stop()
        model.search = "Zanzibar"
        model.reportActions(id).rename("Zanzibar plan")

        let ended = try #require(told.last { $0.name == .callEnded && $0.values[.answersAsked] == .rough(1) })
        #expect(ended.values[.answersSuggested] == .rough(1) && ended.values[.isKept] == .flag(true) && ended.values[.ended] == .name(CallTally.Ending.user))
        // Two answers at least, and nobody told what they used.
        #expect(ended.values[.requests] == .name(CallTally.Requests.to25) && ended.values[.topics] == .rough(0))
        #expect(told.contains { $0.name == .notesWritten && $0.values[.isRetry] == .flag(false) })
        #expect(told.contains { $0.name == .searchUsed })
        let all = String(describing: told).lowercased()
        for word in ["זנזיבר", "zanzibar", "maya", "quillfeather", "beta", "340", "plan", "ship it", "dana", "example.com"] { #expect(!all.contains(word), "\(word)") }
    }

    @Test func guardrailsAreOffOnlyWhileTheSwitchSaysSo() throws {
        let keys = [AppModel.unlockedKey, "provider"], stored = keys.map { HostSettings.defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, stored) { HostSettings.defaults.set(value, forKey: key) } }
        HostSettings.defaults.removeObject(forKey: AppModel.unlockedKey)
        HostSettings.defaults.set("claude", forKey: "provider")
        func model() throws -> AppModel { let (session, library) = try make(); return AppModel(session: session, library: library) }
        let first = try model()
        #expect(!first.setup.isClaudeUnlocked && !first.unlocking.isOn)
        first.setup.isClaudeUnlocked = true
        #expect(first.unlocking.isOn)
        let second = try model()
        #expect(second.setup.isClaudeUnlocked && second.unlocking.isOn, "Remembered")
        second.setup.provider = .codex
        #expect(!second.setup.isClaudeUnlocked && !second.unlocking.isOn)
        second.setup.provider = .claude
        #expect(!second.setup.isClaudeUnlocked && !second.unlocking.isOn, "It doesn't come back by itself")
        #expect(try !model().setup.isClaudeUnlocked)
        HostSettings.defaults.set(true, forKey: AppModel.unlockedKey)
        HostSettings.defaults.set("codex", forKey: "provider")
        #expect(try !model().setup.isClaudeUnlocked)
        HostSettings.defaults.set("claude", forKey: "provider")
        #expect(try !model().setup.isClaudeUnlocked, "Nor after a start with another AI")
    }

    /// Left there by a version that could show the AI of another app.
    @Test func aStoredChoiceThatIsNoLongerOfferedIsTheDefault() throws {
        let keys = ["provider", "useCodex", "language"], stored = keys.map { HostSettings.defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, stored) { HostSettings.defaults.set(value, forKey: key) } }
        HostSettings.defaults.set("host", forKey: "provider")
        HostSettings.defaults.set("german", forKey: "language")
        HostSettings.defaults.removeObject(forKey: "useCodex")
        let (session, library) = try make(), model = AppModel(session: session, library: library)
        #expect(model.setup.language == .automatic)
        #expect(model.setup.provider == .claude && model.models.usedName == "Sonnet 5.6")
        model.setup.provider = .codex
        #expect(HostSettings.defaults.string(forKey: "provider") == "codex")
    }

    @Test func aModelIsRememberedForEachProgram() throws {
        let keys = ["provider"] + [AssistantProvider.claude, .codex, .copilot].map(AppModel.modelKey), stored = keys.map { HostSettings.defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, stored) { HostSettings.defaults.set(value, forKey: key) } }
        for key in keys { HostSettings.defaults.removeObject(forKey: key) }
        func model() throws -> AppModel { let (session, library) = try make(); return AppModel(session: session, library: library) }
        let first = try model()
        first.setup.provider = .claude
        #expect(first.setup.model == nil && first.models.usedName == "Sonnet 5.6", "Also for whoever had Baruch before there was a choice")
        first.setup.model = "claude-opus-5-6"
        first.setup.provider = .codex
        #expect(first.setup.model == nil && first.models.used == "gpt-6.2-sol")
        first.setup.model = "gpt-6-luna"
        first.setup.provider = .claude
        #expect(first.models.usedName == "Opus 5.6")
        #expect(try model().models.used == "claude-opus-5-6")

        // The list no longer has it: the default from now on, and the user is told until they pick again.
        first.setup.provider = .codex
        first.offer([.init("gpt-6.2-sol", "GPT-6.2-Sol"), .init("gpt-7-astra", "GPT-7-Astra")], of: .codex)
        defer { AppModel.ModelLists.shared[.codex] = nil }
        #expect(first.models == ModelOptions(choices: [.init(id: "gpt-6.2-sol", name: "GPT-6.2-Sol"), .init(id: "gpt-7-astra", name: "GPT-7-Astra")], used: "gpt-6.2-sol", gone: "GPT-6-Luna"))
        #expect(first.setup.model == nil && first.preCall.problems.contains { if case .failure = $0 { true } else { false } })
        first.setup.model = "gpt-7-astra"
        #expect(first.models.gone == nil && first.models.used == "gpt-7-astra")

        // A request finds out.
        first.setup.provider = .copilot
        first.isMissing("gpt-6-luna", of: .copilot)
        #expect(first.models.gone == nil && first.models.used == "auto", "Nobody picked it, so there is nothing to tell")
        first.setup.model = "gpt-6.2-sol"
        first.isMissing("gpt-6.2-sol", of: .copilot)
        #expect(first.models.gone == "GPT-6.2 Sol" && first.models.choices.map(\.id) == ["auto"])
    }

    @Test func theVoiceIsForgottenWhenAsked() throws {
        let (session, library) = try make()
        let file = FileManager.default.temporaryDirectory.appending(path: "voice-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        session.myVoiceFile = file
        let model = AppModel(session: session, library: library)
        try MyVoice(voice: [1, 0], calls: 2).save(to: file)
        #expect(!model.hasVoice)
        model.lookForVoice()
        #expect(model.hasVoice)
        model.forgetVoice()
        #expect(!model.hasVoice && !FileManager.default.fileExists(atPath: file.path))
    }

    @Test func quittingDuringACallEndsItOnce() async throws {
        var endings: [UsageValue?] = []
        let (session, library) = try make()
        let model = AppModel(session: session, library: library)
        session.beginCall()
        // Nothing waits until it is put back, so other tests don't notice.
        let before = Usage.report
        Usage.report = { if $0.name == .callEnded { endings.append($0.values[.ended]) } }
        let provider = Usage.provider
        model.setup.provider = model.setup.provider == .codex ? .claude : .codex
        #expect(Usage.provider == provider)  // The call keeps its AI.
        model.willQuit()
        model.willQuit()
        #expect(endings == [.name(CallTally.Ending.baruchQuit)])
        Usage.report = before
        await session.stop()
        #expect(library.calls.isEmpty)
    }

    @Test func aSilentCallLeavesNothing() async throws {
        let (session, library) = try make()
        session.beginCall()
        await session.stop()
        #expect(library.calls.isEmpty)
        #expect(await onDisk().isEmpty)
    }

    @Test func notesAndAnswersReachTheScreenAndTheFile() async throws {
        let (session, library) = try make()
        let model = AppModel(session: session, library: library)
        session.participants = ["Maya"]
        session.beginCall()
        let id = try #require(session.callID)
        model.selection = id
        #expect(await eventually { session.notes != nil })
        say("So how many people were in the beta?", .them, in: session)
        #expect(await eventually { model.liveCall?.answers.last?.state == .done })
        #expect(model.liveCall?.answers.last?.text == "About 340 people.")
        #expect(model.liveCall?.answers.last?.question == "So how many people were in the beta?")

        await session.notes?.updateNotes()
        #expect(model.liveCall?.notes.summary == "Beta went well.")
        #expect(model.liveCall?.notes.followUps == ["Who signs off?"])
        #expect(await eventually { model.liveCall?.notesUpdatedAt != nil })
        #expect(await eventually { await self.onDisk().first?.notes.summary == "Beta went well." })

        // Old calls stay open to browse, and the running one isn't listed among them.
        #expect(model.ongoing?.id == id && model.pastCalls.isEmpty)
        model.selection = nil
        #expect(session.state == .listening)

        await session.stop()
        #expect(session.finalNotes?.actionItems.map(\.task) == ["Send the plan"])
        #expect(model.ongoing == nil && model.liveCall == nil)
        #expect(model.pastCalls.map(\.title) == ["Call with Maya"])
        #expect(model.report(id)?.state == .ready)
        #expect(await onDisk().first?.final?.decisions == ["Ship it"])
    }

    @Test func claudeTranslatesFromWhenItIsReadyToTheEndOfTheCall() async throws {
        let key = CallSession.translationKey, stored = HostSettings.defaults.object(forKey: key)
        defer { HostSettings.defaults.set(stored, forKey: key) }
        let isReady = Mutex(false)
        let (session, library) = try make(isReady: { isReady.withLock { $0 } }), model = AppModel(session: session, library: library)
        model.setup.translatesWithAssistant = true
        session.languageChoice = .hebrew
        func translation(_ text: String) async -> String? {
            say(text, .them, in: session)
            _ = await eventually { session.transcript.last?.translation != nil }
            return session.transcript.last?.translation
        }
        session.beginCall()
        #expect(await translation("We start on Monday.") == "he: We start on Monday.")
        isReady.withLock { $0 = true }
        #expect(await eventually { session.notes != nil })
        #expect(await translation("The beta went very well.") == "About 340 people.")

        model.setup.translatesWithAssistant = false
        #expect(!session.translatesWithAssistant && HostSettings.defaults.object(forKey: key) as? Bool == false)
        #expect(await translation("Let's talk about the budget.") == "he: Let's talk about the budget.")
        model.setup.translatesWithAssistant = true
        #expect(session.translatesWithAssistant && HostSettings.defaults.object(forKey: key) as? Bool == true)
        #expect(await translation("Send me the plan tomorrow.") == "About 340 people.")
        await session.stop()

        session.takesNotes = false
        session.beginCall()
        #expect(await translation("This is the next call.") == "he: This is the next call.")
        await session.stop()
    }

    /// Claude may make the download needless, so nobody is asked for it before that is known.
    @Test(arguments: [true, false]) func aDownloadIsAskedForOnlyWithoutClaude(hasClaude: Bool) async throws {
        let isReady = Mutex(false)
        let (session, library) = try make(FakeTranslator(.needsDownload), hasClaude: hasClaude, isReady: { isReady.withLock { $0 } })
        let model = AppModel(session: session, library: library)
        model.setup.provider = .claude
        session.translatesWithAssistant = true
        session.languageChoice = .hebrew
        session.beginCall()
        say("We start on Monday.", .them, in: session)
        #expect(await eventually { session.translator.neededDownload != nil })
        let needed = LiveTranslation.State.needsDownload(from: "en", to: "he")
        #expect(model.liveCall?.translation.state == .ready)
        session.translatesWithAssistant = false
        #expect(model.liveCall?.translation.state == needed)
        session.translatesWithAssistant = true
        isReady.withLock { $0 = true }
        if hasClaude {
            var wasAsked = false
            for _ in 0..<5000 where session.transcript.last?.translation == nil {
                wasAsked = wasAsked || model.liveCall?.translation.state == needed
                try await Task.sleep(for: .milliseconds(1))
            }
            #expect(!wasAsked && session.transcript.last?.translation == "About 340 people.")
        } else {
            #expect(await eventually { model.liveCall?.translation.state == needed })
        }
        await session.stop()
    }

    @Test func theCallKeepsClaudeWhateverIsPickedForTheNext() async throws {
        let (session, library) = try make(), model = AppModel(session: session, library: library)
        session.takesNotes = false
        model.setup.provider = .claude
        #expect(!model.callUsesClaude)
        session.beginCall()
        model.setup.provider = .codex
        #expect(model.callUsesClaude)
        model.setup.provider = .claude
        await session.stop()
        #expect(!model.callUsesClaude)
    }

    @Test func aNewCallDoesNotLoseTheNotesOfTheLast() async throws {
        let (session, library) = try make()
        session.beginCall()
        let first = try #require(session.callID)
        #expect(await eventually { session.notes != nil })
        say("Short call.", .me, in: session)
        async let ending: Void = session.stop()
        #expect(await eventually { session.state == .idle })
        session.takesNotes = false
        session.beginCall()
        await ending
        #expect(library.call(first)?.final?.summary == "Beta went well.")
        #expect(session.callID != first)
        await session.stop()
    }

    @Test func withOnlyTheMicrophoneNothingIsCreditedToTheUserUnheard() async throws {
        let (session, library) = try make()
        let model = AppModel(session: session, library: library)
        session.takesNotes = false
        session.microphoneOnly = .noPermission
        session.beginCall()
        say("I will send the plan on Monday.", .me, in: session)
        #expect(session.transcript.map(\.side) == [.them] && session.transcript.first?.speaker == TranscriptLine.someone)
        #expect(model.liveCall?.microphoneOnly == .noPermission && model.liveCall?.knowsUserVoice == false)
        #expect(session.silenceWarning == nil && session.endsAt == nil)
        await session.stop()
        #expect(session.microphoneOnly == .noPermission)

        let saved = try #require(await onDisk().first)
        #expect(saved.microphoneOnly == true && saved.title == "Conversation" && saved.firstTitle == saved.title)
        #expect(saved.transcript.map(\.isMe) == [false] && saved.markdown.contains("**\(TranscriptLine.someone)**"))
        #expect(saved.linesForNotes.map(\.label) == ["Them (\(TranscriptLine.someone))"] && saved.notesConfiguration.microphoneOnly)
    }

    @Test func callsSavedBeforeMicrophoneOnlyStillLoad() throws {
        let call = SavedCall(id: UUID(), title: "Zoom call", appName: "Zoom", began: Date(timeIntervalSince1970: 1), duration: 60, isHebrew: false)
        let data = try JSONEncoder().encode(call)
        #expect(!String(decoding: data, as: UTF8.self).contains("microphoneOnly"))
        let loaded = try JSONDecoder().decode(SavedCall.self, from: data)
        #expect(loaded == call && loaded.firstTitle == "Zoom call" && !loaded.notesConfiguration.microphoneOnly)
    }

    @Test func aCallThatIsGettingReadyCanBeGivenUp() async throws {
        let (session, library) = try make()
        let model = AppModel(session: session, library: library)
        session.usesMicrophone = false
        session.tellsVoicesApart = false
        session.takesNotes = false
        var began = false
        let begin = session.onBegin
        session.onBegin = { began = true; begin() }
        (model.setup.microphoneOnly, model.setup.language) = (true, .english)
        let start = Task { await model.pressStart() }
        #expect(await eventually { session.state == .preparing })
        await model.stop()
        #expect(session.state == .idle && session.error == nil && session.callID == nil && !began)
        await start.value
        #expect(session.state == .idle && !Recordings.isActive && library.calls.isEmpty)
        #expect(model.setup.microphoneOnly)  // What was filled in is still there.
    }

    /// As the notification does when a call begins.
    @Test func startsInTheAppThatWasOffered() async throws {
        let (session, library) = try make()
        let suite = "offer-\(UUID())", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(session: session, library: library, defaults: defaults)
        (session.usesMicrophone, session.playsThem, session.tellsVoicesApart, session.takesNotes) = (false, true, false, false)
        (model.setup.microphoneOnly, model.setup.language) = (true, .english)
        await model.start(in: "made.up.meeting")
        #expect(session.state == .listening && session.appID == "made.up.meeting" && session.microphoneOnly == nil, "\(session.error ?? "")")
        #expect(model.selection == session.callID && model.setup.appID == nil)
        await model.start(in: "another.meeting")
        #expect(session.appID == "made.up.meeting" && model.setup.appID == nil)
        await session.stop()
    }
}
