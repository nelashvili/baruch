import BaruchVoices
@testable import BaruchNotes
import Foundation
import Testing
@testable import BaruchKit

/// Who each line is shown as: by voice, tile, talk and what the user typed, in core/fixtures/speaker-labels.jsonl.
@MainActor
struct RecordedLabels {
    @Test func recordedLabelsStillHold() async {
        await #expect(processExitsWith: .success) { @MainActor in try await RecordedLabels.all().check("speaker-labels.jsonl", atLeast: 250, ported: ["labels", "clearName", "looksLikeRoom", "given", "mayName", "spokenNames"]) }
    }

    typealias Side = SpeakerLabels.Side
    /// Lines go by a number. A voice of a side is "me:1" or "them:2".
    struct Line: Codable { var id: Int, side: String, voice: Int? = nil, seen: [String: Int]? = nil, isFinal: Bool? = nil }
    struct Voice: Codable { var id: Int, direction: [Float], seconds: Double }
    struct Labels: Codable {
        var lines: [Line]
        var them: [Voice] = [], mine: [Voice] = [], myVoice: [Float]? = nil, spoken: [String: String] = [:], numbers: [String: Int] = [:], microphoneOnly = false
    }
    struct Shown: Encodable {
        var userVoice: Int?
        var roomVoices: [Int], tileNames: [String: String], rooms, unnamed: [String], allNumbers: [String: Int], names: [String: String]
    }

    /// First the lines are shown, then `was` is renamed to `name` if there is one (`was` missing is plain "Them"), then they are shown again.
    struct Step: Codable {
        var lines: [Line], found: [String: String]
        var was: String? = nil, name: String? = nil
    }
    struct Given: Codable {
        var microphoneOnly = false
        var steps: [Step]
    }
    struct Stepped: Encodable {
        var isRenamed: Bool?
        var shown, voices: [String: String]
    }

    struct May: Codable { var text: String, participants: [String] }
    struct Said: Codable { var side: String, voice: Int? = nil, isInRoom = false, text = "" }
    struct Label: Encodable { var speaker: String, key: String? = nil }
    /// One look at the talk with what the AI replies, and before it which voices turned out to be another.
    struct Look: Codable {
        var joined: [String: String] = [:]
        var lines: [Said], unnamed: [String], reply: String
    }
    struct Asked: Encodable { var prompts: Int, names: [String: String] }
    struct Heard: Codable {
        var voices: [Voice]
        var known: MyVoice? = nil
    }

    static func all() -> Recorded {
        var recorded = Recorded()
        recorded.on("labels", labels + random()) { given in
            var labels = SpeakerLabels(lines: given.lines.map(real))
            (labels.them, labels.mine, labels.myVoice, labels.microphoneOnly) = (given.them.map(real), given.mine.map(real), given.myVoice, given.microphoneOnly)
            labels.spoken = Dictionary(uniqueKeysWithValues: given.spoken.map { (key($0.key), $0.value) })
            labels.numbers = Dictionary(uniqueKeysWithValues: given.numbers.map { (key($0.key), $0.value) })
            return Shown(userVoice: labels.userVoice, roomVoices: labels.roomVoices.sorted(), tileNames: Dictionary(uniqueKeysWithValues: labels.tileNames.map { (String($0.key), $0.value) }), rooms: labels.rooms.sorted(),
                         unnamed: labels.unnamed.map(text).sorted(), allNumbers: byText(labels.allNumbers), names: byNumber(labels.names))
        }
        recorded.on("clearName", [[:], ["A": 1], ["A": 2], ["A": 4, "B": 1], ["A": 3, "B": 1], ["A": 8, "B": 1, "C": 1], ["A": 8, "B": 1, "C": 2]]) { SpeakerLabels.clearName($0) }
        recorded.on("looksLikeRoom", ["Board Room", "ROOMS", "Room", "Roomy", "Acme TLV", "Conference 4", "חדר ישיבות", "החדר", "ישיבות", "Dana's Huddle", "Mushroom", "", "Lounge-2", "Salle"]) { SpeakerLabels.looksLikeRoom($0) }
        recorded.on("given", given + randomGiven()) { play($0) }
        recorded.on("mayName", maySay) { SpokenNames.mayName([$0.text], participants: $0.participants) }
        recorded.on("label", ["me", "them"].flatMap { side in [nil, 3].flatMap { voice in [true, false].map { Said(side: side, voice: voice, isInRoom: $0) } } }) { said in
            let labeled = self.labeled(said, 0)
            return Label(speaker: labeled.line.speaker, key: labeled.key.map(text))
        }
        recorded.on("spokenNames", looks) { try await ask($0) }
        recorded.on("myVoice", heard) { MyVoice.learned(from: $0.voices.map(real), known: $0.known) }
        return recorded
    }

    // MARK: To and from the file

    private static func side(_ name: String) -> Side { name == "me" ? .me : .them }
    private static func key(_ text: String) -> SpeakerLabels.Key {
        let parts = text.split(separator: ":")
        return .init(side: side(String(parts[0])), voice: Int(parts[1])!)
    }
    private static func text(_ key: SpeakerLabels.Key) -> String { "\(key.side == .me ? "me" : "them"):\(key.voice)" }
    private static func byText<T>(_ values: [SpeakerLabels.Key: T]) -> [String: T] { Dictionary(uniqueKeysWithValues: values.map { (text($0.key), $0.value) }) }
    private static func byNumber(_ values: [UUID: String]) -> [String: String] { Dictionary(uniqueKeysWithValues: values.map { (String(Recorded.number($0.key)), $0.value) }) }
    private static func real(_ line: Line) -> SpeakerLabels.LineFacts { .init(id: Recorded.id(line.id), side: side(line.side), voice: line.voice, seen: line.seen ?? [:], isFinal: line.isFinal ?? true) }
    private static func real(_ voice: Voice) -> SpeakerLabels.VoiceFacts { .init(id: voice.id, direction: voice.direction, seconds: voice.seconds) }
    private static func labeled(_ said: Said, _ index: Int) -> SpokenNames.Labeled {
        .init(key: said.voice.map { .init(side: side(said.side), voice: $0) }, isInRoom: said.isInRoom, time: Date(timeIntervalSinceReferenceDate: Double(index)), text: said.text, side: side(said.side))
    }

    // MARK: By voice, tile and talk

    private static func lines(_ side: String, _ voices: [Int?], from id: Int = 1, _ seen: [[String: Int]?] = []) -> [Line] {
        voices.enumerated().map { Line(id: id + $0, side: side, voice: $1, seen: $0 < seen.count ? seen[$0] : nil) }
    }

    private static let labels: [Labels] = {
        let two = lines("me", [1, 2, nil, 2]), user: [Float] = [1, 0, 0], other: [Float] = [0, 1, 0]
        let mine = [Voice(id: 1, direction: user, seconds: 40), Voice(id: 2, direction: other, seconds: 20)]
        let tile = ["Board Room": 3], ray = ["Ray Miller": 3], acme = ["Acme TLV": 3]
        let same = lines("them", [1, 2, 1, 2], [acme, acme])
        return [
            Labels(lines: []), Labels(lines: two, mine: mine), Labels(lines: two, mine: mine, myVoice: user), Labels(lines: two, mine: mine, myVoice: user, spoken: ["me:2": "Dana", "me:1": "Rafi"]), Labels(lines: two, mine: mine, myVoice: other), Labels(lines: two, mine: mine, myVoice: [0, 0, 1]),
            // Too short, alike, or an echo.
            Labels(lines: two, mine: [mine[0], Voice(id: 2, direction: other, seconds: 19.99)], myVoice: user), Labels(lines: two, mine: [mine[0], Voice(id: 2, direction: [0.7, 0.71, 0], seconds: 30)], myVoice: user), Labels(lines: two, them: [Voice(id: 1, direction: [0, 0.9, 0.4], seconds: 30)], mine: mine, myVoice: user),
            // One tile, several voices.
            Labels(lines: lines("them", [1, 2, 3], [tile, ["Board Room": 4], ray]), spoken: ["them:2": "Dana"]), Labels(lines: same, them: [Voice(id: 1, direction: [1, 0], seconds: 20), Voice(id: 2, direction: [0, 1], seconds: 20)]), Labels(lines: same, them: [Voice(id: 1, direction: [1, 0], seconds: 20), Voice(id: 2, direction: [0.9, 0.1], seconds: 20)]),
            Labels(lines: same), Labels(lines: same, spoken: ["them:1": "Dana", "them:2": "Rafi"]), Labels(lines: same, spoken: ["them:1": "Dana", "them:2": "dana"]), Labels(lines: lines("them", [nil, 1, 1, 2], [tile, ray, ["Tom": 2], ["Ray Miller": 1]])), Labels(lines: lines("them", [1, 1, 1], [ray, ["Tom": 1], nil])),
            Labels(lines: lines("them", [1, nil, 1])), Labels(lines: lines("them", [1, nil, 2])), Labels(lines: lines("them", [1, 2]), numbers: ["them:2": 7, "them:9": 3]), Labels(lines: lines("them", [1, 2]), numbers: ["them:2": 1_233]), Labels(lines: lines("them", [1, 2, 1]), spoken: ["them:1": "Dana"]),
            // Only the microphone.
            Labels(lines: two, mine: mine, microphoneOnly: true), Labels(lines: two, mine: mine, myVoice: user, microphoneOnly: true), Labels(lines: two, mine: mine, myVoice: user, spoken: ["me:2": "Dana"], microphoneOnly: true), Labels(lines: lines("me", [1, nil, 1]), mine: [mine[0]], myVoice: user, microphoneOnly: true),
            Labels(lines: lines("me", [1, nil, 1]), mine: [mine[0]], microphoneOnly: true), Labels(lines: lines("me", [1, 1]), mine: [mine[0]], myVoice: [0.55, 0.835, 0], microphoneOnly: true), Labels(lines: lines("me", [1, 1]), mine: [mine[0]], myVoice: other, microphoneOnly: true),
            // Vectors that can't be compared.
            Labels(lines: two, mine: mine, myVoice: [1, 0]), Labels(lines: two, mine: mine, myVoice: []), Labels(lines: two, mine: mine, myVoice: [0, 0, 0]),
        ]
    }()

    private static func random() -> [Labels] {
        (1...150).map { seed in
            var random = Recorded.Seeded(state: UInt64(seed))
            let tiles = ["Dana Levi", "Board Room", "Acme TLV", "Rafi"], people: [[Float]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [0.8, 0.6, 0], [0.6, 0.64, 0.48]]
            let microphoneOnly = random.hits(4)
            func voices(_ random: inout Recorded.Seeded) -> [Voice] { (1...3).map { Voice(id: $0, direction: random.pick(people), seconds: random.pick([5, 19, 20, 45, 120])) } }
            let lines = (1...Int.random(in: 3...10, using: &random)).map { id in
                let isMe = microphoneOnly || random.hits(3)
                var line = Line(id: id, side: isMe ? "me" : "them", voice: random.hits(5) ? nil : Int.random(in: 1...3, using: &random))
                if !isMe, !random.hits(3) {
                    line.seen = [random.pick(tiles): random.pick([1, 2, 5, 8])]
                    if random.hits(4) { line.seen![random.pick(tiles)] = 1 }
                }
                return line
            }
            var given = Labels(lines: lines, them: voices(&random), mine: voices(&random), myVoice: random.hits(3) ? nil : random.pick(people), microphoneOnly: microphoneOnly)
            for key in ["me:1", "me:2", "them:1", "them:2", "them:3"] {
                if random.hits(5) { given.spoken[key] = random.pick(["Dana", "Omri"]) }
                if random.hits(6) { given.numbers[key] = given.numbers.count * 3 + 2 }
            }
            return given
        }
    }

    // MARK: Names from the user

    private static func play(_ given: Given) -> [Stepped] {
        var names = GivenNames()
        return given.steps.map { step in
            let lines = step.lines.map(real), found = Dictionary(uniqueKeysWithValues: step.found.map { (Recorded.id(Int($0.key)!), $0.value) })
            var shown = names.apply(to: found, lines: lines, microphoneOnly: given.microphoneOnly), isRenamed: Bool?
            if let name = step.name {
                isRenamed = names.rename(step.was, to: name, lines: lines, found: found, shown: shown, microphoneOnly: given.microphoneOnly)
                shown = names.apply(to: found, lines: lines, microphoneOnly: given.microphoneOnly)
            }
            return Stepped(isRenamed: isRenamed, shown: byNumber(shown), voices: byText(names.voices))
        }
    }

    private static func step(_ lines: [Line], _ found: [String?], _ was: String? = nil, _ name: String? = nil) -> Step {
        Step(lines: lines, found: Dictionary(uniqueKeysWithValues: zip(lines, found).compactMap { line, name in name.map { (String(line.id), $0) } }), was: was, name: name)
    }

    private static let given: [Given] = {
        let one = lines("them", [1, 2, 1, 1]), three = Array(one.prefix(3)), someone = TranscriptLine.someone
        let both = [Line(id: 1, side: "them"), Line(id: 2, side: "me")], mic = [Line(id: 1, side: "me"), Line(id: 2, side: "me", voice: 3), Line(id: 3, side: "me")]
        let swap = lines("them", [1, 2]), unsure = [Line(id: 1, side: "them", voice: 1), Line(id: 2, side: "them", voice: 1, isFinal: false)]
        return [
            Given(steps: [step(three, ["Speaker 2", "Speaker 3", "Speaker 2"]), step(three, ["Speaker 2", "Speaker 3", "Speaker 2"], "Speaker 2", "Dana"), step(one, ["Omar", "Speaker 3", "Omar", "Omar"]), step(one, ["D. L.", "Rafi", "Omar", "D. L."], "Dana", "Dina"), step(one, ["Speaker 2", "Rafi", "Omar", nil], "Dana", "Lea")]),
            Given(steps: [step(lines("them", [1, 1, 1, 1]), ["Dana", "Omar", "Dana", "Omar"], "Dana", "Dina"), step(lines("them", [1, 1, 1, 1, 1, 1]), ["Dana", "Omar", "Dana", "Omar", "Omar", "Dana"])]),
            Given(steps: [("Speaker 2", "Dana"), ("Speaker 3", "Omar"), ("Dana", "x"), ("Omar", "Dana"), ("x", "Omar")].map { step(swap, ["Speaker 2", "Speaker 3"], $0.0, $0.1) } + [step(lines("them", [1, 2, 1, 2]), ["Speaker 2", "Speaker 3", "Speaker 2", "Speaker 3"])]),
            Given(steps: [step(both, [nil, nil], nil, "Dana"), step(both + [Line(id: 3, side: "them", voice: 1)], []), step(both + lines("them", [1, 2, 1, nil], from: 3), [nil, nil, "Speaker 2", "Speaker 3", "Speaker 2", nil])]),
            Given(microphoneOnly: true, steps: [step(mic, [someone, nil], someone, "Dana"), step(mic, [someone, nil, someone]), step(mic, [someone, nil, someone], nil, "Tom")]),
            Given(steps: [step(unsure, ["Speaker 2", "Speaker 2"], "Speaker 2", "Dana"), step(unsure, [nil, nil]), step(unsure, [nil, "Rafi"], "Nobody", "Tom")]), Given(steps: [step(both, [nil, nil], nil, "")]),
            // Four lines in five of a voice.
            Given(steps: [step(lines("them", [1, 1, 1, 1, 1]), ["A", "A", "A", "A", "B"], "A", "Dana"), step(lines("them", [1, 1, 1, 1, 1, 1]), ["A", "A", "A", "A", "B", "C"])]), Given(steps: [step(lines("them", [1, 1, 1, 1]), ["A", "A", "A", "B"], "A", "Dana"), step(lines("them", [1, 1, 1, 1, 1]), ["A", "A", "A", "B", "C"])]),
        ]
    }()

    private static func randomGiven() -> [Given] {
        (1...60).map { seed in
            var random = Recorded.Seeded(state: UInt64(1_000 + seed)), all: [Line] = [], steps: [Step] = []
            let names = ["Speaker 2", "Speaker 3", "Dana", "Rafi", "Omri"], microphoneOnly = random.hits(5)
            for _ in 0..<5 {
                for _ in 0..<Int.random(in: 1...3, using: &random) { all.append(Line(id: all.count + 1, side: microphoneOnly || random.hits(3) ? "me" : "them", voice: random.hits(4) ? nil : random.pick([1, 2]), isFinal: random.hits(6) ? false : nil)) }
                let found: [String?] = all.map { line in random.hits(4) ? nil : line.voice.map { random.hits(6) ? random.pick(names) : names[$0 - 1] } }
                steps.append(random.hits(3) ? step(all, found) : step(all, found, random.hits(5) ? nil : random.pick(names), random.pick(names)))
            }
            return Given(microphoneOnly: microphoneOnly, steps: steps)
        }
    }

    // MARK: Names from the talk

    private static let maySay: [May] = [
        "", "My name is tom", "this is it", "This is", "I'm late", "I’m late", "i am", "over here", "Here we go", "Thanks", "hey you", "They hid it", "hi there", "chi square", "שמי דנה", "קוראים לי דנה", "אני כאן", "אני", "תודה", "היית", "היי",
        "So dana agreed", "So Dana agreed", "Dana agreed", "Yes. Dana agreed", "Yes, Dana agreed", "Yes… Dana agreed", "So I agreed", "So It works", "So Its works", "we met  Dana", "we met\nDana", "a b c", "so É is", "so Élan is", "the van of rafi", "al said", "הרכב של נועם", "מה דנה חושבת", "ודנה תשלח", "רפי אמר", "he met nóam", "דנה כאן", "שלום לכולם", "מדברת דנה", "זה הכל", "ok 中文字 yes",
    ].flatMap { text in [[], ["Dana Levi", "Rafi Al", "נועם"]].map { May(text: text, participants: $0) } }

    private static func ask(_ looks: [Look]) async throws -> [Asked] {
        final class Count: @unchecked Sendable { var value = 0 }
        let spoken = SpokenNames(), count = Count()
        var asked: [Asked] = [], number = 0
        for look in looks {
            if !look.joined.isEmpty { spoken.follow { key in look.joined[text(key)].map(Self.key) ?? key } }
            let assistant = RecordedAssistant { _ in
                count.value += 1
                return AssistantReply(text: look.reply, json: Data(look.reply.utf8), usage: .init())
            }
            count.value = 0
            let lines = look.lines.map { said in number += 1; return labeled(said, number) }
            await spoken.finish(lines, unnamed: Set(look.unnamed.map(Self.key)), participants: [], userName: "Noa", language: .english, using: assistant)
            asked.append(Asked(prompts: count.value, names: byText(spoken.names)))
        }
        return asked
    }

    private static let looks: [[Look]] = {
        func reply(_ names: (String, Int, String)...) -> String {
            "{\"speakers\":[" + names.map { #"{"label":"\#($0.0)","name":"\#($0.2)","evidence":[{"kind":"introduced","line":\#($0.1),"said":"\#($0.2)"}]}"# }.joined(separator: ",") + "]}"
        }
        let dana = [Said(side: "me", text: "Who is there?"), Said(side: "them", voice: 1, text: "Hi, this is Dana."), Said(side: "them", voice: 2, text: "And this is Rafi.")]
        let omri = [Said(side: "me", text: "Who is there?"), Said(side: "them", voice: 1, text: "Hi, this is Omri."), Said(side: "me", voice: 3, isInRoom: true, text: "I'm Tom.")]
        let first = Look(lines: dana, unnamed: ["them:1", "them:2"], reply: reply(("Voice 1", 1, "Dana"), ("Voice 2", 2, "Rafi")))
        let other = Look(lines: omri, unnamed: ["them:1"], reply: reply(("Voice 1", 1, "Omri"), ("Room voice 3", 2, "Tom")))
        let again = Look(lines: dana, unnamed: ["them:1"], reply: reply(("Voice 1", 1, "Dana")))
        return [
            [first], [first, other], [first, other, again], [other, first, again, other, other], [Look(lines: dana, unnamed: [], reply: first.reply)], [Look(lines: [Said(side: "them", voice: 1, text: "nothing much")], unnamed: ["them:1"], reply: first.reply)], [Look(lines: dana, unnamed: ["them:1"], reply: "nonsense"), first],
            // Two voices become one: what both were called counts together.
            [first, Look(joined: ["them:2": "them:1"], lines: dana, unnamed: ["them:1"], reply: reply())], [first, again, Look(joined: ["them:2": "them:1"], lines: dana, unnamed: ["them:1"], reply: reply())], [Look(lines: dana, unnamed: ["them:1"], reply: reply(("Unknown voice", 1, "Dana"), ("Me", 0, "Noa")))],
        ]
    }()

    // MARK: The user's voice

    private static let heard: [Heard] = {
        func voice(_ id: Int, _ direction: [Float], _ seconds: Double) -> Voice { Voice(id: id, direction: direction, seconds: seconds) }
        let known = MyVoice(voice: [1, 0, 0], calls: 1), near: [Float] = [0.9, 0.3, 0.1]
        return [
            Heard(voices: []), Heard(voices: [voice(1, near, 59.9)]), Heard(voices: [voice(1, near, 60)]), Heard(voices: [voice(1, near, 80), voice(2, [0, 1, 0], 20)]), Heard(voices: [voice(1, near, 79), voice(2, [0, 1, 0], 20)]), Heard(voices: [], known: known), Heard(voices: [voice(1, near, 29)], known: known), Heard(voices: [voice(1, near, 30)], known: known),
            Heard(voices: [voice(1, [0.8, 0.6, 0], 90)], known: known), Heard(voices: [voice(1, near, 30), voice(2, [0.95, 0.1, 0.2], 40)], known: MyVoice(voice: [1, 0, 0], calls: 9)), Heard(voices: [voice(1, near, 30)], known: MyVoice(voice: [1, 0, 0], calls: 40)), Heard(voices: [voice(1, near, 30)], known: MyVoice(voice: [1, 0, 0], calls: 0)), Heard(voices: [voice(1, [1, 0], 30)], known: known),
        ]
    }()
}
