import Foundation
import Testing
@testable import BaruchCore

/// Where `ClipCutter` cuts made-up sound today, in core/fixtures/clip-cutter.jsonl, for its port to Blood to match.
/// To write the file again: RECORD_FIXTURES=1 swift test --filter RecordedClips
struct RecordedClips {
    struct Case: Codable {
        var sound: MadeUpSound
        /// See `MadeUpSound.mark`.
        var mark = ""
        /// The first sample of each clip, and how many it has.
        var clips: [[Int]] = []

        init(_ sound: MadeUpSound) {
            self.sound = sound
            play()
        }

        mutating func play() {
            let samples = sound.samples
            var cutter = ClipCutter(), all: [ClipCutter.Clip] = []
            sound.eachChunk(of: samples) { all += cutter.add($0) }
            if let last = cutter.finish() { all.append(last) }
            mark = MadeUpSound.mark(samples)
            clips = all.map { [$0.start, $0.samples.count] }
        }
    }

    private static let file = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../core/fixtures/clip-cutter.jsonl").standardized

    @Test func recordedCutsStillHold() throws {
        if ProcessInfo.processInfo.environment["RECORD_FIXTURES"] != nil { try record() }
        let recorded = try String(contentsOf: Self.file, encoding: .utf8).split(separator: "\n")
            .map { try JSONDecoder().decode(Case.self, from: Data($0.utf8)) }
        #expect(recorded.count > 20)
        for (number, item) in recorded.enumerated() {
            var now = item
            now.play()
            #expect(now.mark == item.mark && now.clips == item.clips, "case \(number + 1)")
        }
    }

    private func record() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var lines = Data()
        for sound in Self.sounds() { lines += try encoder.encode(Case(sound)) + Data("\n".utf8) }
        try lines.write(to: Self.file)
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static func sounds() -> [MadeUpSound] {
        func voice(_ seconds: Double, _ tone: Float = 0.1) -> MadeUpSound.Part { .init(seconds: seconds, tone: tone, noise: 0.0005) }
        func pause(_ seconds: Double, _ noise: Float = 0.0005) -> MadeUpSound.Part { .init(seconds: seconds, noise: noise) }
        var all = [
            // Pauses around every length that matters, after clips on both sides of 4 and 10 seconds.
            MadeUpSound(parts: [1, 3.3, 3.9, 6, 9.4, 12].flatMap { talk in [0.28, 0.32, 0.5, 0.52, 0.78, 0.82].flatMap { [voice(talk), pause($0)] } }),
            MadeUpSound(parts: [voice(32)]),                                                  // Nobody pauses.
            MadeUpSound(parts: [voice(14.9), pause(0.2), voice(20), pause(2)]),
            MadeUpSound(parts: [.init(seconds: 12)]),                                         // Nothing at all.
            MadeUpSound(parts: [pause(15, 0.05), voice(3, 0.3), pause(3, 0.05)]),             // Steady noise.
            MadeUpSound(parts: [.init(seconds: 12, hum: 0.2), .init(seconds: 2, tone: 0.1, hum: 0.2), .init(seconds: 3, hum: 0.2)]),
            MadeUpSound(parts: [voice(3, 0.4), pause(1), voice(3, 0.02), pause(12), voice(2, 0.002), pause(2)]),  // Someone quiet after someone loud.
            MadeUpSound(parts: [voice(1), pause(0.5)]),                                       // Ends in a pause, and in a word.
            MadeUpSound(parts: [voice(1), pause(0.5), voice(0.013)]),
            MadeUpSound(parts: [voice(2), .init(seconds: 0.1, isBroken: true), voice(2), pause(2), voice(20)]),
            MadeUpSound(parts: []),
        ]
        var dice = Seeded(state: 5)
        for _ in 0..<12 { all.append(.random(&dice, parts: 8)) }  // `core-check clips` tries thousands more.
        return all
    }
}
