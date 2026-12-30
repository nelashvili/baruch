import BaruchBlood
import CBaruchCore
import Foundation
import Testing
@testable import BaruchVoices

/// What `VoiceGroups` does today with made-up voices, in core/fixtures/voice-groups.jsonl, for its port to Blood to match.
/// To write the file again: RECORD_FIXTURES=1 swift test --filter Recorded
struct RecordedVoices {
    struct Settings: Codable {
        var joinAt: Float = 0.5, joinLongAt: Float = 0.65, shortest = 1.0, starts = 4.0, mergeAt: Float = 0.8, most = 12

        /// As given to `VoiceGroups.Settings`, which raises a `joinLongAt` below `joinAt`.
        var real: VoiceGroups.Settings { .init(joinAt: joinAt, joinLongAt: joinLongAt, shortest: shortest, starts: starts, mergeAt: mergeAt, most: most) }
    }

    struct Clip: Codable {
        var embedding: [Float]
        var seconds: Double
        var voice: Int?

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(embedding, forKey: .embedding)
            try container.encode(seconds, forKey: .seconds)
            try container.encode(voice, forKey: .voice)  // Null rather than left out.
        }
    }

    struct Voice: Codable, Equatable { var id: Int, seconds: Double, direction: [Float] }

    struct Scenario: Codable {
        var settings: Settings
        var clips: [Clip]
        var voices: [Voice] = []
        var current: [String: Int] = [:]

        init(_ clips: [([Float], Double)]) { self.init(Settings(), clips) }

        init(_ settings: Settings, _ clips: [([Float], Double)]) {
            self.settings = settings
            self.clips = clips.map { Clip(embedding: $0.0, seconds: $0.1) }
            play()
        }

        func expectSame(from voices: CallVoices, _ what: Comment) {
            #expect(clips.map { voices.add($0.embedding, seconds: $0.seconds) } == clips.map(\.voice), what)
            #expect(voices.voices.map { Voice(id: $0.id, seconds: $0.seconds, direction: $0.direction) } == self.voices, what)
            #expect(current.allSatisfy { voices.current(Int($0)!) == $1 }, what)
        }

        /// Fills in what `VoiceGroups` makes of the clips.
        mutating func play() {
            var groups = VoiceGroups(settings: settings.real)
            for i in clips.indices { clips[i].voice = groups.add(clips[i].embedding, seconds: clips[i].seconds) }
            voices = groups.voices.map { Voice(id: $0.id, seconds: $0.seconds, direction: $0.direction) }
            current = Dictionary(clips.compactMap(\.voice).map { ("\($0)", groups.current($0)) }) { a, _ in a }
        }
    }

    private static let file = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../core/fixtures/voice-groups.jsonl").standardized

    private static func recorded() throws -> [Scenario] {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map { try decoder.decode(Scenario.self, from: Data($0.utf8)) }
    }

    @Test func recordedScenariosStillHold() throws {
        if ProcessInfo.processInfo.environment["RECORD_FIXTURES"] != nil { try record() }
        let recorded = try Self.recorded()
        #expect(recorded.count > 50)
        for (number, scenario) in recorded.enumerated() {
            var now = scenario
            now.play()
            #expect(now.clips.map(\.voice) == scenario.clips.map(\.voice), "scenario \(number + 1)")
            #expect(now.voices == scenario.voices, "scenario \(number + 1)")
            #expect(now.current == scenario.current, "scenario \(number + 1)")
            let inApp = CallVoices(settings: scenario.settings.real)
            scenario.expectSame(from: inApp, "in the app, scenario \(number + 1)")
            #expect(inApp.isOnBlood == usesBlood)
        }
    }

    /// Lines already have their voice then, and their names go by it.
    @Test func voicesKeepTheirIDsWhenTheCoreFails() throws {
        // Not the two longest, which take seconds.
        for (number, scenario) in try Self.recorded().enumerated().dropFirst(2) {
            for left in Set([0, scenario.clips.count / 2]) {
                let failing = CallVoices(settings: scenario.settings.real, blood: try FailingVoices(scenario.settings, after: left))
                scenario.expectSame(from: failing, "scenario \(number + 1), after \(left) clips")
                #expect(!failing.isOnBlood)
            }
        }
    }

    /// The core fails while it is asked about voices, not only on a new clip.
    @Test func aFailureBetweenClipsLosesNothing() throws {
        for scenario in try Self.recorded()[2..<20] {
            for asksForAll in [true, false] {
                let blood = try FailingVoices(scenario.settings, after: .max)
                let voices = CallVoices(settings: scenario.settings.real, blood: blood)
                #expect(scenario.clips.map { voices.add($0.embedding, seconds: $0.seconds) } == scenario.clips.map(\.voice))
                blood.left = 0
                if asksForAll { #expect(voices.voices.map(\.id) == scenario.voices.map(\.id)) }
                #expect(scenario.current.allSatisfy { voices.current(Int($0)!) == $1 })
                #expect(voices.voices.map(\.direction) == scenario.voices.map(\.direction))
                #expect(!voices.isOnBlood)
            }
        }
    }

    /// After so many clips every call traps, really: the core refuses a list that is nowhere but isn't empty.
    private final class FailingVoices: BloodVoices {
        var left: Int
        init(_ settings: Settings, after left: Int) throws {
            self.left = left
            let real = settings.real
            try super.init(joinAt: real.joinAt, joinLongAt: real.joinLongAt, shortest: real.shortest, starts: real.starts, mergeAt: real.mergeAt, most: real.most)
        }
        private func trap() throws { if left <= 0 { _ = try checked { baruch_voices_add(handle, nil, 5, 5) } } }
        override func add(_ embedding: [Float], seconds: Double) throws -> Int? {
            try trap()
            left -= 1
            return try super.add(embedding, seconds: seconds)
        }
        override func current(_ id: Int) throws -> Int { try trap(); return try super.current(id) }
        override func voices() throws -> [Voice] { try trap(); return try super.voices() }
    }

    private func record() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        var lines = Data()
        for scenario in Self.scenarios() {
            for number in scenario.clips.flatMap(\.embedding) + scenario.voices.flatMap(\.direction) where number.isFinite {
                // Read as a Float, or as a Double first, it is the same number.
                let written = String(decoding: try encoder.encode(number), as: UTF8.self)
                #expect(Float(written)?.bitPattern == number.bitPattern && Double(written).map { Float($0) }?.bitPattern == number.bitPattern, "\(number)")
            }
            lines += try encoder.encode(scenario) + Data("\n".utf8)
        }
        try lines.write(to: Self.file)
    }

    /// SplitMix64: the same numbers each time.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func number(_ range: ClosedRange<Float> = -1...1) -> Float { .random(in: range, using: &self) }
        mutating func vector(_ size: Int, _ range: ClosedRange<Float> = -1...1) -> [Float] { (0..<size).map { _ in number(range) } }
    }

    /// Clips of `voices` people in turn, each with its own direction, `noise` as strong as the voice at 1.
    private static func talk(voices: Int, clips: Int, size: Int, noise: Float, seed: UInt64, seconds: ClosedRange<Double> = 0.5...15, rounded: Bool = false) -> [([Float], Double)] {
        var random = Seeded(state: seed)
        let people = (0..<voices).map { _ in random.vector(size) }
        var person = 0
        return (0..<clips).map { _ in
            if Int.random(in: 0..<3, using: &random) > 0 { person = Int.random(in: 0..<voices, using: &random) }
            var clip = people[person].map { $0 + random.number() * noise }
            // Three digits, so that a long call doesn't make a huge file.
            if rounded { clip = clip.map { ($0 * 1000).rounded() / 1000 } }
            return (clip, (Double.random(in: seconds, using: &random) * 100).rounded() / 100)
        }
    }

    /// Clips of people who sound more and more alike, until they are one.
    private static func drift(voices: Int, clips: Int, size: Int, seed: UInt64) -> [([Float], Double)] {
        var random = Seeded(state: seed)
        let shared = random.vector(size), people = (0..<voices).map { _ in random.vector(size) }
        return (0..<clips).map { number in
            let part = Float(number) / Float(clips)
            let person = people[Int.random(in: 0..<voices, using: &random)]
            return (zip(person, shared).map { $0 * (1 - part) + $1 * part * 1.5 + random.number(-0.2...0.2) }, Double(Int.random(in: 2...12, using: &random)))
        }
    }

    private static func scenarios() -> [Scenario] {
        let size = 192  // CAM++, the model the apps use
        var all = [
            // A two-hour call, with a clip every five seconds or so.
            Scenario(talk(voices: 6, clips: 1_440, size: size, noise: 0.6, seed: 1, rounded: true)),
            // More people than voices allowed, with noisy clips, in half an hour.
            Scenario(talk(voices: 16, clips: 360, size: size, noise: 1.2, seed: 2, rounded: true)),
            Scenario(talk(voices: 3, clips: 40, size: size, noise: 0.3, seed: 3)),
            Scenario(talk(voices: 2, clips: 30, size: size, noise: 1, seed: 4)),
            Scenario(Settings(mergeAt: 0.5), talk(voices: 4, clips: 40, size: size, noise: 1, seed: 5)),
            Scenario(Settings(most: 3), talk(voices: 6, clips: 40, size: size, noise: 0.5, seed: 6)),
            Scenario(talk(voices: 3, clips: 20, size: 256, noise: 0.5, seed: 7)),  // WeSpeaker
        ]

        // Lengths at and around the limits, and ones that make no sense.
        let axis: [Float] = [1, 0, 0], other: [Float] = [0, 1, 0]
        all.append(Scenario([0, 0.999, 1, 3.999, 4, 1, 0.999, 1.0000000000000002, 10, 10.5, 100, -5, -0.0].map { (axis, $0) }))
        all.append(Scenario([(axis, .nan), (axis, .infinity), (axis, 5), (axis, -.infinity), (other, .infinity), (axis, 1), (axis, .greatestFiniteMagnitude)]))
        all.append(Scenario(Settings(shortest: 0, starts: 0), [(axis, 0), (axis, -1), (other, 0), (other, 0.1), (axis, 3)]))
        all.append(Scenario(Settings(shortest: 5, starts: 2), [(axis, 3), (axis, 5), (other, 4.9), (other, 5)]))

        // Embeddings with nothing in them, of other sizes, and with numbers that aren't.
        all.append(Scenario([([], 5), (axis, 5), ([], 5), ([.nan, 0, 0], 5), ([0, .infinity, 0], 5), ([0, 0, -.infinity], 5), (axis, 5)]))
        all.append(Scenario([(axis, 5), ([1, 0], 5), ([1], 5), ([1, 0, 0, 0], 5), ([1, 0], 2), ([-1], 5), (axis, 1), ([0, 0, 0, 1], 2)]))
        // At the most voices, a longer embedding joins with only its first numbers. A shorter one crashes, so it isn't here.
        all.append(Scenario(Settings(most: 1), [(axis, 5), ([0, 3, 0, 4], 5), (axis, 2), ([0, 0, 0, 1], 9)]))
        all.append(Scenario([([0, 0, 0], 5), ([0, 0, 0], 5), (axis, 5), ([0, 0, 0], 2), ([-0.0, 0, -0.0], 5)]))
        all.append(Scenario(Settings(joinAt: 0, joinLongAt: 0), [([0, 0, 0], 5), (axis, 5), (other, 5), ([-1, 0, 0], 5)]))
        // Too large or too small to square.
        all.append(Scenario([([1e30, 1e30, 0], 5), ([1e19, 0, 0], 5), ([1e-30, 0, 0], 5), ([0, 1e-22, 1e-23], 5), ([.greatestFiniteMagnitude, 0, 0], 2),
                             ([.leastNonzeroMagnitude, 0, 0], 5), (axis, 5), ([1.8e19, 1, 0], 5)]))

        // Settings at their ends.
        for settings in [Settings(joinAt: 1, joinLongAt: 1, mergeAt: 1), Settings(joinAt: 1.1, joinLongAt: 1.1, mergeAt: 1.1), Settings(joinAt: -1, joinLongAt: -1), Settings(mergeAt: -1),
                         Settings(most: 0), Settings(most: 1), Settings(most: -1), Settings(joinAt: 0.9, joinLongAt: 0.2), Settings(joinAt: 0.9, joinLongAt: 0.95, mergeAt: 0.7)] {
            all.append(Scenario(settings, talk(voices: 3, clips: 14, size: 4, noise: 0.4, seed: 8)))
            all.append(Scenario(settings, [(axis, 5), (axis, 5), (other, 5), ([0.8, 0.6, 0], 5), ([0.6, 0.8, 0], 2), ([-1, 0, 0], 5), (axis, 1)]))
        }
        // Equally like two voices: the older one gets it.
        all.append(Scenario([(axis, 5), (other, 5), ([1, 1, 0], 5), ([1, 1, 0], 2), (other, 2)]))
        // Two voices drift together, and one that was merged is merged again.
        let settings = Settings(joinAt: 0.9, joinLongAt: 0.9, mergeAt: 0.95)
        all.append(Scenario(settings, stride(from: 0, through: 80, by: 5).flatMap { angle in
            [Float(angle), 90].map { degrees in ([Foundation.cos(degrees * .pi / 180), Foundation.sin(degrees * .pi / 180)], 10) }
        }))
        all.append(Scenario(Settings(joinAt: 0.97, joinLongAt: 0.97, mergeAt: 0.9), [([0, 1], 4), ([1, 0], 4), ([0.7, 0.72], 4), ([0.45, 0.9], 4), ([0.9, 0.45], 4), ([0.72, 0.7], 4), ([0.3, 0.95], 4)]))

        for (number, size) in [4, 8, 16, 64, size, size, 256].enumerated() {
            all.append(Scenario(Settings(mergeAt: number % 2 == 0 ? 0.8 : 0.7), drift(voices: 3 + number, clips: 60, size: size, seed: UInt64(20 + number))))
        }

        // Few numbers and any settings: close calls, merges and ties come up often.
        var random = Seeded(state: 9)
        for number in 0..<60 {
            let settings = Settings(joinAt: random.number(0...1), joinLongAt: random.number(0...1), shortest: 1, starts: Double.random(in: 1...6, using: &random),
                                    mergeAt: random.number(0.3...1), most: Int.random(in: 1...8, using: &random))
            all.append(Scenario(settings, talk(voices: 2 + number % 7, clips: 40, size: 2 + number % 15, noise: random.number(0.1...1.5), seed: UInt64(100 + number))))
        }
        return all
    }
}
