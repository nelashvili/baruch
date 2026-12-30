import Foundation

/// 16 kHz sound from a few numbers, always the same, so that the recorded cases needn't hold any. core/swift uses this file too.
struct MadeUpSound: Codable {
    struct Part: Codable {
        var seconds: Double
        /// How loud a buzzy tone with dips like syllables is, and the noise with it.
        var tone: Float = 0, noise: Float = 0
        /// A deep hum, which is no speech.
        var hum: Float = 0
        /// Samples that aren't numbers.
        var isBroken = false
    }

    var parts: [Part]
    /// How many samples come at a time, in turns.
    var chunks = [1600]

    var samples: [Float] {
        var all: [Float] = [], state: UInt32 = 1
        for part in parts {
            for i in 0..<Int(part.seconds * 16_000) {
                state = state &* 1_664_525 &+ 1_013_904_223
                let saw = Float(i % 40) / 20 - 1, deep = Float(i % 320) / 160 - 1
                var sample = saw * part.tone * (i % 4000 < 3200 ? 1 : 0.1)
                sample += (Float(state >> 8) / Float(1 << 23) - 1) * part.noise
                sample += deep * part.hum
                all.append(part.isBroken ? .nan : sample)
            }
        }
        return all
    }

    func eachChunk(of samples: [Float], _ body: ([Float]) throws -> Void) rethrows {
        var at = 0, turn = 0
        while at < samples.count {
            let end = min(at + chunks[turn % chunks.count], samples.count)
            try body(Array(samples[at..<end]))
            (at, turn) = (end, turn + 1)
        }
    }

    /// FNV-1a over the bits, to be sure that both sides heard the same.
    static func mark(_ samples: [Float]) -> String {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for sample in samples { hash = (hash ^ UInt64(sample.bitPattern)) &* 0x100_0000_01B3 }
        return String(hash, radix: 16)
    }

    /// Talk and pauses of any length and loudness.
    static func random(_ dice: inout some RandomNumberGenerator, parts count: Int) -> MadeUpSound {
        func one(_ range: ClosedRange<Double>) -> Double { (Double.random(in: range, using: &dice) * 100).rounded() / 100 }
        let loudness = Float([0.5, 0.1, 0.02, 0.002, 0.0005].randomElement(using: &dice)!)
        let background = loudness * Float([0, 0, 0.001, 0.01, 0.05, 0.2].randomElement(using: &dice)!)
        let hum = Int.random(in: 0..<4, using: &dice) == 0 ? loudness * 0.3 : 0
        var sound = MadeUpSound(parts: [])
        for number in 0..<count {
            let isVoice = number % 2 == 0
            let seconds = Int.random(in: 0..<6, using: &dice) == 0 ? one(isVoice ? 6...18 : 1...9) : isVoice ? one(0.05...5) : one(0.05...1.1)
            sound.parts.append(.init(seconds: seconds, tone: isVoice ? loudness * Float(one(0.1...1)) : 0, noise: background, hum: hum))
        }
        sound.chunks = [[1600], [77], [320], [4096, 1], [160, 3, 9000], [16_000]].randomElement(using: &dice)!
        return sound
    }
}
