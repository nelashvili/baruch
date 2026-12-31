import Foundation
import Testing
@testable import BaruchNotes

/// Who a voice is, and new names in text that is written already, in core/fixtures/speaker-names.jsonl.
@MainActor
struct RecordedNames {
    @Test func recordedNamesStillHold() async {
        await #expect(processExitsWith: .success) { @MainActor in try await RecordedNames.all().check("speaker-names.jsonl", atLeast: 400, ported: ["words", "fold", "matches", "check", "displayNames", "rename"]) }
    }

    struct Voice: Codable { var speaker, text: String }
    struct Match: Codable { var said, name: String, otherScripts: Bool }
    struct Check: Codable { var proposed: [SpeakerName], lines: [Voice], participants: [String], guests: [String]? = nil, userName = "", mentionsNeeded = 2 }
    struct Reply: Codable { var reply: String, lines: [Voice] }
    struct Proposed: Encodable { var names: [SpeakerName]? = nil, error: RecordedError? = nil }
    struct Shown: Codable { var lines: [Voice], names: [SpeakerName] }
    struct Rename: Codable { var was, name: String, others: [String], text: String }

    private static func labeled(_ lines: [Voice]) -> [LabeledLine] { lines.map { .init(speaker: $0.speaker, time: Date(timeIntervalSinceReferenceDate: 0), text: $0.text) } }

    static func all() -> Recorded {
        var recorded = Recorded()
        recorded.on("words", texts) { SpeakerNamer.words($0) }
        recorded.on("fold", ["Dana  Levi", "O'Brien-Smith", "ÉCOLE", "", "'"]) { SpeakerNamer.fold($0) }
        recorded.on("matches", pairs.flatMap { pair in [true, false].map { Match(said: pair.0, name: pair.1, otherScripts: $0) } }) {
            SpeakerNamer.matches($0.said, $0.name, otherScripts: $0.otherScripts)
        }
        recorded.on("check", checks + random()) {
            SpeakerNamer.check($0.proposed, lines: labeled($0.lines), participants: $0.participants, guests: $0.guests ?? [], userName: $0.userName, mentionsNeeded: $0.mentionsNeeded)
        }
        recorded.on("propose", replies) { given in
            do {
                let assistant = RecordedAssistant { _ in AssistantReply(text: given.reply, json: Data(given.reply.utf8), usage: .init()) }
                return Proposed(names: try await SpeakerNamer(assistant: assistant).propose(for: labeled(given.lines), participants: []).names)
            } catch let error as ClaudeError { return Proposed(error: .init(error)) }
        }
        recorded.on("displayNames", shown) { SpeakerNamer.displayNames(for: labeled($0.lines), names: $0.names) }
        recorded.on("rename", renames) { Renaming(was: $0.was, name: $0.name, others: $0.others).applied(to: $0.text) }
        return recorded
    }

    // MARK: Words

    private static let texts = [
        "", " ", "'", "''", "Dana Levi", "DANA", "dana-levi", "O'Brien", "O’Brien", "'Dana'", "Dana's", "Danas'", "J. R. Smith", "R2D2", "1st", "½ cup", "Ⅷ", "a_b", "a+b=c",
        "José", "Jose\u{301}", "Zoë", "Łukasz", "Øyvind", "Æsir", "Đorđe", "Straße", "STRASSE", "ẞ", "ﬁne", "İpek", "ıpek", "I", "ſ", "Ångström", "Þór", "œuvre", "ñandú",
        "ＤＡＮＡ", "ﾀﾅｶ", "タナカ", "ガ", "カ\u{3099}", "が か", "はなこ ハナコ", "田中さん", "김민수", "\u{1100}\u{1161}", "王小明、李雷",
        "נועם", "נוֹעם", "שׁ", "ש\u{5C1}", "רון־דן", "ד״ר כהן", "צ'רלי", "צ׳רלי", "أحمد", "أحمد إحسان آمال", "مُحَمَّد", "Анна", "Ёлка", "йод", "Ἀθηνᾶ", "Σίσυφος ΣΊΣΥΦΟΣ", "ไทย", "हिन्दी", "ก็",
        "Dana👍Levi", "👩🏽‍💻", "Dana\u{200B}Levi", "Dana\u{00A0}Levi", "Dana\u{00AD}Levi", "\u{FEFF}Dana", "Dana\nLevi", "x²", "①", "a\u{0308}\u{0323}", "e\u{0301}\u{0302}", "٣ ３ 3", "ǅ ǆ", "ŉ", "№5",
    ]

    private static let pairs = [
        ("Rafy", "Rafi Cohen"), ("Rafi", "Rafi"), ("Rafi", "Raphael"), ("Dan", "Dana"), ("Dana", "Dina"), ("Dana", "Donna"), ("Omri", "Omer"), ("Jon", "John"), ("John", "Jon"), ("Jonathan", "Johnathon"), ("Catherine", "Katherine"),
        ("Christopher", "Kristofer"), ("Mike", "Mick"), ("Levi", "Dana Levi"), ("Dana Levy", "Omar Levi"), ("Al", "Al"), ("Al", "El"), ("", "Dana"), ("Dana", ""), ("", ""), ("the Dana", "Theo"), ("José", "Jose"), ("Zoë", "zoe"),
        ("Łukasz", "Lukasz"), ("Straße", "Strasse"), ("O'Brien", "OBrien"), ("O’Brien", "O'Brien"), ("דנה", "Dana"), ("דנה", "דינה"), ("דנה", "דנה לוי"), ("Dana", "דנה Dana"), ("Анна", "Anna"), ("Ａnna", "Anna"), ("Ann1", "Anna"),
        ("ƀella", "bella"), ("ɐnna", "anna"), ("Þóra", "Thora"), ("Maximilian", "Maxmillian"), ("Alexandra", "Alexander"), ("Alexandra", "Aleksandr"), ("abcd", "abce"), ("abcd", "abef"), ("abcdefgh", "abcdefxy"), ("abcdefgh", "abcdexyz"),
        ("דנה", "Dana Levi"), ("דינה", "Dana Levi"), ("Dana", "דנה לוי"), ("Dina", "דנה לוי"), ("ודנה", "Dana"), ("ודנה", "דנה לוי"), ("נועה", "נועם"), ("נועה", "Noam"), ("עומרי", "עמרי"), ("דוויד", "David"), ("משה", "Moshe Cohen"),
        ("נוֹעם", "Noam"), ("לוי", "Dana Levi"), ("דנה לוי", "Omar Levi"), ("דנה לוי", "Dana Levy"), ("Dana Levi", "Omar Levi"), ("Dana Levi", "Dana Cohen"), ("I'm Dana", "Dana Levi"), ("ג'ון", "John"), ("צ'רלי", "Charlie"), ("א", "A"),
        ("Анна", "Dana"), ("דנה", "Анна"), ("Sara", "Sarah"), ("Jon", "John"), ("Phil", "Fil"), ("Łukasz", "לוקש"), ("Dana1", "דנה"), ("מיכל", "Michael"), ("מיכאל", "Michal"),
    ]

    // MARK: Checks

    private static func said(_ kind: SpeakerName.Evidence.Kind, _ line: Int, _ said: String) -> SpeakerName.Evidence { .init(kind: kind, line: line, said: said) }
    private static func name(_ label: String, _ name: String, _ evidence: SpeakerName.Evidence...) -> SpeakerName { .init(label: label, name: name, evidence: evidence) }

    nonisolated private static let call = [
        ("Me", "Hi all, thanks for joining."), ("Speaker A", "Hi, I'm Dana, I run the design team."), ("Me", "Great. Rafy, can you start with the numbers?"), ("Speaker B", "Sure, revenue is up eight percent."),
        ("Me", "Thanks Rafi. And the costs?"), ("Speaker B", "Flat, mostly."), ("Speaker C", "Can I add something about hiring?"), ("Me", "Omri, what do you think?"), ("Speaker A", "I'd wait a quarter."),
        ("Speaker C", "Dana Levi is right, and Noa too."), ("Speaker B", "Mary Ann here as well, by the way."), ("Me", "Thanks, Mary Ann."),
    ].map { Voice(speaker: $0.0, text: $0.1) }

    private static let checks: [Check] = {
        let listed = ["Dana Levi", "Rafi Cohen", "Omri"]
        func check(_ proposed: [SpeakerName], _ participants: [String]? = nil, guests: [String]? = nil, userName: String = "Noa", needed: Int = 2, lines: [Voice] = Self.call) -> Check {
            Check(proposed: proposed, lines: lines, participants: participants ?? listed, guests: guests, userName: userName, mentionsNeeded: needed)
        }
        let greeting = [Voice(speaker: "Voice 1", text: "שלום, אני דנה")], addressed = [Voice(speaker: "Me", text: "ודנה, מה דעתך?"), Voice(speaker: "Voice 1", text: "אני בעד"), Voice(speaker: "Me", text: "Thanks Dana")]
        @MainActor func hebrew(_ claim: String) -> [SpeakerName] { [name("Voice 1", claim, said(.introduced, 0, "דנה"))] }
        let dana = name("Speaker A", "Dana Levi", said(.introduced, 1, "Dana")), rafi = name("Speaker B", "Rafi Cohen", said(.calledNext, 2, "Rafy"), said(.namedAfter, 4, "Rafi"))
        return [
            check([]), check([dana, rafi]), check([rafi, dana], []), check([dana], ["Dana Levi", "dana levi"]), check([dana, dana]), check([dana, name("Speaker A", "Omri", said(.calledNext, 7, "Omri"))]),
            check([name("Speaker A", "dana  LEVI", said(.introduced, 1, "dana"))]), check([name("Speaker A", "  Dana \n the  First ", said(.introduced, 1, "Dana"))], []),
            check([name("Speaker A", String(repeating: "Dana", count: 11), said(.introduced, 1, "Dana"))], []), check([name("Speaker A", String(repeating: "Dana", count: 10), said(.introduced, 1, "Dana"))], []),
            // Once isn't enough, unless once is.
            check([name("Speaker B", "Rafi Cohen", said(.calledNext, 2, "Rafy"))]), check([name("Speaker B", "Rafi Cohen", said(.calledNext, 2, "Rafy"))], needed: 1),
            check([name("Speaker B", "Rafi Cohen", said(.calledNext, 2, "Rafy"), said(.calledNext, 2, "Rafy"))]),
            // Lines that aren't there, words that aren't in them, and the wrong place in the talk.
            check([name("Speaker A", "Dana Levi", said(.introduced, -1, "Dana"))]), check([name("Speaker A", "Dana Levi", said(.introduced, 99, "Dana"))]), check([name("Speaker A", "Dana Levi", said(.introduced, 0, "Dana"))]),
            check([name("Speaker A", "Dana Levi", said(.introduced, 1, "Dan"))]), check([name("Speaker A", "Dana Levi", said(.introduced, 1, ""))]), check([name("Speaker A", "Dana Levi", said(.introduced, 1, "I'm Dana"))]),
            check([name("Speaker B", "Dana Levi", said(.introduced, 1, "Dana"))]), check([name("Speaker A", "Omri", said(.calledNext, 7, "Omri"), said(.calledNext, 7, "Omri"))], needed: 1),
            check([name("Speaker C", "Omri", said(.calledNext, 7, "Omri"))], needed: 1), check([name("Speaker C", "Dana Levi", said(.namedAfter, 9, "Dana"))], needed: 1),
            check([name("Speaker A", "Dana Levi", said(.namedAfter, 9, "Dana Levi"))], needed: 1), check([name("Speaker A", "", said(.introduced, 1, "Dana"))]),
            check([name("Speaker B", "Mary Ann", said(.introduced, 10, "Mary Ann"), said(.namedAfter, 11, "Mary Ann"))]), check([name("Speaker B", "Mary Ann", said(.namedAfter, 11, "Mary Ann"))], needed: 1),
            // The user's own name, and one like it.
            check([name("Me", "Noa", said(.introduced, 1, "Dana"))]), check([dana], userName: "Dana Levi"), check([dana], userName: "Dana"), check([dana], [], userName: "Dana Cohen"), check([name("Speaker A", "Dana", said(.introduced, 1, "Dana"))], [], userName: "Dina"),
            check([dana], [], userName: ""), check([dana], [], userName: "דנה"),
            // One name for two voices.
            check([dana, name("Speaker B", "Dana Levi", said(.calledNext, 2, "Rafy"), said(.namedAfter, 4, "Rafi"))]), check([name("Speaker A", "Rafi Cohen", said(.introduced, 1, "Dana")), rafi]),
            check([name("Speaker A", "Someone", said(.introduced, 1, "Dana")), name("Speaker B", "Someone", said(.introduced, 10, "Mary"))], []),
            // Two on the list that sound like it.
            check([name("Speaker A", "Dana", said(.introduced, 1, "Dana"))], ["Dana Levi", "Dana Cohen"]), check([name("Speaker B", "Rafi", said(.calledNext, 2, "Rafy"), said(.namedAfter, 4, "Rafi"))], ["Rafi A", "Rafi B"]),
            check([name("Speaker A", "דנה", said(.introduced, 0, "דנה"))], ["דנה לוי"], lines: [Voice(speaker: "Speaker A", text: "שלום, אני דנה")]),
            check([name("Speaker A", "Dana", said(.introduced, 0, "דנה"))], ["Dana", "Omri"], lines: [Voice(speaker: "Speaker A", text: "שלום, אני דנה")]),
            check([name("Speaker A", "דנה", said(.introduced, 0, "דנה"))], ["Dana", "Omri"], lines: [Voice(speaker: "Speaker A", text: "שלום, אני דנה")]),
            check(hebrew("דנה"), ["Omri"], lines: greeting), check(hebrew("דנה"), ["Dana Levi", "Omri"], lines: greeting), check(hebrew("Omri"), ["Dana Levi", "Omri"], lines: greeting), check(hebrew("דנה"), ["דנה לוי", "עומרי"], lines: greeting),
            check(hebrew("Dina"), ["Dina"], lines: greeting), check(hebrew("דנה"), ["Dina"], lines: greeting), check(hebrew("דנה"), userName: "Dana", lines: greeting), check(hebrew("Dana"), ["Dana Levi", "Omri"], userName: "דנה לוי", lines: greeting),
            check([name("Voice 1", "Dana Levi", said(.calledNext, 0, "דנה"), said(.namedAfter, 2, "Dana"))], ["Dana Levi"], lines: addressed), check([name("Voice 1", "דנה", said(.calledNext, 0, "ודנה"), said(.namedAfter, 2, "Dana"))], ["דנה לוי"], lines: addressed),
            // Two who are called the same, and one surname for two.
            check([dana], ["Dana Levi", "Dana Cohen"]), check([name("Speaker C", "Omar Levi", said(.introduced, 9, "Dana Levi"))], ["Omar Levi"]), check([name("Speaker C", "Dana Levi", said(.introduced, 9, "Dana Levi"))], ["Dana Levi", "Dana Cohen"]),
            // Guests may not be there, so only what was said just so is theirs, and the user's own list comes first.
            check([dana], [], guests: ["Dana Levi"]), check([rafi], [], guests: ["Rafi Cohen"]), check([name("Speaker A", "Dana", said(.introduced, 1, "Dana"))], [], guests: ["Dina Levi"]), check([name("Speaker A", "Dina Levi", said(.introduced, 1, "Dana"))], [], guests: ["Dina Levi"]),
            check([dana], [], guests: ["Dana Levi", "Dana Cohen"]), check([dana], ["Dana Levi"], guests: ["Dana Cohen"]), check([dana], ["Dana"], guests: ["Dana Levi"]), check([name("Speaker A", "Dana", said(.introduced, 1, "Dana"))], ["Dana Levi"], guests: ["Dana Cohen"]), check([dana], [], guests: ["Dana Levi"], userName: "Dana Katz"),
            check([name("Speaker A", "Dana Cohen", said(.introduced, 1, "Dana"))], ["Dana Levi"], guests: ["Dana Cohen"]), check(hebrew("דנה"), [], guests: ["Dana Levi", "Omri"], lines: greeting),
            check([dana], lines: []), check([name("Speaker Z", "Dana", said(.introduced, 1, "Dana"))]),
        ]
    }()

    /// Many calls between a few people whose names are close, with claims that are often wrong.
    private static func random() -> [Check] {
        var random = Recorded.Seeded(state: 11)
        let names = ["Dana", "Dina", "Rafi", "Rafy", "Omri", "Jonathan", "Johnathan", "José"], labels = ["Me", "Voice 1", "Voice 2", "Voice 3"]
        let ways = ["I'm NAME.", "NAME here", "thanks, NAME", "NAME, can you?", "Ask NAME later", "Yes.", "NAME and OTHER"]
        return (0..<150).map { _ in
            let lines = (0..<Int.random(in: 3...10, using: &random)).map { _ in
                Voice(speaker: random.pick(labels), text: random.pick(ways).replacingOccurrences(of: "NAME", with: random.pick(names)).replacingOccurrences(of: "OTHER", with: random.pick(names)))
            }
            let proposed = (0..<Int.random(in: 1...4, using: &random)).map { _ in
                // Mostly a name that was said, with lines that have it.
                let name = random.pick(names), there = lines.indices.filter { lines[$0].text.contains(name) }
                let evidence = (0..<Int.random(in: 0...4, using: &random)).map { _ in
                    said(random.pick([.introduced, .calledNext, .namedAfter]), there.isEmpty || random.hits(5) ? Int.random(in: 0..<lines.count, using: &random) : random.pick(there), name)
                }
                let speakers = evidence.map { lines[$0.line].speaker }.filter { $0 != "Me" }
                return SpeakerName(label: speakers.isEmpty || random.hits(3) ? random.pick(Array(labels.dropFirst())) : random.pick(speakers), name: name, evidence: evidence)
            }
            let participants = names.filter { _ in random.hits(3) }
            return Check(proposed: proposed, lines: lines, participants: participants, userName: random.hits(2) ? random.pick(names) : "", mentionsNeeded: random.hits(3) ? 1 : 2)
        }
    }

    private static let replies: [Reply] = {
        let lines = Array(call.prefix(3)), mine = [call[0]]
        return [
            Reply(reply: #"{"speakers":[{"label":"Speaker A","name":"Dana","evidence":[{"kind":"introduced","line":1,"said":"Dana"}]}]}"#, lines: lines),
            Reply(reply: #"{"speakers":[],"more":1}"#, lines: lines), Reply(reply: #"{"speakers":[]}"#, lines: mine), Reply(reply: "nonsense", lines: mine), Reply(reply: "nonsense", lines: []), Reply(reply: "nonsense", lines: lines),
            Reply(reply: #"{"speakers":[{"label":"Speaker A","name":"Dana","evidence":[{"kind":"guessed","line":1,"said":"Dana"}]}]}"#, lines: lines),
            Reply(reply: #"{"speakers":[{"label":"Speaker A","name":"Dana","evidence":[{"kind":"introduced","line":1.5,"said":"Dana"}]}]}"#, lines: lines),
            Reply(reply: #"{"speakers":[{"label":"Speaker A","name":"Dana","evidence":[{"kind":"introduced","line":1.0,"said":"Dana"}]}]}"#, lines: lines),
            Reply(reply: #"{"speakers":[{"label":"Speaker A","name":null,"evidence":[]}]}"#, lines: lines), Reply(reply: #"{"speakers":[{"label":"Speaker A","name":"Dana"}]}"#, lines: lines), Reply(reply: "{}", lines: lines),
        ]
    }()

    private static let shown: [Shown] = {
        let names = [name("Speaker A", "Dana"), name("Speaker C", "Rafi"), name("Speaker C", "Omri")]
        return [Shown(lines: [], names: names), Shown(lines: call, names: names), Shown(lines: call, names: []), Shown(lines: call.filter { $0.speaker != "Me" }.reversed(), names: names)]
    }()

    // MARK: New names in text

    private static let renames: [Rename] = {
        let cases: [(String, String, [String], [String])] = [
            ("Speaker 2", "Dana", ["Speaker 20", "Speaker 3"], ["Speaker 2 will ask Speaker 20. (Speaker 2's list)", "speaker 2", "Speaker 2Speaker 2", "Speaker 2が送る", "xSpeaker 2", "Speaker 2\u{301}", "Speaker 22 and Speaker 2", ""]),
            ("Will", "Bill", [], ["Will will do it, not Willy", "Will", "Will\nWill", "WILL", "Will’s and Will's", "Good-Will-ing", "Will_x", "Will1", "👍Will👍"]),
            ("Dana", "Dana Levi", ["Dana Cohen", "Omar"], ["Dana and Dana Levi", "Dana Cohen and Dana", "Dana Cohens", "Dana Dana Levi", "Dana Levis"]),
            ("Dana", "Dina", ["Dana Cohen", "Ana Dana", "Dana Ben Ari"], ["Dana, Dana Cohen, Dana", "Ana Dana Cohen", "Ana Dana and Dana", "Dana Ben Ari Dana", "Dana Ben"]),
            ("Dana Cohen", "Dina", ["Dana"], ["Dana Cohen and Dana", "Dana  Cohen", "Dana\nCohen"]),
            ("דנה", "דינה", [], ["דנה תשלח לדנה ולדנה, ודנה תאשר. ירדנה לא.", "שדנה, הדנה, כדנה, מדנה, בדנה, ומדנה, ולבדנה", "דנה׳ דנה״ש דנה־לוי", "לדנהx", "ו דנה", "Danaדנה דנהDana"]),
            ("רון", "רן", ["רון כהן"], ["שרון ורון", "לרון כהן ולרון", "רוני", "ולרון", "רו\u{5B9}ן"]),
            ("Dana", "דנה", [], ["לDana ו-Dana", "וDana", "DanaDana"]),
            ("田中", "中田", ["田中一郎"], ["田中さんは田中です", "田中一郎と田中", "山田中", "は田中", "田中x", "x田中", "田中カ"]),
            ("김민수", "이민수", [], ["김민수가 김민수에게", "저김민수", "김민수1"]),
            ("ハナ", "花", [], ["ハナさん", "はハナ", "カハナ"]),
            ("Dana", "$1\\", [], ["Dana"]), ("", "Dana", [], ["Hi"]), ("Dana", "Dana", ["Dana Levi"], ["Dana"]), ("Dana", "", [], ["Dana, hi"]),
            ("José", "Pepe", [], ["José", "Jose\u{301}", "Jose", "JOSÉ"]), ("Jose\u{301}", "Pepe", [], ["José", "Jose\u{301}x"]), ("ا", "ب", [], ["ا او"]),
            ("(Dana)", "Omri", [], ["x(Dana)y", "(Dana) (Dana)"]), (" Dana", "Omri", [], ["a Dana", " Dana"]), ("Dana · Board Room", "Omri · Board Room", ["Dana"], ["Dana · Board Room said, and Dana"]),
            // Two longer names of equal length: the first in the text counts.
            ("Dan", "Max", ["AAAAA Dan", "Dan B Dan"], ["AAAAA Dan B Dan", "Dan B Dan", "Dan B Dan B Dan", "AAAAA Dan, Dan"]), ("Dan", "Max", ["Dan B Dan", "AAAAA Dan"], ["AAAAA Dan B Dan"]),
            ("👩🏽", "Dana", [], ["👩🏽 and 👩🏽‍💻", "a👩🏽b"]),
        ]
        return cases.flatMap { was, name, others, texts in texts.map { Rename(was: was, name: name, others: others, text: $0) } }
    }()
}
