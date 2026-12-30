@testable import BaruchCore
import BaruchBlood
import BaruchNotes
@testable import BaruchUI
import AVFoundation
import Foundation
import OSLog
import Synchronization
import Testing
@testable import BaruchKit

/// Hebrew that is still being spoken is only for the eyes.
@MainActor @Suite(.enabled(if: usesBlood)) struct DraftTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "baruch-tests-\(UUID().uuidString)")

    /// Writes what it is told to into `asked`, beside it.
    private static let script = """
        #!/bin/sh
        if [ "$1" = auth ]; then echo '{"loggedIn":true,"email":"dana@example.com"}'; exit; fi
        asked="$(dirname "$0")/asked"
        echo "$@" >> "$asked"
        cat >> "$asked"
        cat <<'END'
        {"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"About 340 people."}}}
        {"type":"result","is_error":false,"result":"About 340 people.","structured_output":{"summary":"Beta went well.","decisions":["Ship it"],"followUps":["Who signs off?"],"actionItems":[{"task":"Send the plan"}],"lookUp":true,"query":"beta","place":"web","facts":[]}}
        END
        """

    fileprivate final class Engine: HebrewDrafts.Engine {
        func feed(_ buffer: AVAudioPCMBuffer) {}
        func finish() {}
        func cancel() {}
    }

    /// One side: its draft, and its lines as the transcriber hands them on.
    final class Side: Sendable {
        let drafts: HebrewDrafts
        let onUpdate: @Sendable (TranscriptUpdate) -> Void
        private let onHeard = OnHeard()
        private let end = Mutex(0)

        @MainActor init(_ speaker: Speaker, of session: CallSession) {
            let hearing = session.hearing(speaker)
            onUpdate = hearing.onUpdate
            drafts = HebrewDrafts(blood: try? BloodDrafts(), start: { [onHeard] language, listened, heard in
                // The English engine finds nothing, so it is Hebrew.
                if language == .hebrew { onHeard.set(heard) } else { listened(.infinity) }
                return Engine()
            }, onDraft: hearing.onDraft)
            drafts.speaks(hebrew: true)
        }

        private final class OnHeard: Sendable {
            private let now = Mutex<(@Sendable (Heard) -> Void)?>(nil)
            func set(_ heard: @escaping @Sendable (Heard) -> Void) { now.withLock { $0 = heard } }
            func take() -> (@Sendable (Heard) -> Void)? { now.withLock { heard in defer { heard = nil }; return heard } }
        }

        /// Someone begins to speak, and the engine writes this.
        func draft(_ text: String) async throws {
            let from = end.withLock { $0 }
            drafts.hear([Float](repeating: 0.1, count: 16_000), from: from)
            for _ in 0..<200 {
                if let heard = onHeard.take() { return heard(Heard(pieces: [.init(text: text, start: 0)], isFinal: false)) }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("No engine began")
        }

        /// The clip is done, and this is its line.
        func line(_ text: String) {
            drafts.cut()
            let through = end.withLock { end in end += 16_000; return end }
            drafts.settle(through: through, hasLine: !text.isEmpty)
            onUpdate(.init(text: text, isFinal: true, began: Date() - 1, ended: Date(), language: .hebrew))
        }
    }

    private func eventually(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<200 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return false
    }

    /// Plays a whole call with one word that is only ever in drafts, does all that can be done in it, and looks for the word
    /// everywhere else. What is reported about a call is looked at in `CallSessionTests.whatIsToldAboutACallHasNothingThatWasSaid`:
    /// two tests can't listen to that at once.
    @Test func aDraftNeverGetsAnywhereButTheScreen() async throws {
        let secret = "זנזיבר", began = Date()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let program = folder.appending(path: "claude"), asked = folder.appending(path: "asked"), calls = folder.appending(path: "Calls")
        try Self.script.write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        let library = CallLibrary(store: FolderStore(folder: calls)) { ClaudeCLI(executable: program, environment: ["HOME": "/nowhere"]) }
        let translator = FakeTranslator(), session = CallSession(library: library, translator: translator)
        let model = AppModel(session: session, library: library)
        (session.translatesWithAssistant, session.answersAutomatically, session.looksThingsUp, session.searchesWeb) = (false, true, true, true)
        session.languageChoice = .english
        session.participants = ["Maya"]
        session.beginCall()
        let id = try #require(session.callID)
        #expect(await eventually { session.notes != nil })
        let notes = try #require(session.notes)
        let them = Side(.them, of: session), me = Side(.me, of: session)

        // A question, and a name, if anything took it for a line.
        try await them.draft("תודה מאיה כמה משתמשים היו לנו ב\(secret)?")
        try await me.draft("אני אבדוק מה קורה עם \(secret) ואשלח לך")
        #expect(await eventually { model.liveCall?.drafts.count == 2 })
        #expect(model.liveCall?.drafts.allSatisfy { $0.text.contains(secret) } == true)
        #expect(session.lines.isEmpty && session.transcript.isEmpty)
        session.save()
        #expect(library.calls.isEmpty, "A draft alone is nothing to save")
        them.line("תודה מאיה, כמה משתמשים היו לנו בבטא?")
        me.line("אני אבדוק ואשלח לך את המספרים")
        #expect(await eventually { session.lines.count == 2 && model.liveCall?.drafts.isEmpty == true })
        #expect(await eventually { model.liveCall?.answers.last?.state == .done })

        // While drafts are on the screen: all that reads the call.
        try await them.draft("ואז נדבר עם \(secret) על התקציב")
        try await me.draft("בסדר גמור \(secret) זה הכי חשוב")
        #expect(await eventually { model.liveCall?.drafts.count == 2 })
        model.liveActions.answerNow()
        model.liveActions.lookUp?()
        await notes.updateNotes()
        model.liveActions.translate?(.english)
        model.renameSpeaker("Them", to: "Dana", in: id)
        session.nameVoices()
        session.save()
        #expect(await eventually { model.liveCall?.answers.count == 2 && model.liveCall?.answers.last?.state == .done })
        #expect(await eventually { await translator.asked.count >= 2 })
        #expect(session.lines.count == 2 && session.lines.allSatisfy(\.isFinal))
        #expect(model.liveCall?.drafts.count == 2)
        try await Task.sleep(for: .seconds(2.5))  // It saves and looks for names by itself too.
        await model.stop()
        #expect(session.drafts.isEmpty && session.finalNotes != nil)

        // Each place, with a word that must be there, so that nothing is searched in vain.
        let said = "בבטא"
        func search(_ place: String, _ text: String, hasLines: Bool = true) {
            #expect(!text.contains(secret), "\(place)")
            if hasLines { #expect(text.contains(said), "\(place)") }
        }
        search("the AI: notes, answers, lookups and names", try String(contentsOf: asked, encoding: .utf8))
        search("translation", await translator.asked.joined(separator: "\n") + session.translationReport)
        let files = try #require(FileManager.default.enumerator(at: calls, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        search("saved calls", files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined())
        search("the call", "\(session.lines) \(session.transcript) \(session.plainText) \(library.calls)")
        search("the notes", "\(notes.notes) \(notes.answers) \(notes.lookups.shown) \(session.speakerNames)", hasLines: false)
        search("the finished call", "\(model.report(id).map { "\($0)" } ?? "") \(library.call(id)?.markdown ?? "")")
        let log = try OSLogStore(scope: .currentProcessIdentifier)
        let entries = try log.getEntries(at: log.position(date: began)).map(\.composedMessage)
        search("the log", entries.joined(separator: "\n"), hasLines: false)
    }

    /// The line and the end of its draft reach the screen in one step, and what the other side says stays.
    @Test func aLineTakesThePlaceOfItsDraftAtOnce() async throws {
        let session = CallSession(library: CallLibrary(store: FolderStore(folder: folder)) { throw ClaudeError.notInstalled }, translator: FakeTranslator())
        session.takesNotes = false
        session.beginCall()
        let them = Side(.them, of: session), me = Side(.me, of: session)
        try await them.draft("בוקר טוב לכולם")
        try await me.draft("רגע אחד בבקשה")
        #expect(await eventually { session.drafts.count == 2 })
        let steps = Steps()
        steps.watch(session)
        them.line("בוקר טוב לכולם.")
        #expect(await eventually { session.lines.count == 1 })
        #expect(session.drafts[.them] == nil && session.drafts[.me]?.draft.text == "רגע אחד בבקשה")
        #expect(steps.seen.allSatisfy { ($0.lines == 1) != $0.hasDraft }, "\(steps.seen)")
        // A clip without a line only takes its draft away.
        me.line("")
        #expect(await eventually { session.drafts.isEmpty })
        #expect(session.lines.count == 1)
        await session.stop()
    }

    /// What the screen could show after each turn of the main thread.
    @MainActor private final class Steps {
        var seen: [(lines: Int, hasDraft: Bool)] = []
        func watch(_ session: CallSession) {
            withObservationTracking { _ = (session.lines.count, session.drafts) } onChange: { [weak self] in
                Task { @MainActor in
                    self?.seen.append((session.lines.count, session.drafts[.them] != nil))
                    self?.watch(session)
                }
            }
        }
    }

    @Test func aDraftIsWhereItsLineWillBe() {
        let now = Date()
        func line(_ side: BaruchUI.Side, _ ago: Double) -> BaruchUI.TranscriptLine { .init(side: side, time: now - ago, text: "\(ago)") }
        let lines = [line(.them, 30), line(.me, 20), line(.them, 10)]
        func order(_ drafts: [LiveDraftText]) -> [String] { TranscriptEntry.all(lines, drafts).map { ($0.isDraft ? "draft " : "") + $0.line.text } }
        #expect(order([]) == ["30.0", "20.0", "10.0"])
        #expect(order([.init(side: .them, time: now, text: "a")]) == ["30.0", "20.0", "10.0", "draft a"])
        #expect(order([.init(side: .me, time: now - 15, text: "b"), .init(side: .them, time: now, text: "a")]) == ["30.0", "20.0", "draft b", "10.0", "draft a"])
    }
}
