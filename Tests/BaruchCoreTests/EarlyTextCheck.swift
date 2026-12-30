import AVFoundation
import Foundation
import Testing
@testable import BaruchCore

/// Whether a clip that is begun on at its first short pause gives the same text as the whole clip, for each recognizer.
/// Runs only from Tests/early-check.sh, on the recordings in a folder. Whisper is tried if its model is on this Mac.
struct EarlyTextCheck {
    private nonisolated static let folder = ProcessInfo.processInfo.environment["BARUCH_EARLY_SOUND"].map { URL(filePath: $0) }

    @Test(.enabled(if: folder != nil), .timeLimit(.minutes(30))) func earlyTextsAreTheSame() async throws {
        let folder = try #require(Self.folder)
        let whisper = HebrewModel.isReady ? LazyWhisper(language: "he", model: HebrewModel.fileURL) : nil
        defer { whisper?.stop() }
        var count: [String: (same: Int, all: Int)] = [:]
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { ["wav", "aiff", "m4a", "mp3"].contains($0.pathExtension) }.sorted { $0.path < $1.path }
        for file in files {
            let audio = try AVAudioFile(forReading: file), format = AVAudioFormat(standardFormatWithSampleRate: Double(ClipCutter.rate), channels: 1)!
            let whole = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length))!
            try audio.read(into: whole)
            let samples = try SoundConverter(to: format).convert(whole).flatMap { Array(UnsafeBufferPointer(start: $0.floatChannelData![0], count: Int($0.frameLength))) }
            var cutter = CallClips(), tried: [Float] = [], pairs: [(clip: SpeechClip, early: SpeechClip)] = []
            func clip(_ samples: [Float], _ start: Int) -> SpeechClip { .init(samples: ClipFeed.evened(samples), start: Double(start) / Double(ClipCutter.rate), began: .now) }
            for event in cutter.add(samples) + cutter.finish() {
                switch event {
                case .mayEnd(_, let samples, let whole): tried = ClipFeed.padded(samples, to: whole)
                case .clip(let start, let samples, isTried: true): pairs.append((clip(samples, start), clip(tried, start)))
                default: break
                }
            }
            for (clip, early) in pairs {
                guard let speech = SpeechCheck.speech(in: clip) else { continue }
                #expect(SpeechCheck.speech(in: early) != nil)
                func compare(_ engine: String, _ text: (SpeechClip) async throws -> String) async throws {
                    let key = "\(file.lastPathComponent.split(separator: "-")[0]) \(engine)"
                    let (whole, tried) = (try await text(clip), try await text(early))
                    count[key, default: (0, 0)].all += 1
                    if whole == tried { count[key]!.same += 1 } else { print("DIFFERS \(file.lastPathComponent) \(engine), \(String(format: "%.1f", clip.start)) s:\n  whole: \(whole)\n  early: \(tried)") }
                }
                for language in CallLanguage.automatic {
                    try await compare("Apple's \(language)") { clip in
                        let heard = try await AutomaticTranscriber.recognize(clip.samples, as: language)
                        return heard.text
                    }
                }
                if let whisper { try await compare("Whisper") { try await whisper.server().transcribe($0.samples, speech: speech) } }
            }
        }
        for (key, value) in count.sorted(by: { $0.key < $1.key }) { print("EARLY \(key): \(value.same) of \(value.all) the same") }
    }
}
