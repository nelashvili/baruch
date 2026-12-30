import BaruchBlood
import Foundation
import SwiftOriginals

private struct ClipsCase: Decodable {
    let sound: MadeUpSound
    let mark: String
    let clips: [[Int]]
}

private struct Heard {
    var clips: [(start: Int, samples: [Float])] = []
    var tries = 0, dropped = 0, stood = 0
    /// Samples by which the attempts that stood came before their clips.
    var gained = 0
    var isRight = true
}

/// Runs Blood and Swift side by side. Every clip must have the same bits, and every attempt must keep its word.
private func hear(_ sound: MadeUpSound, _ samples: [Float]) throws -> Heard {
    let blood = try BloodClips()
    var swift = OriginalClips(), heard = Heard()
    var trying: (start: Int, samples: [Float], whole: Int)?
    func compare(_ events: [BloodClips.Event], _ originals: [(start: Int, samples: [Float])]) {
        var clips: [(start: Int, samples: [Float])] = []
        for event in events {
            switch event {
            case .mayEnd(let start, let samples, let whole):
                heard.isRight = heard.isRight && trying == nil && whole > samples.count && samples.count % 320 == 0
                heard.tries += 1
                trying = (start, samples, whole)
            case .wentOn:
                heard.isRight = heard.isRight && trying != nil
                heard.dropped += 1
                trying = nil
            case .clip(let start, let samples, let isTried):
                heard.isRight = heard.isRight && isTried == (trying != nil)
                if let trying {
                    heard.isRight = heard.isRight && trying.start == start && isSame(trying.samples, Array(samples.prefix(trying.samples.count)))
                        && samples.count == trying.whole && isSameSound(samples, trying.samples)
                    heard.stood += 1
                    heard.gained += samples.count - trying.samples.count
                }
                trying = nil
                clips.append((start, samples))
            }
        }
        heard.isRight = heard.isRight && clips.count == originals.count && zip(clips, originals).allSatisfy { $0.start == $1.start && isSame($0.samples, $1.samples) }
        heard.clips += clips
    }
    try sound.eachChunk(of: samples) {
        compare(try blood.add($0), swift.add($0))
        heard.isRight = try heard.isRight && blood.hasSpeech() == swift.hasSpeech
    }
    compare(try blood.finish(), swift.finish().map { [$0] } ?? [])
    return heard
}

private func isSame(_ a: [Float], _ b: [Float]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { $0.bitPattern == $1.bitPattern } }

/// Whether a clip is its attempt and then silence, once both have one loudness and 16 bits, as the recognizers get them.
private func isSameSound(_ clip: [Float], _ attempt: [Float]) -> Bool {
    let peak = clip.reduce(0) { max($0, abs($1)) }
    if peak == 0 { return true }  // All of it is silence.
    return clip.dropFirst(attempt.count).allSatisfy { ($0 * 0.9 / peak * 32_768).rounded() == 0 }
}

private func report(_ name: String, _ all: [Heard], _ wrong: Int) {
    let tries = all.reduce(0) { $0 + $1.tries }, stood = all.reduce(0) { $0 + $1.stood }, gained = all.reduce(0) { $0 + $1.gained }
    print("\(name): \(all.count) sounds, \(all.reduce(0) { $0 + $1.clips.count }) clips, \(wrong) sounds that differ; \(tries) attempts, \(stood) stood, "
        + String(format: "%.2f s sooner on average", Double(gained) / 16_000 / Double(max(stood, 1))))
}

func checkClipFixtures(in folder: URL) throws -> Bool {
    var all: [Heard] = [], wrong = 0
    for (number, item) in try lines(folder.appending(path: "clip-cutter.jsonl"), as: ClipsCase.self).enumerated() {
        let samples = item.sound.samples
        guard MadeUpSound.mark(samples) == item.mark else { print("case \(number + 1): this isn't the recorded sound"); return false }
        let heard = try hear(item.sound, samples)
        all.append(heard)
        if !heard.isRight || heard.clips.map({ [$0.start, $0.samples.count] }) != item.clips { wrong += 1; print("MISMATCH clips, case \(number + 1)") }
    }
    report("clips", all, wrong)
    return wrong == 0
}

func checkRandomClips(count: Int) throws -> Bool {
    var dice = Dice(state: 7), all: [Heard] = [], wrong = 0
    for number in 0..<count {
        let sound = MadeUpSound.random(&dice, parts: 20), heard = try hear(sound, sound.samples)
        all.append(heard)
        if !heard.isRight { wrong += 1; print("MISMATCH made-up sound \(number)") }
    }
    report("made-up sound", all, wrong)
    return wrong == 0
}
