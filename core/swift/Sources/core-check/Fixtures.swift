import BaruchBlood
import Foundation
import SwiftOriginals

struct QuestionCase: Decodable {
    let text, language, userName: String
    let question: String?
}

/// A float that can also be "nan", "inf" or "-inf".
struct AnyFloat: Decodable {
    let value: Double
    init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        if let text = try? box.decode(String.self) { value = Double(text)! } else { value = try box.decode(Double.self) }
    }
}

struct VoicesCase: Decodable {
    struct Settings: Decodable { let joinAt, joinLongAt, mergeAt: Float, shortest, starts: Double, most: Int }
    struct Clip: Decodable { let embedding: [AnyFloat], seconds: AnyFloat, voice: Int? }
    struct Voice: Decodable { let id: Int, seconds: AnyFloat, direction: [AnyFloat] }
    let settings: Settings
    let clips: [Clip]
    let voices: [Voice]
    let current: [String: Int]

    func blood() throws -> BloodVoices {
        try BloodVoices(joinAt: settings.joinAt, joinLongAt: settings.joinLongAt, shortest: settings.shortest, starts: settings.starts, mergeAt: settings.mergeAt, most: settings.most)
    }
    func swift() -> VoiceGroups {
        VoiceGroups(settings: .init(joinAt: settings.joinAt, joinLongAt: settings.joinLongAt, shortest: settings.shortest, starts: settings.starts, mergeAt: settings.mergeAt, most: settings.most))
    }
}

extension VoicesCase.Clip { var floats: [Float] { embedding.map { Float($0.value) } } }

func lines<Case: Decodable>(_ file: URL, as type: Case.Type) throws -> [Case] {
    let decoder = JSONDecoder()
    return try Data(contentsOf: file).split(separator: UInt8(ascii: "\n")).map { try decoder.decode(type, from: $0) }
}

func isClose(_ a: Double, _ b: Double, _ limit: Double) -> Bool { a == b || a.isNaN && b.isNaN || abs(a - b) <= limit }

/// The same, byte for byte: `==` on strings lets é differ in how it is written.
func isSame(_ a: String?, _ b: String?) -> Bool { a.map { Array($0.utf8) } == b.map { Array($0.utf8) } }

func checkFixtures(in folder: URL) throws -> Bool {
    let questions = try lines(folder.appending(path: "question-detector.jsonl"), as: QuestionCase.self)
    let detector = try BloodQuestions()
    var wrong = 0, wrongInSwift = 0
    for item in questions {
        let got = try detector.question(in: item.text, isHebrew: item.language == "hebrew", userName: item.userName)
        if !isSame(got, item.question) {
            wrong += 1
            print("MISMATCH \(item.language) \(item.userName.debugDescription) \(item.text.prefix(300).debugDescription)\n  recorded \(item.question.debugDescription.prefix(300))\n  blood    \(got.debugDescription.prefix(300))")
        }
        let original = QuestionDetector.originalQuestion(in: item.text, language: .init(rawValue: item.language)!, userName: item.userName)
        if !isSame(original, item.question) { wrongInSwift += 1 }
    }
    print("questions: \(questions.count) cases, \(wrong) mismatches (Swift itself, run here: \(wrongInSwift))")

    let calls = try lines(folder.appending(path: "voice-groups.jsonl"), as: VoicesCase.self)
    var clips = 0, wrongIDs = 0, wrongVoices = 0, furthest = 0.0
    for (number, call) in calls.enumerated() {
        let groups = try call.blood()
        for clip in call.clips {
            clips += 1
            if try groups.add(clip.floats, seconds: clip.seconds.value) != clip.voice { wrongIDs += 1; print("MISMATCH call \(number): id") }
        }
        let voices = try groups.voices()
        var isRight = voices.count == call.voices.count
        for (got, want) in zip(voices, call.voices) {
            isRight = isRight && got.id == want.id && isClose(got.seconds, want.seconds.value, 1e-9) && got.direction.count == want.direction.count
            for (a, b) in zip(got.direction, want.direction) {
                isRight = isRight && isClose(Double(a), b.value, 1e-5)
                if a.isFinite && b.value.isFinite { furthest = max(furthest, abs(Double(a) - Double(Float(b.value)))) }
            }
        }
        for (old, now) in call.current where try groups.current(Int(old)!) != now { isRight = false }
        if !isRight { wrongVoices += 1; print("MISMATCH call \(number): voices") }
    }
    print("voices: \(calls.count) calls, \(clips) clips, \(wrongIDs) wrong ids, \(wrongVoices) calls with wrong voices, directions at most \(furthest) apart")
    return wrong + wrongIDs + wrongVoices == 0
}
