import BaruchBlood
import BaruchNotes
import BaruchVoices
import BenchKit
import CBaruchCore
import Foundation
#if os(Android)
import Android
#endif

// Holds the Blood core to the recorded cases where it runs, through what the apps call. ../../phone-check.sh runs it on a phone.
//
//   phone-check FIXTURES

struct Question: Decodable { var text: String, language: NotesLanguage, userName: String, question: String? }

struct Scenario: Decodable {
    struct Settings: Decodable { var joinAt: Float, joinLongAt: Float, shortest: Double, starts: Double, mergeAt: Float, most: Int }
    struct Clip: Decodable { var embedding: [Float], seconds: Double, voice: Int? }
    struct Voice: Decodable { var id: Int, seconds: Double, direction: [Float] }
    var settings: Settings, clips: [Clip], voices: [Voice], current: [String: Int]
}

func lines<T: Decodable>(_ type: T.Type, in file: String) throws -> [T] {
    let decoder = JSONDecoder()
    decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
    return try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").map { try decoder.decode(type, from: Data($0.utf8)) }
}

var isRight = true
@MainActor func expect(_ holds: Bool, _ what: String) {
    print(holds ? "ok  " : "FAIL", what)
    isRight = isRight && holds
}

func microseconds(_ times: [UInt64]) -> String {
    let sorted = times.sorted()
    return "median \(sorted[sorted.count / 2] / 1000), most \(sorted.last! / 1000) microseconds"
}

guard CommandLine.arguments.count == 2 else { print("usage: phone-check FIXTURES"); exit(2) }
let folder = CommandLine.arguments[1]
print("     memory pages of \(getpagesize() / 1024) KB")
expect(usesBlood, "the apps use Blood")

var began = now()
let finder = QuestionFinder()
print("     patterns compiled in \((now() - began) / 1000) microseconds")
let questions = try lines(Question.self, in: folder + "/question-detector.jsonl")
var wrong = 0, times: [UInt64] = []
for item in questions {
    began = now()
    let found = finder.question(in: item.text, language: item.language, userName: item.userName)
    times.append(now() - began)
    // By bytes, because == takes é and e + ◌́ as the same.
    if found.map({ Array($0.utf8) }) != item.question.map({ Array($0.utf8) }) { wrong += 1 }
}
expect(wrong == 0 && finder.isOnBlood, "questions: \(questions.count) cases, \(wrong) different, \(microseconds(times))")

let scenarios = try lines(Scenario.self, in: folder + "/voice-groups.jsonl")
(wrong, times) = (0, [])
for item in scenarios {
    let settings = item.settings
    let voices = CallVoices(settings: .init(joinAt: settings.joinAt, joinLongAt: settings.joinLongAt, shortest: settings.shortest,
                                            starts: settings.starts, mergeAt: settings.mergeAt, most: settings.most))
    var holds = true
    for clip in item.clips {
        began = now()
        let voice = voices.add(clip.embedding, seconds: clip.seconds)
        times.append(now() - began)
        holds = holds && voice == clip.voice
    }
    let all = voices.voices
    holds = holds && all.map(\.id) == item.voices.map(\.id) && all.map(\.seconds) == item.voices.map(\.seconds)
        && all.map(\.direction) == item.voices.map(\.direction) && item.current.allSatisfy { voices.current(Int($0)!) == $1 } && voices.isOnBlood
    if !holds { wrong += 1 }
}
expect(wrong == 0, "voices: \(scenarios.count) calls with \(times.count) clips, \(wrong) different, \(microseconds(times))")

// The core that ships has nothing that traps on purpose, but a time at the very end of all times is too much for it.
let ready = baruch_ready_new(4), text = Array("a".utf8)
_ = baruch_ready_keep(ready, 0, 0, text, 1, 0, false, text, 1)
var id: UInt64 = 0, job: UInt32 = 0
_ = baruch_ready_next(ready, &id, &job)
_ = baruch_ready_started(ready, 0, id)
do {
    _ = try checked { baruch_ready_failed(ready, .max, id) }
    expect(false, "a trap is reported")
} catch {
    expect(true, "a trap is reported: code \(error.code), \(error.description)")
}
expect(baruch_ready_tick(ready, 0) == -1, "what it happened on can't be used any more")
expect(finder.question(in: "Fine. What does it cost?", language: .english) == "What does it cost?" && finder.isOnBlood, "the rest goes on")
expect(CallVoices().add([1, 0], seconds: 5) == 1, "a new handle works")
exit(isRight ? 0 : 1)
