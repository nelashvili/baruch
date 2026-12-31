@testable import BaruchCore
@testable import BaruchNotes
@testable import BaruchUI
import Foundation
import Synchronization
import Testing
@testable import BaruchKit

/// Calls of which nothing may get to an AI. Every test has its own temporary folder, and models that only pretend. Nothing is recorded,
/// downloaded or deleted outside of it.
@MainActor
final class PrivateCallTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "baruch-private-\(UUID().uuidString)")
    private var callsFolder: URL { folder.appending(path: "Calls") }
    private var privateFolder: URL { folder.appending(path: "PrivateCalls") }
    /// Its own choices, so that no other test gets them.
    private let suite = "baruch-private-\(UUID().uuidString)"
    private let defaults: UserDefaults

    init() { defaults = UserDefaults(suiteName: suite)! }
    isolated deinit {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    /// Counts how often an AI was looked for, and what it was asked.
    private final class AI: Sendable {
        let found = Mutex(0), asked = Mutex<[String]>([])
        static let reply = #"{"title":"By the AI","summary":"By the AI.","decisions":["AI"],"followUps":["AI?"],"actionItems":[],"corrections":[]}"#
        func find() -> any Assistant {
            found.withLock { $0 += 1 }
            return ScriptedAssistant { request in
                self.asked.withLock { $0.append(request.prompt) }
                return AsyncThrowingStream { $0.yield(request.jsonSchema == nil ? "By the AI" : Self.reply); $0.finish() }
            }
        }
        var count: Int { found.withLock { $0 } + asked.withLock { $0.count } }
    }

    /// Pretends to be the model on this Mac. It can be told to wait or fail.
    private final class Model: LocalModel {
        let isApples: Bool
        init(isApples: Bool = false) { self.isApples = isApples }
        let state = Mutex<(asked: [LocalRequest], ended: Int, waits: Bool, fails: Bool)>(([], 0, false, false))
        func limits(takesMoreRoom: Bool) -> PrivateNotes.Limits { .init() }
        func write(_ request: LocalRequest) async throws -> Data {
            state.withLock { $0.asked.append(request) }
            while state.withLock({ $0.waits }) { try await Task.sleep(for: .milliseconds(5)) }
            if state.withLock({ $0.fails }) { throw ClaudeError.failed("The model on this Mac didn't answer.", .noAnswer) }
            return Data(#"{"title":"On this Mac","summary":["By this Mac."],"decisions":[],"actionItems":[]}"#.utf8)
        }
        func end() async { state.withLock { $0.ended += 1 } }
        var asked: Int { state.withLock { $0.asked.count } }
    }

    /// What there is of the model on this pretended Mac.
    private struct Disk { var isDownloaded = false, deletes = 0, downloads = 0, download: @Sendable () async throws -> Void = {} }

    private let ai = AI(), model = Model(), apples = Model(isApples: true)
    private let disk = Mutex(Disk())

    private func make(provider: AssistantProvider = .claude, gemma: Bool = true, choice: String? = "gemma", appleProblem: String? = nil, memory: UInt64 = 16 << 30) -> AppModel {
        defaults.set(provider.rawValue, forKey: "provider")
        defaults.set(choice, forKey: "privateNotesModel")
        disk.withLock { $0.isDownloaded = gemma }
        let library = CallLibrary(store: FolderStore(folder: callsFolder, trash: { try FileManager.default.removeItem(at: $0) })) { [ai] in ai.find() }
        library.privateNotes.patience = .milliseconds(50)
        let engine = PrivateEngine(
            memory: { memory }, hasServer: { true }, isDownloaded: { [self] in disk.withLock { $0.isDownloaded } }, sizeOnDisk: { [self] in disk.withLock { $0.isDownloaded ? 4_590_807_392 : 0 } },
            download: { [self] _ in
                let work = disk.withLock { $0.downloads += 1; return $0.download }
                try await work()
                disk.withLock { $0.isDownloaded = true }
            }, delete: { [self] in disk.withLock { $0.isDownloaded = false; $0.deletes += 1 } },
            gemma: { [model] in model }, apple: { [apples] in apples }, appleProblem: { appleProblem })
        return AppModel(session: CallSession(library: library, translator: FakeTranslator()), library: library, privateEngine: engine, defaults: defaults)
    }

    private func say(_ text: String, _ speaker: Speaker = .them, in session: CallSession) {
        session.apply(TranscriptUpdate(text: text, isFinal: true, began: Date(), language: .english), from: speaker)
    }
    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return false
    }
    private func files(_ folder: URL) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }
    private func call(isPrivate: Bool?, _ title: String = "Old", at seconds: Double = 1000) -> SavedCall {
        var call = SavedCall(id: UUID(), title: title, appName: "Zoom", began: Date(timeIntervalSince1970: seconds), duration: 60, isHebrew: false)
        call.transcript = [.init(id: UUID(), isMe: false, time: .now, text: "The secret is out.")]
        call.isPrivate = isPrivate
        return call
    }

    // MARK: The pick

    @Test func thePickIsRememberedAndAsksForAModelOnce() async {
        let app = make(choice: nil)
        #expect(!app.showsPrivateSetup && !app.showsPrivateSettings)
        app.setup.provider = .private
        #expect(app.showsPrivateSetup && app.account == .notNeeded && app.session.startsPrivate)
        #expect(defaults.string(forKey: "provider") == "private")
        app.privateActions.useApple()
        #expect(!app.showsPrivateSetup && app.showsPrivateSettings)
        app.setup.provider = .claude
        #expect(!app.session.startsPrivate)
        app.setup.provider = .private
        #expect(!app.showsPrivateSetup)
        await app.checkAccount()
        #expect(app.account == .notNeeded && ai.asked.withLock { $0.isEmpty })
        #expect(app.preCall.problems.allSatisfy { $0 != .claudeNotInstalled && $0 != .claudeNotLoggedIn })
        #expect(make(provider: .private).session.startsPrivate)  // At the next start of Baruch.
    }

    // MARK: A private call

    @Test func aPrivateCallNeverLooksForAnAI() async throws {
        let app = make(provider: .private), session = app.session
        (session.answersAutomatically, session.looksThingsUp, session.searchesWeb) = (true, true, true)
        (session.writesBriefing, session.translatesWithAssistant, session.tellsVoicesApart) = (true, true, true)
        session.beginCall()
        say("What does it cost, and when can you start?", in: session)
        say("Let me see.", .me, in: session)
        app.liveActions.answerNow()
        app.liveActions.updateNotes()
        app.liveActions.lookUp?()
        #expect(!session.retryNotes() && session.notes == nil)
        let live = try #require(app.liveCall)
        #expect(live.privacy == .whole && !live.hasClaude && live.problems.isEmpty && app.liveActions.files == nil && app.liveActions.makePrivate == nil)
        await app.stop()
        #expect(await eventually { app.library.calls.first?.final != nil })
        let saved = try #require(app.library.calls.first)
        #expect(saved.isPrivate == true && saved.final?.summary == "By this Mac." && saved.title == "On this Mac")
        #expect(ai.count == 0)
        #expect(files(callsFolder).isEmpty && files(privateFolder) == ["\(saved.id.uuidString).baruch-private.json"])
        #expect(await eventually { model.state.withLock { $0.ended } == 1 })
    }

    @Test func aCallMadePrivateHalfwayStopsTheAI() async throws {
        let app = make(), session = app.session
        session.beginCall()
        #expect(await eventually { session.notes != nil })
        let notes = try #require(session.notes)
        say("We start on Monday.", in: session)
        await notes.updateNotes()
        session.save()
        #expect(await eventually { !files(callsFolder).isEmpty })
        #expect(app.library.calls.first?.notes.summary == "By the AI.")
        let asked = ai.asked.withLock { $0.count }
        #expect(asked > 0 && app.liveCall?.privacy == LivePrivacy.none)

        let makePrivate = try #require(app.liveActions.makePrivate)
        makePrivate()
        #expect(session.isPrivate && session.notes == nil && app.liveCall?.privacy == .since("Claude Code"))
        say("What is the secret number?", in: session)
        notes.answerNow()  // Even whoever still holds the old notes gets nowhere.
        await notes.updateNotes()
        #expect(!session.retryNotes())
        await app.stop()
        #expect(await eventually { app.library.calls.first?.final != nil })
        #expect(ai.asked.withLock { $0.count } == asked)
        let saved = try #require(app.library.calls.first)
        #expect(saved.isPrivate == true && saved.notes.summary.isEmpty && saved.final?.summary == "By this Mac.")
        #expect(files(callsFolder).isEmpty && files(privateFolder).count == 1)
    }

    /// Picking an AI for the next call changes nothing about the one going on.
    @Test func aPrivateCallCantGoBack() async throws {
        let app = make(provider: .private), session = app.session
        session.beginCall()
        say("The secret is out.", in: session)
        app.setup.provider = .claude
        await app.checkAccount()
        #expect(session.isPrivate && !session.retryNotes() && session.notes == nil)
        await app.stop()
        #expect(await eventually { app.library.calls.first?.final != nil } && ai.asked.withLock { $0.isEmpty })
        var saved = try #require(app.library.calls.first)
        saved.isPrivate = nil
        app.library.save(saved)
        #expect(app.library.calls.first?.isPrivate == true)
        session.beginCall()  // The next one has the AI again.
        #expect(await eventually { session.notes != nil } && !session.isPrivate)
        await session.stop()
    }

    // MARK: Saved calls

    @Test func theMarkIsSavedAndOldCallsHaveNone() async throws {
        #expect(try String(decoding: JSONEncoder().encode(call(isPrivate: true)), as: UTF8.self).contains(#""isPrivate":true"#))
        let old = try JSONEncoder().encode(call(isPrivate: nil))
        #expect(!String(decoding: old, as: UTF8.self).contains("isPrivate"))
        #expect(try JSONDecoder().decode(SavedCall.self, from: old).isPrivate == nil)
    }

    @Test func aPrivateCallIsNeverAnEarlierOne() {
        var call = call(isPrivate: true)
        call.final = .init(summary: "All done", decisions: [], actionItems: [])
        #expect(EarlierCall(call) == nil)
        call.isPrivate = nil
        #expect(EarlierCall(call) != nil)
    }

    @Test func aCallMadePrivateLeavesNothingInTheOtherFolder() async throws {
        let store = FolderStore(folder: callsFolder, trash: { try FileManager.default.removeItem(at: $0) })
        var one = call(isPrivate: nil)
        try await store.save(one)
        one.isPrivate = true
        try await store.save(one)
        #expect(files(callsFolder).isEmpty && files(privateFolder).count == 1)
        // As when Baruch ended between the two.
        try JSONEncoder().encode(call(isPrivate: nil)).write(to: callsFolder.appending(path: "\(one.id.uuidString).json"))
        // Not to the Trash, where an AI could read it.
        let loaded = await FolderStore(folder: callsFolder, trash: { _ in Issue.record("It went to the Trash") }).load()
        #expect(loaded.calls.map(\.id) == [one.id] && loaded.calls.first?.isPrivate == true && files(callsFolder).isEmpty)
        try await store.delete(one.id, isPrivate: true)
        #expect(files(privateFolder).isEmpty)
    }

    @Test func retryUsesTheMarkAndNotThePick() async throws {
        let app = make(), secret = call(isPrivate: true)
        model.state.withLock { $0.fails = true }
        app.library.save(secret)
        app.library.privateNotes.go()
        #expect(await eventually { app.library.failures[secret.id] != nil && app.library.writing.isEmpty })
        #expect(app.report(secret.id)?.state == .failed(.notesFailed("The model on this Mac didn't answer.")))
        #expect(model.asked == 2)
        app.library.privateNotes.go()  // Only the user tries it again.
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.asked == 2)
        model.state.withLock { $0.fails = false }
        app.reportActions(secret.id).retry()  // With Claude Code picked.
        #expect(await eventually { app.library.call(secret.id)?.final?.summary == "By this Mac." })
        #expect(ai.count == 0)
        await app.library.writeNotes(for: secret.id)
        #expect(ai.count == 0)
    }

    // MARK: When the notes are written

    @Test func notesWaitForTheDownloadAlsoAfterAQuit() async throws {
        let first = make(provider: .private, gemma: false)
        disk.withLock { $0.download = { try await Task.sleep(for: .seconds(60)) } }
        first.downloadGemma()
        #expect(await eventually { disk.withLock { $0.downloads } == 1 })
        let secret = call(isPrivate: true)
        first.library.save(secret)
        first.library.privateNotes.go()
        #expect(first.report(secret.id)?.state == .waiting(.init(text: "This Mac writes the notes when the model is downloaded.", needsModel: true)))
        #expect(await eventually { files(privateFolder).count == 1 })
        first.willQuit()

        let second = make(provider: .private, gemma: false)
        disk.withLock { $0.download = {} }
        await second.open()  // Goes on with the download by itself.
        #expect(await eventually { second.library.call(secret.id)?.final != nil })
        #expect(disk.withLock { $0.downloads } == 2)
        #expect(model.asked == 1)
        #expect(ai.count == 0)
    }

    @Test func aDownloadThatFailsCanBeTriedAgain() async throws {
        let app = make(provider: .private, gemma: false, choice: nil)
        disk.withLock { $0.download = { throw URLError(.networkConnectionLost) } }
        app.privateActions.download()
        #expect(await eventually { if case .failed = app.gemma { true } else { false } } && app.modelForPrivateNotes == nil)
        disk.withLock { $0.download = {} }
        app.privateActions.download()
        #expect(await eventually { app.gemma == .done } && app.modelForPrivateNotes != nil)
    }

    @Test func theModelNeverRunsDuringACall() async throws {
        let app = make(provider: .private), secret = call(isPrivate: true)
        model.state.withLock { $0.waits = true }
        app.library.save(secret)
        app.library.privateNotes.go()
        #expect(await eventually { model.asked == 1 })
        app.session.takesNotes = false
        app.session.beginCall()
        #expect(await eventually { app.library.writing.isEmpty && model.state.withLock { $0.ended } == 1 })
        app.library.privateNotes.go()
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.asked == 1 && app.library.failures.isEmpty)
        model.state.withLock { $0.waits = false }
        await app.session.stop()
        #expect(await eventually { app.library.call(secret.id)?.final != nil } && model.asked == 2)
    }

    /// Before the speech models are loaded, the model for the notes is gone.
    @Test func aCallWaitsUntilTheModelIsGone() async throws {
        let app = make(provider: .private)
        model.state.withLock { $0.waits = true }
        app.library.save(call(isPrivate: true))
        app.library.privateNotes.go()
        #expect(await eventually { model.asked == 1 })
        try await app.library.privateNotes.makeRoom()
        #expect(model.state.withLock { $0.ended } == 1 && app.library.privateNotes.current == nil)
        app.library.privateNotes.go()
        #expect(app.library.privateNotes.current == nil)
    }

    @Test func failuresInTwoRunsAreEnough() async throws {
        model.state.withLock { $0.fails = true }
        let secret = call(isPrivate: true)
        func run() async throws -> AppModel {
            let app = make(provider: .private)
            await app.library.load()
            if app.library.calls.isEmpty { app.library.save(secret) }
            app.library.privateNotes.go()
            _ = await eventually { app.library.failures[secret.id] != nil && app.library.writing.isEmpty && app.library.privateNotes.current == nil }
            try await Task.sleep(for: .milliseconds(100))
            return app
        }
        #expect(try await run().library.call(secret.id)?.privateFailures == 1 && model.asked == 2)
        #expect(try await run().library.call(secret.id)?.privateFailures == 2 && model.asked == 4)
        let app = try await run()
        #expect(model.asked == 4 && app.report(secret.id)?.state == .failed(.notesFailed("The model on this Mac failed several times.")))
        model.state.withLock { $0.fails = false }
        app.reportActions(secret.id).retry()
        #expect(await eventually { app.library.call(secret.id)?.final != nil })
        #expect(app.library.call(secret.id)?.privateFailures == nil && model.state.withLock { $0.asked.map(\.attempt) } == [0, 1, 2, 3, 4])
    }

    /// As the phone keeps them: all in one folder, with their mark.
    @Test func thePhoneKeepsTheMarkInItsOneFolder() async throws {
        let store = FolderStore(folder: callsFolder, trash: { try FileManager.default.removeItem(at: $0) }, keepsPrivateApart: false), secret = call(isPrivate: true)
        try await store.save(secret)
        #expect(files(callsFolder) == ["\(secret.id.uuidString).json"] && files(privateFolder).isEmpty)
        let library = CallLibrary(store: store) { [ai] in ai.find() }
        await library.load()
        library.rename(secret.id, to: "Renamed")
        #expect(await eventually { (try? String(contentsOf: callsFolder.appending(path: "\(secret.id.uuidString).json"), encoding: .utf8))?.contains("Renamed") == true })
        let after = try #require(await store.load().calls.first)
        #expect(after.isPrivate == true && EarlierCall(after) == nil)
        await library.writeNotes(for: secret.id)
        #expect(ai.count == 0)
        try await store.delete(secret.id, isPrivate: true)
        #expect(files(callsFolder).isEmpty)
    }

    @Test func withoutAModelThereIsOnlyTheTranscript() {
        let app = make(provider: .private, gemma: false, choice: "apple", appleProblem: "Apple Intelligence is off."), secret = call(isPrivate: true)
        app.library.save(secret)
        app.library.privateNotes.go()
        #expect(app.report(secret.id)?.state == .waiting(.init(text: "There is only the transcript. Apple Intelligence is off.", needsModel: true)))
        #expect(model.asked == 0 && apples.asked == 0)
    }

    @Test func deletingTheModelGoesOverToApples() async {
        let app = make(provider: .private)
        #expect(app.privateSetup.sizeOnDisk == 4_590_807_392)
        app.privateActions.delete()
        #expect(await eventually { disk.withLock { $0.deletes } == 1 })
        #expect(app.privateSetup.choice == .apple && app.privateSetup.sizeOnDisk == 0 && app.gemma == .notStarted)
    }

    // MARK: Notes by Apple's model

    private static let warning = "Apple's model on this Mac wrote these notes. They may contain mistakes, so check the transcript."

    /// Has the picked model write the notes of a private call.
    private func written(in app: AppModel) async -> SavedCall? {
        let secret = call(isPrivate: true)
        app.library.save(secret)
        app.library.privateNotes.go()
        #expect(await eventually { app.library.call(secret.id)?.final != nil && app.library.privateNotes.current == nil })
        return app.library.call(secret.id)
    }
    private func isWarned(_ call: SavedCall) -> [Bool] {
        [call.markdown, call.markdownInSwift, call.plainText, call.plainTextInSwift, call.html.replacingOccurrences(of: "&#39;", with: "'"), call.htmlInSwift,
         call.email?.absoluteString.removingPercentEncoding ?? ""].map { $0.contains(Self.warning) }
    }

    @Test func notesByApplesModelAreWarnedAbout() async throws {
        let app = make(provider: .private, gemma: false, choice: "apple"), written = try #require(await written(in: app))
        #expect(apples.asked == 1 && model.asked == 0 && written.isByApple)
        #expect(app.report(written.id)?.isByApple == true && app.report(written.id)?.summary == "By this Mac.")
        #expect(isWarned(written) == Array(repeating: true, count: 7))
        for text in [written.markdown, written.plainText, written.html, app.reportActions(written.id).shared()] {
            let warning = try #require(text.range(of: "check the transcript.")), summary = try #require(text.range(of: "By this Mac."))
            #expect(warning.upperBound < summary.lowerBound)
        }

        // It is about these notes: neither the pick, a new name, another copy of Baruch nor a restart changes it.
        app.choosePrivateModel(.gemma)
        app.library.rename(written.id, to: "Renamed")
        #expect(await eventually { (try? String(contentsOf: self.privateFolder.appending(path: "\(written.id.uuidString).baruch-private.json"), encoding: .utf8))?.contains("Renamed") == true })
        #expect(app.library.current(written.id)?.isByApple == true)
        let again = make(provider: .private)
        await again.library.load()
        #expect(again.library.call(written.id)?.title == "Renamed" && again.report(written.id)?.isByApple == true)
    }

    /// A copy that has the notes only in memory gives them back to the file with their mark.
    @Test func theWarningIsKeptWhenTheFileLacksTheNotes() async throws {
        let app = make(provider: .private, gemma: false, choice: "apple"), written = try #require(await written(in: app))
        var older = written
        older.final = nil
        let store = FolderStore(folder: callsFolder, trash: { try FileManager.default.removeItem(at: $0) })
        #expect(await eventually { (try? store.read(written.id))??.final != nil })
        try await store.save(older)
        #expect(app.library.current(written.id)?.isByApple == true)
    }

    @Test func notesByAnythingElseAreNot() async throws {
        let app = make(provider: .private), written = try #require(await written(in: app))
        #expect(model.asked == 1 && apples.asked == 0 && written.final?.isByApple == nil && app.report(written.id)?.isByApple == false)
        #expect(isWarned(written) == Array(repeating: false, count: 7))
        #expect(try !String(decoding: JSONEncoder().encode(written), as: UTF8.self).contains("isByApple"))

        // Notes from before the mark, and a call that isn't private whatever its file says.
        #expect(try !JSONDecoder().decode(SavedCall.self, from: JSONEncoder().encode(written)).isByApple)
        var open = call(isPrivate: nil)
        open.final = .init(summary: "Open.", decisions: [], actionItems: [], isByApple: true)
        app.library.save(open)
        #expect(app.report(open.id)?.isByApple == false && isWarned(open) == Array(repeating: false, count: 7))
    }

    /// Apple's notes are gone for a while, such as when they are to be written again: the new ones say who wrote them.
    @Test func newNotesByGemmaHaveNoWarning() async throws {
        let app = make(provider: .private, choice: "apple")
        var written = try #require(await written(in: app))
        #expect(written.isByApple)
        written.final = nil
        app.library.save(written)
        app.choosePrivateModel(.gemma)
        app.library.privateNotes.retry(written.id)
        #expect(await eventually { app.library.call(written.id)?.final != nil })
        #expect(model.asked == 1 && app.report(written.id)?.isByApple == false)
    }

    @Test func theWarningIsInTheLanguageOfTheNotes() {
        let all: [NotesLanguage] = [.english, .hebrew, .german, .french, .spanish, .russian, .portuguese, .japanese, .korean, .chinese, .simplifiedChinese, .italian]
        #expect(Set(all.map(CallWords.byApple)).count == all.count && CallWords.byApple(.english) == Self.warning)
        for language in all {
            var saved = call(isPrivate: true)
            (saved.language, saved.final) = (language, .init(summary: "Short.", decisions: [], actionItems: [], isByApple: true))
            #expect(CallWords.byApple(language).contains("Apple") && CallWords.byApple(language).contains("Mac"))
            #expect(saved.plainText.contains(CallWords.byApple(language)) && saved.markdown.contains(CallWords.byApple(language)))
        }
    }

    @Test func settingsSayWhichModelWritesTheNotes() async {
        let app = make(provider: .private, choice: "apple")
        #expect(app.gemma == .done && app.privateSetup.canSwitchToGemma)
        #expect(app.privateSetup.status.hasPrefix("Apple's built-in model writes them on this Mac. Gemma 4 is more reliable, and is here already"))
        app.privateActions.download()
        #expect(app.privateSetup.choice == .gemma && !app.privateSetup.canSwitchToGemma && disk.withLock { $0.downloads } == 0)
        #expect(app.privateSetup.status.hasPrefix("Gemma 4 writes them on this Mac."))
        #expect(app.modelForPrivateNotes?.isApples == false)
        #expect(!PrivateEngine().gemma().isApples && PrivateEngine().apple().isApples)
        for setup in [PrivateSetup(choice: .apple), PrivateSetup(choice: .apple, canDownload: false, gemmaProblem: "Too small.")] {
            #expect(setup.status.contains("Gemma 4") && setup.status.contains("more reliable") && !setup.canSwitchToGemma)
        }
    }

    /// With Private picked, a call that isn't private gets no notes, and is told what to do about it.
    @Test func otherCallsNeedAnAIToBePicked() async throws {
        #expect(AssistantProvider.allCases.filter { $0.command == nil } == [.private])
        #expect(throws: AppModel.needsAnAI) { try AppModel.program(of: .private) }
        #expect(try AppModel.program(of: .claude) == .claude)
        defaults.set("private", forKey: "provider")
        let library = CallLibrary(store: nil) { throw AppModel.needsAnAI }, open = call(isPrivate: nil)
        let app = AppModel(session: CallSession(library: library, translator: FakeTranslator()), library: library, defaults: defaults)
        library.save(open)
        await library.writeNotes(for: open.id)
        #expect(app.report(open.id)?.state == .failed(.notesFailed("Private is picked for new calls, and this call isn't private. Pick an AI on the new call screen, then try again.")))
    }

    // MARK: Two copies of Baruch with the same calls

    private func saved(_ id: UUID) throws -> SavedCall? { try FolderStore(folder: callsFolder).read(id) }

    /// The second reads the call while it goes on, so what it has is short.
    @Test func aCallInAnotherCopyIsLeftAloneAndLosesNothing() async throws {
        let first = make(provider: .private, choice: nil)  // Without a model, so that the second one writes.
        first.session.beginCall()
        say("The first words.", in: first.session)
        first.session.save()
        let id = try #require(first.library.calls.first?.id)

        let second = make(provider: .private)
        await second.library.load()
        #expect(second.library.call(id)?.transcript.count == 1)
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.asked == 0 && second.library.privateNotes.waitsForAnother)
        #expect(second.report(id)?.state == .waiting(.init(text: "Another open copy of Baruch has a call or is writing notes. These come after it.")))
        second.library.rename(id, to: "Renamed there")

        say("The last words.", in: first.session)
        await first.stop()
        #expect(await eventually { second.library.call(id)?.final != nil })
        let after = try #require(try saved(id))
        #expect(after.transcript.map(\.text) == ["The first words.", "The last words."] && after.final?.summary == "By this Mac." && after.privateFailures == nil)
        #expect(model.state.withLock { $0.asked.first?.prompt.contains("The last words.") } == true)
        #expect(second.library.call(id)?.transcript.count == 2)
    }

    /// What another copy changed while these notes were written stays, and a call it deleted doesn't come back.
    @Test func onlyTheNotesAndTheTitleAreAdded() async throws {
        let app = make(provider: .private), one = call(isPrivate: true, "One", at: 2), two = call(isPrivate: true, "Two", at: 1)
        model.state.withLock { $0.waits = true }
        app.library.save(one)
        app.library.save(two)
        app.library.privateNotes.go()
        #expect(await eventually { model.asked == 1 })
        let other = FolderStore(folder: callsFolder, trash: { try FileManager.default.removeItem(at: $0) })
        var longer = try #require(try saved(one.id))
        longer.transcript.append(.init(id: UUID(), isMe: true, time: .now, text: "Said later."))
        try other.save(longer)
        try other.delete(two.id, isPrivate: true)
        model.state.withLock { $0.waits = false }
        #expect(await eventually { app.library.call(one.id)?.final != nil && app.library.call(two.id) == nil })
        #expect(try saved(one.id)?.transcript.count == 2 && saved(one.id)?.final != nil && saved(two.id) == nil && model.asked == 1)
        app.library.rename(one.id, to: "New")
        #expect(try saved(one.id)?.transcript.count == 2 && saved(one.id)?.title == "New")
    }

    /// Its speech models need the memory, whichever copy the model for the notes belongs to.
    @Test func aCallInAnotherCopyStopsTheModel() async throws {
        let writing = make(provider: .private), calling = make(provider: .private), secret = call(isPrivate: true)
        model.state.withLock { $0.waits = true }
        writing.library.save(secret)
        writing.library.privateNotes.go()
        #expect(await eventually { model.asked == 1 })
        try await calling.library.privateNotes.makeRoom()
        #expect(model.state.withLock { $0.ended } == 1)
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.asked == 1 && writing.library.failures.isEmpty)
        #expect(try saved(secret.id)?.privateFailures == nil)
        model.state.withLock { $0.waits = false }
        calling.library.privateNotes.isHeld = false
        #expect(await eventually { writing.library.call(secret.id)?.final != nil })
    }

    @Test func anUnreadablePrivateCallKeepsWhatElseThereIs() async throws {
        let store = FolderStore(folder: callsFolder, trash: { try FileManager.default.removeItem(at: $0) }), old = call(isPrivate: nil)
        try store.save(old)
        try FileManager.default.createDirectory(at: privateFolder, withIntermediateDirectories: true)
        try Data("half of it".utf8).write(to: privateFolder.appending(path: "\(old.id.uuidString).baruch-private.json"))
        let loaded = await store.load()
        #expect(files(callsFolder).isEmpty && files(privateFolder).count == 2)
        // Shown as it was, it would be one for the AI.
        #expect(loaded.calls.isEmpty && loaded.problem == "1 saved call couldn't be read. Nothing was deleted: the files are in \(privateFolder.path).")
    }

    /// As when a second copy went on with the call that was made private here. What only that one has is kept where no AI gets to it.
    @Test func whatOnlyTheOldFileHasIsKeptAsPrivate() async throws {
        let store = FolderStore(folder: callsFolder, trash: {
            // It is also asked for the name that isn't there.
            #expect($0.lastPathComponent.hasSuffix(".baruch-private.json") || !FileManager.default.fileExists(atPath: $0.path))
            try FileManager.default.removeItem(at: $0)
        })
        let one = call(isPrivate: true), other = call(isPrivate: true, "Other"), name = one.id.uuidString
        try store.save(one)
        try store.save(other)
        try FileManager.default.createDirectory(at: callsFolder, withIntermediateDirectories: true)
        func leave(_ text: String) throws {
            var old = one
            old.isPrivate = nil
            old.transcript.append(.init(id: UUID(), isMe: true, time: .now, text: text))
            try JSONEncoder().encode(old).write(to: callsFolder.appending(path: "\(name).json"))
        }
        func older(_ number: Int) throws -> SavedCall { try JSONDecoder().decode(SavedCall.self, from: Data(contentsOf: privateFolder.appending(path: "\(name).older-\(number).baruch-private.json"))) }

        try leave("Only here.")
        let app = make(provider: .private, gemma: false)
        await app.library.load()
        #expect(files(callsFolder).isEmpty && files(privateFolder).count == 3 && app.library.calls.count == 2 && app.library.problem == nil)
        app.library.rename(one.id, to: "New")
        app.library.setPrivateFailures(of: one.id, to: 1)
        #expect(try older(1).transcript.last?.text == "Only here." && saved(one.id)?.title == "New")
        // One that comes later, as a call is saved: the first stays as it is.
        try leave("Later.")
        app.library.rename(one.id, to: "Newer")
        #expect(try older(1).transcript.last?.text == "Only here." && older(2).transcript.last?.text == "Later." && files(callsFolder).isEmpty)
        // One that can't be read may have anything in it.
        try Data("half of it".utf8).write(to: callsFolder.appending(path: "\(name).json"))
        #expect(await store.load().calls.count == 2)
        #expect(files(callsFolder).isEmpty && files(privateFolder).count == 5)
        try leave("Last.")
        try store.delete(one.id, isPrivate: true)
        #expect(files(callsFolder).isEmpty && files(privateFolder) == ["\(other.id.uuidString).baruch-private.json"])
    }

    @Test func whatCantBeMovedStays() async throws {
        let store = FolderStore(folder: callsFolder, trash: { try FileManager.default.removeItem(at: $0) }), manager = FileManager.default
        var one = call(isPrivate: true)
        try store.save(one)
        one.isPrivate = nil
        one.transcript.append(.init(id: UUID(), isMe: true, time: .now, text: "Only here."))
        try manager.createDirectory(at: callsFolder, withIntermediateDirectories: true)
        try JSONEncoder().encode(one).write(to: callsFolder.appending(path: "\(one.id.uuidString).json"))
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: privateFolder.path)
        let loaded = await store.load()
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: privateFolder.path)
        #expect(files(callsFolder).count == 1 && files(privateFolder).count == 1 && loaded.calls.count == 1 && loaded.calls.first?.isPrivate == true)
    }

    /// The published app looks at nothing before it saves. Opened during a call here, it has only the beginning.
    @Test func aShorterVersionFromAnEarlierBaruchIsntTaken() async throws {
        let app = make(), store = FolderStore(folder: callsFolder, trash: { try FileManager.default.removeItem(at: $0) }), short = call(isPrivate: nil)
        var whole = short
        whole.transcript.append(.init(id: UUID(), isMe: true, time: .now, text: "Said later."))
        whole.duration = 120
        app.library.save(whole)
        try store.save(short)
        app.library.rename(whole.id, to: "New")
        #expect(try saved(whole.id)?.transcript.count == 2 && saved(whole.id)?.title == "New")
        // A private one is taken all the same, and there is no way back from it.
        var hidden = short
        hidden.isPrivate = true
        try store.save(hidden)
        #expect(app.library.current(whole.id)?.isPrivate == true && app.library.call(whole.id)?.isPrivate == true)
        try FileManager.default.removeItem(at: privateFolder)
        whole.duration = 180
        try store.save(whole)
        #expect(app.library.current(whole.id)?.isPrivate == true && app.library.call(whole.id)?.transcript.count == 2)
        await app.library.writeNotes(for: whole.id)
        #expect(ai.count == 0)
    }

    /// Lines that were echoes are taken out, so the one with more of them can be the older.
    @Test func theFinishedCallIsTakenAlsoWithFewerLines() async throws {
        let app = make(), store = FolderStore(folder: callsFolder, trash: { try FileManager.default.removeItem(at: $0) })
        var early = call(isPrivate: nil), done = early
        early.transcript.append(.init(id: UUID(), isMe: true, time: .now, text: "An echo."))
        app.library.save(early)
        done.duration = 120
        done.final = .init(summary: "All of it.", decisions: [], actionItems: [])
        try store.save(done)
        app.library.rename(early.id, to: "New")
        #expect(try saved(early.id)?.transcript.count == 1 && saved(early.id)?.final?.summary == "All of it." && saved(early.id)?.title == "New")
        await app.library.writeNotes(for: early.id)
        #expect(ai.count == 0)
    }

    /// As when the published app renames a call that it read before the notes were there. Nobody has to save it here to get them back.
    @Test(arguments: [nil, true]) func finalNotesAreNeverLost(isPrivate: Bool?) async throws {
        let app = make(), store = FolderStore(folder: callsFolder, trash: { try FileManager.default.removeItem(at: $0) })
        var without = call(isPrivate: isPrivate, "Zoom call"), with = without
        with.final = .init(summary: "All of it.", decisions: [], actionItems: [])
        with.title = "Launch"
        app.library.save(with)
        without.title = "Renamed there"
        try store.save(without)
        app.library.current(with.id)
        #expect(try saved(with.id)?.final?.summary == "All of it." && saved(with.id)?.title == "Renamed there")
        // And the other way round: they came from there.
        let other = make()
        other.library.save(without)
        try store.save(with)
        #expect(other.library.current(with.id)?.final != nil && other.library.current(with.id)?.title == "Launch")
        #expect(try saved(with.id)?.final != nil)
    }

    /// What the AI wrote before a call was made private doesn't come back from a copy that still has it.
    @Test func aCallMadePrivateElsewhereIsTakenAsItIs() async throws {
        let app = make(), store = FolderStore(folder: callsFolder, trash: { try FileManager.default.removeItem(at: $0) })
        var open = call(isPrivate: nil), hidden = open
        open.final = .init(summary: "By the AI.", decisions: [], actionItems: [])
        app.library.save(open)
        hidden.isPrivate = true
        try store.save(hidden)
        #expect(app.library.current(open.id)?.isPrivate == true && app.library.call(open.id)?.final == nil)
        #expect(try saved(open.id)?.final == nil && files(callsFolder).isEmpty)
    }

    /// Another copy deleted the private one, and an earlier Baruch, which doesn't know the mark, saved the call again.
    @Test func aCallAnEarlierBaruchSavedAgainIsPrivateAtOnce() async throws {
        let app = make(), secret = call(isPrivate: true)
        app.library.save(secret)
        #expect(files(privateFolder).count == 1)
        try FileManager.default.removeItem(at: privateFolder)
        var open = secret
        open.isPrivate = nil
        try FolderStore(folder: callsFolder).save(open)
        #expect(files(callsFolder).count == 1 && files(privateFolder).isEmpty)
        #expect(app.library.current(secret.id)?.isPrivate == true)
        #expect(files(callsFolder).isEmpty && files(privateFolder) == ["\(secret.id.uuidString).baruch-private.json"])
        #expect(try saved(secret.id)?.isPrivate == true)
    }

    /// The disk was full when the call was made private, so there is only its file from before.
    @Test(arguments: ["it can be renamed", "it can only go", "it can't go"]) func aDeletedPrivateCallIsNeverOpenInTheTrash(_ what: String) async throws {
        let trashed = Mutex<[String]>([]), manager = FileManager.default
        let store = FolderStore(folder: callsFolder, trash: { url in
            guard FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileNoSuchFile) }
            trashed.withLock { $0.append(url.lastPathComponent) }
            throw CocoaError(.fileWriteUnknown)  // So that what would be in the Trash can be looked at.
        })
        let library = CallLibrary(store: store) { throw ClaudeError.notInstalled }
        var one = call(isPrivate: nil)
        library.save(one)
        try Data().write(to: privateFolder)  // Nothing can be written there.
        one.isPrivate = true
        library.save(one)
        #expect(library.isUnsaved(one.id) && files(callsFolder).count == 1)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: callsFolder.path) }
        switch what {
        case "it can be renamed":
            try manager.removeItem(at: privateFolder)
            // The Trash refuses it here: then it is still there, as a private call.
            #expect(library.delete([one.id]).kept == [one.id])
            #expect(trashed.withLock { $0 } == ["\(one.id.uuidString).baruch-private.json"] && files(callsFolder).isEmpty)
            let again = await store.load().calls
            #expect(again.map(\.id) == [one.id] && again.first?.isPrivate == true)
        case "it can only go":
            #expect(library.delete([one.id]).kept.isEmpty && library.calls.isEmpty)
            #expect(files(callsFolder).isEmpty && trashed.withLock { $0.isEmpty })
        default:
            try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: callsFolder.path)
            let (kept, why) = library.delete([one.id])
            #expect(kept == [one.id] && why != nil && files(callsFolder).count == 1 && trashed.withLock { $0.isEmpty })
        }
    }

    /// An AI could still read the old file, so the call doesn't count as saved, the user is told, and it is tried again.
    @Test func anOldFileThatCantGoIsAnError() async throws {
        let trashed = Mutex<[String]>([]), manager = FileManager.default
        let library = CallLibrary(store: FolderStore(folder: callsFolder, trash: { url in
            trashed.withLock { $0.append(url.lastPathComponent) }
            try FileManager.default.removeItem(at: url)
        })) { throw ClaudeError.notInstalled }
        var one = call(isPrivate: nil)
        library.save(one)
        func close(_ isClosed: Bool) throws { try manager.setAttributes([.posixPermissions: isClosed ? 0o500 : 0o700], ofItemAtPath: callsFolder.path) }
        try close(true)
        defer { try? close(false) }
        one.isPrivate = true
        one.transcript.append(.init(id: UUID(), isMe: true, time: .now, text: "The rest."))
        library.save(one)
        #expect(library.isUnsaved(one.id) && library.problem?.hasPrefix("This call couldn't be saved: ") == true && library.problem?.contains("\(one.id.uuidString).json") == true)
        #expect(try saved(one.id)?.transcript.count == 2 && files(callsFolder).count == 1)
        // It isn't put in the Trash under its open name either.
        #expect(library.delete([one.id]).kept == [one.id] && files(callsFolder).count == 1 && files(privateFolder).count == 1 && trashed.withLock { $0.isEmpty })
        try close(false)
        library.saveAgain()
        #expect(!library.hasUnsaved && library.problem == nil && files(callsFolder).isEmpty && files(privateFolder).count == 1)
        #expect(try saved(one.id)?.transcript.count == 2 && saved(one.id)?.isPrivate == true)
    }

    @Test func withoutAFreeNameTheOldFileStays() throws {
        let store = FolderStore(folder: callsFolder, trash: { try FileManager.default.removeItem(at: $0) })
        var one = call(isPrivate: nil)
        one.transcript.append(.init(id: UUID(), isMe: true, time: .now, text: "Only here."))
        try store.save(one)
        try FileManager.default.createDirectory(at: privateFolder, withIntermediateDirectories: true)
        for number in 1...100 { try Data("x".utf8).write(to: privateFolder.appending(path: "\(one.id.uuidString).older-\(number).baruch-private.json")) }
        one.isPrivate = true
        one.transcript.removeLast()
        #expect(throws: CocoaError.self) { try store.save(one) }
        #expect(files(callsFolder).count == 1 && files(privateFolder).count == 101)
    }

    /// Also for calls that aren't private: a second copy has the call as it was when it started.
    @Test func aRenameOrRetryElsewhereLosesNothing() async throws {
        let app = make(), one = call(isPrivate: nil)
        app.library.save(one)
        let other = FolderStore(folder: callsFolder, trash: { try FileManager.default.removeItem(at: $0) })
        var longer = one
        longer.transcript.append(.init(id: UUID(), isMe: true, time: .now, text: "Said later.", name: "Speaker 1"))
        try other.save(longer)
        app.library.rename(one.id, to: "New")
        #expect(try saved(one.id)?.transcript.count == 2 && saved(one.id)?.title == "New")
        longer.transcript.append(.init(id: UUID(), isMe: false, time: .now, text: "And the end."))
        try other.save(longer)
        await app.library.writeNotes(for: one.id)
        #expect(try saved(one.id)?.transcript.count == 3 && saved(one.id)?.final?.summary == "By the AI.")
        #expect(ai.asked.withLock { $0.last?.contains("And the end.") } == true)
        // Without its file, a private call was deleted. Another one is saved again, as always.
        try other.delete(one.id, isPrivate: true)
        app.library.rename(one.id, to: "Newer")
        #expect(try saved(one.id)?.title == "Newer")
    }

    /// Such as in a folder that can't be written to. The call begins at once, and the notes are written.
    @Test func withoutLocksNothingWaits() async throws {
        let app = make(provider: .private), secret = call(isPrivate: true)
        app.library.save(secret)
        // Folders can't be opened as a lock.
        for name in ["call.lock", "notes.lock"] { try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true) }
        let start = ContinuousClock.now
        try await app.library.privateNotes.makeRoom()
        #expect(ContinuousClock.now - start < .seconds(5))
        app.library.privateNotes.isHeld = false
        #expect(await eventually { app.library.call(secret.id)?.final != nil })
    }

    // MARK: What the Mac can take

    /// Another copy downloaded it, so this one says that it is ready before it was asked for.
    @Test func doneChoosesTheModelThatIsThere() async {
        let app = make(provider: .claude, choice: nil)
        app.setup.provider = .private
        #expect(app.showsPrivateSetup && app.gemma == .done && app.privateSetup.choice == nil)
        app.privateActions.close()
        #expect(!app.showsPrivateSetup && app.privateSetup.choice == .gemma && app.modelForPrivateNotes != nil)
        app.setup.provider = .claude
        app.setup.provider = .private
        #expect(!app.showsPrivateSetup)
    }

    @Test func gemmaNeeds16GB() async throws {
        let app = make(provider: .private, memory: 8 << 30), problem = "Gemma 4 needs a Mac with at least 16 GB of memory, and this one has 8 GB."
        #expect(app.privateSetup.gemmaProblem == problem && !app.privateSetup.canDownload && app.modelForPrivateNotes == nil)
        let secret = call(isPrivate: true)
        app.library.save(secret)
        app.library.privateNotes.go()
        #expect(app.report(secret.id)?.state == .waiting(.init(text: "There is only the transcript. \(problem)", needsModel: true)) && model.asked == 0)
        disk.withLock { $0.isDownloaded = false }
        defaults.set(true, forKey: "privateNotesModelIsWanted")
        await app.open()
        #expect(disk.withLock { $0.downloads } == 0)
        #expect(make(provider: .private, memory: 16 << 30).modelForPrivateNotes != nil)
    }

    /// The Mac may run out of memory and end Baruch, which can say nothing any more. Quitting is no failure.
    @Test func aTryThatNeverEndsCounts() async throws {
        let app = make(provider: .private), secret = call(isPrivate: true)
        model.state.withLock { $0.waits = true }
        app.library.save(secret)
        app.library.privateNotes.go()
        #expect(await eventually { model.asked == 1 })
        #expect(try saved(secret.id)?.privateFailures == 1)
        app.willQuit()
        #expect(try saved(secret.id)?.privateFailures == nil)
    }

    @Test func aDownloadTheUserCancelledStaysCancelled() async throws {
        disk.withLock { $0.download = { try await Task.sleep(for: .seconds(60)) } }
        let first = make(provider: .private, gemma: false)
        first.privateActions.download()
        #expect(await eventually { disk.withLock { $0.downloads } == 1 })
        first.privateActions.cancelDownload()
        await make(provider: .private, gemma: false).open()
        try await Task.sleep(for: .milliseconds(100))
        #expect(disk.withLock { $0.downloads } == 1)
        // One that an error stopped goes on.
        disk.withLock { $0.download = { throw URLError(.networkConnectionLost) } }
        first.privateActions.download()
        #expect(await eventually { if case .failed = first.gemma { true } else { false } })
        await make(provider: .private, gemma: false).open()
        #expect(await eventually { disk.withLock { $0.downloads } == 3 })
    }

    @Test func aModelDeletedInAnotherCopyIsntUsedOrDownloadedAgain() async throws {
        let app = make(provider: .private), secret = call(isPrivate: true)
        #expect(app.gemma == .done && app.modelForPrivateNotes != nil)
        disk.withLock { $0.isDownloaded = false }
        #expect(app.gemma == .notStarted && app.modelForPrivateNotes == nil)
        app.library.save(secret)
        app.library.privateNotes.go()
        await app.open()
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.asked == 0 && disk.withLock { $0.downloads } == 0)
        app.privateActions.download()  // The user may.
        #expect(await eventually { app.library.call(secret.id)?.final != nil })
    }
}
