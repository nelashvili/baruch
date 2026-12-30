import AVFoundation
import BaruchBlood
import CBaruchCore
import Foundation
import Synchronization
import Testing
@testable import BaruchCore

/// How drafts come and go with the clips. What may be shown is tested in Blood (drafts_tests.blood).
struct HebrewDraftsTests {
    /// Stands in for Apple's two engines. They say what the test tells them to.
    final class Engine: HebrewDrafts.Engine {
        let language: BloodDrafts.Engine
        let onListened: @Sendable (Double) -> Void
        let onHeard: @Sendable (Heard) -> Void
        private let state = Mutex((samples: 0, isFinished: false, isCancelled: false))
        init(_ language: BloodDrafts.Engine, _ onListened: @escaping @Sendable (Double) -> Void, _ onHeard: @escaping @Sendable (Heard) -> Void) {
            (self.language, self.onListened, self.onHeard) = (language, onListened, onHeard)
        }
        func feed(_ buffer: AVAudioPCMBuffer) { state.withLock { $0.samples += Int(buffer.frameLength) } }
        func finish() { state.withLock { $0.isFinished = true } }
        func cancel() { state.withLock { $0.isCancelled = true } }
        var samples: Int { state.withLock { $0.samples } }
        var isFinished: Bool { state.withLock { $0.isFinished } }
        var isCancelled: Bool { state.withLock { $0.isCancelled } }
        func say(_ text: String) { onHeard(Heard(pieces: [.init(text: text, start: 0)], isFinal: false)) }
    }

    /// Engines and what was shown.
    private final class Stage: Sendable {
        private let all = Mutex<(engines: [Engine], changes: [DraftChange])>(([], []))
        /// Those that write the drafts.
        var engines: [Engine] { all.withLock { $0.engines.filter { $0.language == .hebrew } } }
        /// Those that tell whether it is Hebrew.
        var english: [Engine] { all.withLock { $0.engines.filter { $0.language == .english } } }
        var changes: [DraftChange] { all.withLock { $0.changes } }
        var shown: String? { changes.last?.draft?.text }

        func drafts(_ blood: BloodDrafts? = HebrewDrafts.core(), fails: BloodDrafts.Engine? = nil, listens: Bool = true) -> HebrewDrafts {
            HebrewDrafts(blood: blood, start: { language, listened, heard in
                if language == fails { throw TranscriberError(.appleUnavailable, "") }
                let engine = Engine(language, listened, heard)
                self.all.withLock { $0.engines.append(engine) }
                if language == .english, listens { listened(3) }
                return engine
            }, onDraft: { change in self.all.withLock { $0.changes.append(change) } })
        }
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    private static func sound(_ seconds: Double) -> [Float] { [Float](repeating: 0.1, count: Int(seconds * 16_000)) }

    @Test func eachClipHasAnEngineAndItsLineReplacesTheDraft() async throws {
        guard usesBlood, HebrewDrafts.isOn else { return }
        let stage = Stage(), drafts = stage.drafts()
        drafts.hear(Self.sound(1), from: 0)
        #expect(stage.engines.isEmpty, "Before the side is known to speak Hebrew there is none")
        drafts.speaks(hebrew: true)
        drafts.hear(Self.sound(1), from: 0)
        drafts.hear(Self.sound(1.5), from: 0)
        #expect(await eventually { stage.engines.first?.samples == 24_000 })
        stage.engines[0].say("בוקר טוב")
        #expect(stage.shown == "בוקר טוב" && stage.changes.last?.began != nil)
        drafts.cut()
        #expect(await eventually { stage.engines[0].isFinished })
        #expect(stage.shown == "בוקר טוב", "It stays until the line is there")
        drafts.hear(Self.sound(1), from: 40_000)
        #expect(await eventually { stage.engines.count == 2 })
        stage.engines[1].say("סיימתי אתמול")
        #expect(stage.shown == "בוקר טוב סיימתי אתמול")
        drafts.settle(through: 30_000, hasLine: true)
        #expect(stage.shown == "סיימתי אתמול" && stage.changes.last?.isLineNext == true)
        drafts.settle(through: 60_000, hasLine: false)
        #expect(stage.shown == nil && stage.changes.last?.isLineNext == false)
        #expect(stage.engines.count { $0.isCancelled } == 0)
    }

    /// Which text is taken for English is tested in Blood.
    @Test func aDraftWaitsForTheEnglishEngineAndGoesWhenItIsEnglish() async throws {
        guard usesBlood, HebrewDrafts.isOn else { return }
        let stage = Stage(), drafts = stage.drafts(listens: false)
        drafts.speaks(hebrew: true)
        drafts.hear(Self.sound(1), from: 0)
        #expect(await eventually { stage.engines.count == 1 && stage.english.first?.samples == 16_000 })
        stage.engines[0].say("הוא אמר לי בטלפון")
        #expect(stage.shown == nil)
        stage.english[0].onListened(2.3)
        #expect(stage.shown == "הוא אמר לי בטלפון")
        stage.english[0].say("Huam I don't care about the price")
        #expect(stage.shown == nil && stage.changes.last?.isLineNext == false)
        // A short clip is judged when it is over.
        drafts.cut()
        drafts.hear(Self.sound(1), from: 40_000)
        #expect(await eventually { stage.engines.count == 2 && stage.english.count == 2 })
        stage.engines[1].say("בוקר טוב")
        #expect(stage.shown == nil)
        drafts.cut()
        #expect(await eventually { stage.shown == "בוקר טוב" })
    }

    @Test func enginesStopWithTheCallAndWithTheLanguage() async throws {
        guard usesBlood, HebrewDrafts.isOn else { return }
        let stage = Stage(), drafts = stage.drafts()
        drafts.speaks(hebrew: true)
        drafts.hear(Self.sound(1), from: 0)
        #expect(await eventually { stage.engines.count == 1 })
        stage.engines[0].say("בוקר טוב")
        drafts.speaks(hebrew: false)
        #expect(await eventually { stage.engines[0].isCancelled && stage.english[0].isCancelled })
        #expect(stage.shown == nil)
        drafts.speaks(hebrew: true)
        drafts.hear(Self.sound(2), from: 0)
        #expect(await eventually { stage.engines.count == 2 })
        stage.engines[0].say("ערב טוב")
        #expect(stage.shown == nil, "The one that was stopped says nothing more")
        stage.engines[1].say("בוקר טוב")
        drafts.end()
        #expect(await eventually { stage.engines[1].isCancelled })
        #expect(stage.shown == nil)
        stage.engines[1].say("בוקר טוב לכולם")
        drafts.hear(Self.sound(1), from: 60_000)
        try await Task.sleep(for: .milliseconds(50))
        #expect(stage.shown == nil && stage.engines.count == 2)
    }

    /// An engine can't start, the core fails, or drafts are turned off: nothing is shown, and nothing else happens.
    @Test(arguments: ["engine", "English engine", "core", "off"]) func withoutDraftsAllElseGoesOn(why: String) async throws {
        let stage = Stage(), drafts = stage.drafts(why == "off" ? nil : why == "core" ? try Trapping() : HebrewDrafts.core(), fails: why == "engine" ? .hebrew : why == "English engine" ? .english : nil)
        drafts.speaks(hebrew: true)
        for i in 1...3 {
            drafts.hear(Self.sound(Double(i)), from: 0)
            try await Task.sleep(for: .milliseconds(30))
        }
        drafts.settle(through: 48_000, hasLine: true)
        drafts.end()
        try await Task.sleep(for: .milliseconds(50))
        #expect(stage.changes.isEmpty && (stage.engines + stage.english).count { !$0.isCancelled && !$0.isFinished } == 0)
    }

    private final class Trapping: BloodDrafts {
        // A real one: the core refuses a text that is nowhere but isn't empty.
        override func speech(from: Int) throws { _ = try checked { baruch_questions_find(0, nil, 5, false, nil, 0, nil, 0) } }
    }

    /// The feed gives each clip's sound from its beginning, with nothing left out or given twice.
    @Test func theFeedGivesWholeClips() async throws {
        guard usesBlood, HebrewDrafts.isOn else { return }
        let stage = Stage(), drafts = stage.drafts(), feed = ClipFeed(sides: BothSides(), early: nil, drafts: drafts)
        drafts.speaks(hebrew: true)
        let voice: [Float] = (0..<32_000).map { i in
            let saw = Float(i % 40) / 20 - 1
            return saw * (i % 4000 < 3200 ? 0.3 : 0.03)
        }
        let sound = voice + [Float](repeating: 0, count: 32_000)
        for i in stride(from: 0, to: 128_000, by: 1600) { try feed.add(.mono16k((i..<i + 1600).map { sound[$0 % 64_000] })) }
        feed.finish()
        var clips: [SpeechClip] = []
        for await clip in feed.clips { clips.append(clip) }
        #expect(clips.count == 2)
        let areDone = await eventually { stage.engines.count { $0.isFinished } == 2 }
        #expect(areDone)
        // Up to the last sound before the cut, and it begins no later than the clip.
        for (engine, clip) in zip(stage.engines.sorted { $0.samples < $1.samples }, clips.sorted { $0.samples.count < $1.samples.count }) {
            #expect(abs(engine.samples - clip.samples.count) <= 1600 + 320, "\(engine.samples) of \(clip.samples.count)")
        }
    }
}
