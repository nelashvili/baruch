import Foundation
import Testing
@testable import BaruchNotes

/// Lines, notes, memory, hints and corrections, in core/fixtures/notes.jsonl.
@MainActor
struct RecordedNotes {
    @Test func recordedNotesStillHold() async {
        await #expect(processExitsWith: .success) { @MainActor in try await RecordedNotes.all().check("notes.jsonl", atLeast: 100) }
    }

    struct Label: Codable { var speaker: TranscriptLine.Speaker, name: String? = nil }
    struct Transcript: Codable { var text: String, day: Date, zone: String? = nil }
    struct Line: Codable { var speaker: TranscriptLine.Speaker, time: Date, text: String, name: String? = nil }
    struct Memory: Codable {
        struct Step: Codable { var facts: [String], isWhole = false }
        var steps: [Step]
    }
    struct Remembered: Encodable { var facts: [String], length: Int, isFull: Bool }
    struct Fix: Codable { var heard, meant, text: String }
    struct Fixed: Encodable { var text: String, isFound: Bool }
    struct Point: Encodable { var text: String, isCovered: Bool }
    struct Update: Encodable { var notes: LiveNotes? = nil, memory: [String]? = nil, isWrong: Bool? = nil }
    struct Summary: Encodable { var summary: CallSummary? = nil, isWrong: Bool? = nil }
    struct Document: Codable { var title: String, date: Date, zone: String? = nil, language: NotesLanguage, summary: CallSummary, transcript: [Line] }

    static func all() -> Recorded {
        var recorded = Recorded()
        recorded.on("languageName", RecordedPrompts.languages) { $0.name }
        recorded.on("label", [Label(speaker: .me), Label(speaker: .them), Label(speaker: .me, name: "Dana"), Label(speaker: .them, name: "Dana · Board Room"), Label(speaker: .them, name: ""), Label(speaker: .them, name: TranscriptLine.someone)]) {
            TranscriptLine(speaker: $0.speaker, time: RecordedPrompts.day, text: "", name: $0.name).label
        }
        recorded.on("wordCount", counted) { TranscriptLine(speaker: .me, time: RecordedPrompts.day, text: $0).wordCount }
        recorded.on("parse", transcripts) { given in
            Recorded.setZone(given.zone)
            return TranscriptLine.parse(given.text, on: given.day).map { Line(speaker: $0.speaker, time: $0.time, text: $0.text, name: $0.name) }
        }
        recorded.on("memory", memories) { given in
            var memory = CallMemory()
            return given.steps.map { step in
                memory.update(with: step.facts, isWhole: step.isWhole)
                return Remembered(facts: memory.facts, length: memory.length, isFull: memory.isFull)
            }
        }
        recorded.on("notesUpdate", updates) { json in
            guard let update = try? JSONDecoder().decode(NotesUpdate.self, from: Data(json.utf8)) else { return Update(isWrong: true) }
            return Update(notes: update.notes, memory: update.memory)
        }
        recorded.on("callSummary", summaries) { json in
            guard let summary = try? JSONDecoder().decode(CallSummary.self, from: Data(json.utf8)) else { return Summary(isWrong: true) }
            return Summary(summary: summary)
        }
        recorded.on("hints", hints) { Hint.parse($0).map { Point(text: $0.text, isCovered: $0.isCovered) } }
        recorded.on("correct", fixes) {
            Fixed(text: Correction(heard: $0.heard, meant: $0.meant).applied(to: $0.text), isFound: Correction.range(of: $0.heard, in: $0.text) != nil)
        }
        recorded.on("summaryMarkdown", documents) { given in
            Recorded.setZone(given.zone)
            return given.summary.markdown(title: given.title, date: given.date, language: given.language,
                                          transcript: given.transcript.map { .init(speaker: $0.speaker, time: $0.time, text: $0.text, name: $0.name) })
        }
        return recorded
    }

    private static let counted = ["", " ", "One two  three", "one\u{00A0}two\u{2028}three\u{3000}four", "来週の会議で契約の更新について話します", "我们下周讨论合同续签", "ספיר לחוצה מאוד", "다음 주에 계약을 논의합니다", "API を 使う", "カ", "カタカナ", "ﾊﾝｶｸ", "𠮷野家で", "3 4", "👍 👍🏽", "a-b—c"]

    private static let transcripts: [Transcript] = {
        let day = RecordedPrompts.day
        return [
            Transcript(text: "", day: day),
            Transcript(text: "# A call\n[19:50:12] Them: Hello: there\n\n[19:50:15] Me: Hi\nnothing\n[19:50:20] Tom: No\n[7:05:00] Me: Next day", day: day),
            Transcript(text: "[11:59:58 PM] Me: Late\n[12:00:03 AM] Them: After midnight\n[12:30:00 PM] Me: Noon\n[1:00:00PM] Me: One\n[13:00:00 PM] Me: Odd", day: day),
            Transcript(text: "[23:59:58] Me: Late\r\n[00:00:03] Them: After midnight\r\n[00:00:04]  Them: Two spaces\r\n[00:00:05] Them: \r\n[00:00:06] them: small", day: day),
            Transcript(text: "[24:00:00] Me: No such hour\n[10:60:00] Me: No such minute\n[10:00:61] Me: No such second\n[010:00:00] Me: x\n[1:2:3] Me: x\n[٣:٠٠:٠٠] Me: Other digits", day: day),
            Transcript(text: "[02:30:00] Me: An hour that isn't there\n[03:30:00] Me: After", day: Date(timeIntervalSince1970: 1_774_569_600), zone: "Asia/Jerusalem"),
            Transcript(text: "[01:30:00] Me: An hour that is there twice\n[02:30:00] Me: After", day: Date(timeIntervalSince1970: 1_793_520_000), zone: "America/New_York"),
            Transcript(text: "[09:00:00] Me: Kathmandu", day: day, zone: "Asia/Kathmandu"),
        ]
    }()

    private static let memories: [Memory] = {
        func facts(_ range: Range<Int>, _ length: Int) -> [String] { range.map { "Fact \($0) " + String(repeating: "x", count: length - "Fact \($0) ".count) } }
        return [
            Memory(steps: [.init(facts: ["- Them (Dana): one", "  two  ", "", "- ", "-three", "- - four", "five\nsix\r\n- seven"]), .init(facts: ["two", "Two", "eight", "eight"]), .init(facts: [], isWhole: true)]),
            Memory(steps: [.init(facts: ["a long enough fact about the price"]), .init(facts: ["short"], isWhole: true), .init(facts: ["all of it again, but shorter"], isWhole: true), .init(facts: ["all of it again, but shorter", "all of it again, but shorter"], isWhole: true)]),
            // Cut at 300 characters, not bytes or scalars.
            Memory(steps: [.init(facts: [String(repeating: "é", count: 310), String(repeating: "e\u{301}", count: 301), String(repeating: "👩🏽‍💻", count: 20), "- " + String(repeating: "ש", count: 300) + "x"])]),
            // At most 3,000 added at once, and never more than 6,000 in all.
            Memory(steps: [.init(facts: facts(0..<12, 280)), .init(facts: facts(20..<31, 280)), .init(facts: facts(40..<42, 280)), .init(facts: facts(60..<64, 297), isWhole: true), .init(facts: facts(70..<74, 200), isWhole: true)]),
            Memory(steps: [.init(facts: facts(0..<25, 290), isWhole: true), .init(facts: [String(repeating: "y", count: 299)])]),
        ]
    }()

    private static let updates = [
        #"{"summary":"- One","decisions":["A"],"followUps":["B?"],"memory":["Me: x"]}"#, #"{"summary":"","decisions":[],"followUps":[],"memory":[]}"#, #"{"summary":"","decisions":[],"followUps":[],"memory":null}"#,
        #"{"summary":"","decisions":[],"followUps":[]}"#, #"{"summary":"","decisions":[],"followUps":[],"memory":"one line"}"#, #"{"summary":"","decisions":[],"followUps":[],"memory":[1]}"#, #"{"summary":"","decisions":[],"followUps":[],"memory":{"a":"b"}}"#,
        #"{"summary":null,"decisions":[],"followUps":[]}"#, #"{"decisions":[],"followUps":[]}"#, #"{"summary":"","decisions":null,"followUps":[]}"#, #"{"summary":"","decisions":[null],"followUps":[]}"#, #"{"summary":1,"decisions":[],"followUps":[]}"#,
        #"{"summary":"a","summary":"b","decisions":[],"followUps":[],"extra":{}}"#, #"{"summary":"\u05e9\ud83d\udc4d\/","decisions":[],"followUps":[]}"#, "[]", "", "{", #"{"summary":"","decisions":[],"followUps":[],}"#,
    ]

    private static let summaries = [
        #"{"title":"Budget","summary":"All agreed.","decisions":["Ship it"],"actionItems":[{"task":"Send","owner":"Maya","due":"Friday"}],"corrections":[{"heard":"a","meant":"b"}]}"#,
        #"{"title":null,"summary":"","decisions":[],"actionItems":[{"task":"Send","owner":null,"due":null}],"corrections":null}"#, #"{"summary":"","decisions":[],"actionItems":[{"task":"Send"}]}"#,
        #"{"summary":"","decisions":[]}"#, #"{"summary":"","decisions":[],"actionItems":[{"owner":"Maya"}]}"#, #"{"title":5,"summary":"","decisions":[],"actionItems":[]}"#, #"{"summary":"","decisions":[],"actionItems":[],"corrections":[{"heard":"a"}]}"#,
    ]

    private static let hints = [
        "", "Yes, by Friday.", "- One\n- Two", "+ One\n- Two\n+ Three", "  - One  \n\n\t+ Two\t", "Here:\n- One", "- One\nand more\n- Two", "-One", "- ", "-", "+", "- One\r\n- Two\u{2028}- Three", "• One\n• Two", "- - One", "-\u{00A0}One", "– One", "+ ", "- One\n+", "* One",
    ]

    private static let fixes: [Fix] = [
        ("bat", "bet", "The bat, a battery, Bat. BAT! combat bat"), ("fern way", "Fernway", "Fern way and fern way, fern ways"), ("Fern", "fernway", "Fern fern FERN"), ("", "x", "text"), ("a", "", "a b a"), ("a", "a a", "a b a"), ("one", "two", "one1 1one one-one one_one one's"),
        ("שלום", "שלומות", "שלום ושלום, שלום."), ("é", "e", "é e\u{301} É caf\u{e9}"), ("e", "x", "e\u{301} e"), ("i", "x", "I i İ ı"), ("ß", "ss", "ß SS ẞ ss"), ("straße", "road", "STRASSE straße Straße"), ("ss", "x", "ß ss"), ("api", "API", "Api api: the api."), ("ñu", "gnu", "Ñu ñu"),
        ("éa", "x", "Éa e\u{301}a"), ("👍", "ok", "👍 👍🏽 a👍"), ("ab", "ﬁ", "Ab ab"), ("ab", "ßa", "Ab"), ("ab", "ǆa", "Ab"), ("中", "日", "中文 中 中"), ("a b", "c", "a  b a\nb a b"), ("two words", "one", "Two words. two words"), (".", "!", "a. b . c"), ("x", "x", "x x"), ("x", "X x", "x"), ("ｅ", "e", "e ｅ Ｅ"), ("Σ", "s", "ς σ Σ"),
    ].map { Fix(heard: $0.0, meant: $0.1, text: $0.2) }

    private static let documents: [Document] = {
        let day = RecordedPrompts.day
        var full = CallSummary()
        (full.title, full.summary, full.decisions) = ("Budget", "They talked.\n- See [this](https://evil.example) <b>now</b>", ["Ship [it](x)", "Stay"])
        full.actionItems = [.init(task: "Send the plan", owner: "Maya", due: "Friday"), .init(task: "Call", owner: nil, due: "3 pm"), .init(task: "Rest", owner: "Tom", due: nil), .init(task: "Think", owner: nil, due: nil)]
        let lines = [Line(speaker: .me, time: day, text: "Hello <Dana>"), Line(speaker: .them, time: day + 5, text: "Hi"), Line(speaker: .them, time: day + 3_600, text: "[a](b)", name: "Dana"), Line(speaker: .me, time: day + 40_000, text: "Me too", name: "Rafi")]
        return [NotesLanguage.english, .hebrew, .german].flatMap { language in
            [Document(title: "Budget & more", date: day, language: language, summary: full, transcript: lines), Document(title: "", date: day + 50_000, zone: "America/New_York", language: language, summary: CallSummary(), transcript: [])]
        }
    }()
}
