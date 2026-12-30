import AVFoundation
import BaruchBlood
import Foundation
import Synchronization
import Testing
@testable import BaruchCore

/// Which live Hebrew drafts show for real engines and made-up voices, with the rule in drafts.blood and as it was without the English
/// engine. Runs only from Tests/draft-check.sh, on the sounds in a folder.
struct DraftCheck {
    private nonisolated static let folder = ProcessInfo.processInfo.environment["BARUCH_DRAFT_SOUND"].map { URL(filePath: $0) }

    private struct Sentence {
        let kind: String
        var sound: [Float]
        /// In seconds from its beginning, where it goes on in English.
        var turn: Double?
        /// In seconds from the beginning of the call.
        var began = 0.0
    }

    private struct Change { let at: Double, text: String? }

    /// What was shown during one call.
    private final class Screen: Sendable {
        private let start = Mutex<ContinuousClock.Instant?>(nil)
        private let all = Mutex<[Change]>([])
        func begin() { start.withLock { $0 = .now } }
        func show(_ change: DraftChange) {
            guard let start = start.withLock({ $0 }) else { return }
            all.withLock { $0.append(Change(at: (ContinuousClock.now - start) / .seconds(1), text: change.draft?.text)) }
        }
        var changes: [Change] { all.withLock { $0 } }
    }

    private static let pause = 1.6

    @Test(.enabled(if: folder != nil), .timeLimit(.minutes(60))) func countDrafts() async throws {
        let sentences = try Self.sentences(in: #require(Self.folder))
        for isNew in [false, true] {
            // Three calls at once, so that it takes less time.
            let some = sentences.filter { $0.key.hasPrefix(isNew ? "new" : "old") }.sorted { $0.key.suffix(3) < $1.key.suffix(3) }.map(\.value)
            guard !some.isEmpty else { continue }
            var results: [(kind: String, turn: Double?, before: [Change], after: [Change])] = []
            try await withThrowingTaskGroup(of: [(kind: String, turn: Double?, before: [Change], after: [Change])].self) { group in
                for lane in 0..<3 {
                    let own = some.enumerated().filter { $0.offset % 3 == lane }.map(\.element)
                    group.addTask { try await Self.call(own) }
                }
                for try await more in group { results += more }
            }
            for kind in ["hebrew", "mixed", "english", "switch"] {
                let own = results.filter { $0.kind == kind }, both = own.filter { Self.isShown($0.before) && Self.isShown($0.after) }
                let later = both.map { Self.first($0.after) - Self.first($0.before) }.sorted()
                print("DRAFTS \(isNew ? "new" : "old") \(kind): \(own.count) sentences, shown before \(own.count { Self.isShown($0.before) }), now \(own.count { Self.isShown($0.after) })"
                    + (later.isEmpty ? "" : String(format: ", later by %.2f s (median), %.2f s at most", later[later.count / 2], later.last!)))
                guard kind == "switch" else { continue }
                let gone = own.compactMap { one in one.turn.flatMap { turn in one.after.last.flatMap { $0.text == nil ? $0.at - turn : nil } } }.sorted()
                print("DRAFTS \(isNew ? "new" : "old") taken away after the turn to English: \(gone.count), after \(gone.map { String(format: "%.1f", $0) }.joined(separator: " ")) s")
            }
        }
    }

    private static func isShown(_ changes: [Change]) -> Bool { changes.contains { $0.text != nil } }
    private static func first(_ changes: [Change]) -> Double { changes.first { $0.text != nil }!.at }

    private static func call(_ sentences: [Sentence]) async throws -> [(kind: String, turn: Double?, before: [Change], after: [Change])] {
        var sound = [Float](repeating: 0, count: ClipCutter.rate), placed: [Sentence] = []
        for var sentence in sentences {
            sentence.began = Double(sound.count) / Double(ClipCutter.rate)
            sound += sentence.sound + [Float](repeating: 0, count: Int(pause * Double(ClipCutter.rate)))
            placed.append(sentence)
        }
        let before = Screen(), after = Screen()
        // The one before didn't wait, and took any amount of English.
        let feeds = [
            (HebrewDrafts(blood: try BloodDrafts(english: .infinity, listened: 0), onDraft: before.show), before),
            (HebrewDrafts(onDraft: after.show), after),
        ].map { drafts, screen in
            drafts.speaks(hebrew: true)
            return (drafts: drafts, screen: screen, feed: ClipFeed(sides: BothSides(), early: nil, drafts: drafts))
        }
        // The lines come after the pause. A draft that is there until then stayed.
        let readers = feeds.map { one in
            Task {
                for await clip in one.feed.clips {
                    if !clip.isLull { Task { try? await Task.sleep(for: .seconds(pause)); one.drafts.settle(through: clip.endSample, hasLine: true) } }
                    one.feed.done(clip, since: .now)
                }
            }
        }
        let clock = ContinuousClock(), start = clock.now, step = ClipCutter.rate / 10
        feeds.forEach { $0.screen.begin() }
        for (i, from) in stride(from: 0, to: sound.count, by: step).enumerated() {
            try await clock.sleep(until: start + .milliseconds(100 * (i + 1)))
            let part = AVAudioPCMBuffer.mono16k(Array(sound[from..<min(from + step, sound.count)]))
            for one in feeds { try one.feed.add(part) }
        }
        feeds.forEach { $0.feed.finish() }
        for reader in readers { await reader.value }
        return placed.map { sentence in
            // Up to where its line would come.
            let end = sentence.began + Double(sentence.sound.count) / Double(ClipCutter.rate) + pause
            func own(_ screen: Screen) -> [Change] {
                screen.changes.filter { $0.at > sentence.began && $0.at < end }.map { Change(at: $0.at - sentence.began, text: $0.text) }
            }
            return (sentence.kind, sentence.turn, own(before), own(after))
        }
    }

    private static func sentences(in folder: URL) throws -> [String: Sentence] {
        var all: [String: Sentence] = [:]
        let format = AVAudioFormat(standardFormatWithSampleRate: Double(ClipCutter.rate), channels: 1)!
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path }) {
            let audio = try AVAudioFile(forReading: file), whole = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length))!
            try audio.read(into: whole)
            let sound = try SoundConverter(to: format).convert(whole).flatMap { Array(UnsafeBufferPointer(start: $0.floatChannelData![0], count: Int($0.frameLength))) }
            guard let first = sound.firstIndex(where: { abs($0) > 0.006 }), let last = sound.lastIndex(where: { abs($0) > 0.006 }) else { continue }
            // new-switch-123-2: the second voice of a sentence that goes on in English.
            let name = file.deletingPathExtension().lastPathComponent, key = String(name.dropLast(2))
            if var begun = all[key] {
                begun.turn = Double(begun.sound.count) / Double(ClipCutter.rate)
                begun.sound += sound[first...last]
                all[key] = begun
            } else { all[key] = Sentence(kind: String(name.split(separator: "-")[1]), sound: Array(sound[first...last])) }
        }
        return all
    }
}
