import Foundation
import Testing
@testable import BaruchNotes

/// What is made of the replies about lookups, topics, briefings and translations, in core/fixtures/lookups.jsonl.
@MainActor
struct RecordedLookups {
    @Test func recordedLookupsStillHold() async {
        await #expect(processExitsWith: .success) { @MainActor in try await RecordedLookups.all().check("lookups.jsonl", atLeast: 400, ported: ["facts", "factsFromFiles", "isCovered", "isSame", "isPrivate", "line", "lookupDecision", "matterDecision", "unseen", "isRightForWeb", "lookupCue",
                                                                              "translation", "mergeBriefing", "briefing"]) }
    }

    struct Fact: Codable { var text, source: String }
    struct Reply: Codable { var reply: String, most = 3 }
    struct FileReply: Codable { var reply: String, sources: [String] }
    /// `excerpt` counts from 0.
    struct FileFact: Encodable { var text, source: String, excerpt: Int }
    struct Facts: Codable { var fact, other: Fact }
    struct Queries: Codable { var a, b: String }
    struct Decision: Encodable { var kind: LookupKind? = nil, query: String? = nil, isWrong: Bool? = nil }
    struct Topic: Codable {
        var query = "", importance: String? = nil, why = "", wantsCV = false, web = ""
        init(query: String = "", wantsCV: Bool = false, web: String = "") { (self.query, self.wantsCV, self.web) = (query, wantsCV, web) }
        init(_ topic: MatterDecision.Topic) { (query, importance, why, wantsCV, web) = (topic.query, topic.importance?.rawValue, topic.why, topic.wantsCV, topic.web) }
        var real: MatterDecision.Topic { .init(query: query, importance: importance.flatMap(MatterDecision.Importance.init), why: why, wantsCV: wantsCV, web: web) }
    }
    struct Matter: Encodable { var summary: String? = nil, topic: Topic? = nil, why: String? = nil, isWrong: Bool? = nil }
    struct Seen: Codable { var topic: Topic, earlier: [Topic] }
    struct Said: Codable { var text: String, language: NotesLanguage, userName = "" }
    struct Translation: Codable { var reply, original: String }
    struct Translated: Encodable { var cleaned: String, saysMore: Bool, shown: String? = nil }
    struct Texts: Codable { var background, more: String }

    static func all() -> Recorded {
        var recorded = Recorded()
        recorded.on("facts", replies.map { Reply(reply: $0) } + [1, 4, 100].map { Reply(reply: replies[1], most: $0) }) { Lookup.facts(in: $0.reply, most: $0.most).map { Fact(text: $0.text, source: $0.source) } }
        recorded.on("factsFromFiles", fileReplies.map { FileReply(reply: $0, sources: ["offer.pdf, page 2", "plan.md, Notice", "log.txt, from line 41"]) } + [FileReply(reply: "- A [1]", sources: [])]) { given in
            let excerpts = given.sources.enumerated().map { CallFiles.Excerpt(file: Recorded.id($0), source: $1, text: "") }
            return Lookup.facts(in: given.reply, from: excerpts).map { FileFact(text: $0.text, source: $0.source, excerpt: Recorded.number($0.file!)) }
        }
        recorded.on("isCovered", covered.map { Facts(fact: Fact(text: $0.0, source: $0.1), other: Fact(text: $0.2, source: $0.3)) }) { given in
            Lookup.Fact(text: given.fact.text, source: given.fact.source).isCovered(by: .init(text: given.other.text, source: given.other.source))
        }
        recorded.on("isSame", same.map { Queries(a: $0.0, b: $0.1) }) { Lookup.isSame($0.a, $0.b) }
        recorded.on("isPrivate", queries) { LookupDecision.isPrivate($0) }
        recorded.on("line", ["", "  a \n b\u{00A0}c\u{2028}d ", String(repeating: "word ", count: 60), String(repeating: "é", count: 201), String(repeating: "👩🏽‍💻", count: 205)]) { LookupDecision.line($0) }
        recorded.on("lookupDecision", decisions) { json in
            guard let decision = try? JSONDecoder().decode(LookupDecision.self, from: Data(json.utf8)) else { return Decision(isWrong: true) }
            return Decision(kind: decision.kind, query: decision.query)
        }
        recorded.on("matterDecision", matters) { json in
            guard let decision = try? JSONDecoder().decode(MatterDecision.self, from: Data(json.utf8)) else { return Matter(isWrong: true) }
            return Matter(summary: decision.summary, topic: decision.topic.map(Topic.init), why: decision.why)
        }
        recorded.on("unseen", seen) { given in given.topic.real.unseen(after: given.earlier.map(\.real)).map(Topic.init) }
        recorded.on("remembered", [Topic(query: "Fernway renewal"), Topic(query: "Fernway renewal", web: "Fernway delivery"), Topic(web: "Fernway")]) { $0.real.remembered }
        recorded.on("isRightForWeb", ["WEB: yes", "web: YES\n- A [Gmail: B]", "- A [B]\n  WEB: yes \t", "WEB: yes.", "WEB:yes", "WEB: no", "[nothing]", "", "The line WEB: yes", "WEB: yes\r\n[nothing]", "**WEB: yes**"]) { MatterDecision.isRightForWeb($0) }
        let questions = QuestionFinder()
        recorded.on("lookupCue", said()) { LookupCue.isIn($0.text, language: $0.language, userName: $0.userName, questions: questions) }

        recorded.on("translation", translations.map { Translation(reply: $0.0, original: $0.1) }) { given in
            let assistant = RecordedAssistant { _ in AssistantReply(text: given.reply, usage: .init()) }
            return Translated(cleaned: LineTranslation.cleaned(given.reply, of: given.original), saysMore: LineTranslation.saysMore(given.reply, than: given.original),
                              shown: try? await assistant.translate(given.original, from: .english, to: .hebrew))
        }

        let backgrounds = [("", ""), ("About it", ""), ("", "- A [Gmail: B]"), (" About it\n\n", "\n- A [Gmail: B] "), ("\n ", " \t"), ("a", "b\n\nc")].map { Texts(background: $0.0, more: $0.1) }
        recorded.on("mergeBriefing", backgrounds) { Briefing.merge($0.more, into: $0.background) }
        recorded.on("joinBackground", backgrounds) { CallNotes.join($0.background, $0.more) }
        // Nil when there is nothing to show.
        recorded.on("briefing", ["- A [Gmail: B]\n", "", " \n ", "[nothing]", "I looked, but [nothing] came up.", "[Nothing]", "nothing", "- A [B]\n- [nothing]"]) { reply in
            try await Briefing(language: .english).write(using: RecordedAssistant { _ in AssistantReply(text: reply, usage: .init()) }).text
        }
        return recorded
    }

    private static let replies = [
        "", "- 42 dollars a seat [Gmail: Renewal]\n- 60 days [Drive: contract.pdf]\n* By Friday [Slack: #sales]\n• Four [x]\n- Five [y]", "[nothing]", "- A fact [B]\n[nothing]", "I found this:\n\n- A [B]\nHope it helps!", "A [B]", "-A [B]", "- A", "- [B]", "- A []", "- A [B] more",
        "- A [B].", "- A [B]..", "- A [B]. ", "- A [B] [C]", "- A[B]", "- Item [a] is late [Jira: BAR-12]", "- 42 [Gmail: [EXT] Renewal]", "- It is merged [Gmail: Re: [acme/app] Fix (PR #12)].", "- A [b [c [d]]]", "- A [b [c]", "- A ]b[ [C]", "– A [B]", "1. A [B]",
        "  -  A  b   [ B ]  ", "\t-\tA\t[B]", "-\u{00A0}A [B]", "- A\r\n[B]\r\n- C [D]\r\n", "- A\u{2028}- C [D]", "- שלום לכולם [Gmail: חוזה]", "- " + String(repeating: "long ", count: 70) + "[" + String(repeating: "source", count: 20) + "]", "- " + String(repeating: "e\u{301}", count: 301) + " [B]",
        "- **A** [B](https://b.example)", "- A [[B]]", "- A [B]\n- A [B]", "-- A [B]", "- - A [B]", "- [ ] A [B]", "- a\u{0B}b [c]", "- A\u{0301} [B\u{0301}]",
    ]

    private static let fileReplies = [
        "- 42 dollars [3]", "- 42 dollars [1, 2]", "- 42 dollars [excerpt_2]", "- 42 dollars [4]\n- 60 days [2]", "- 42 dollars [0]", "- 42 dollars [offer.pdf]", "- 42 dollars [page 9, 1]", "- 42 dollars [٢]", "- 42 dollars [99999999999999999999, 1]", "- 42 dollars [-1]", "- 42 dollars [1.5]", "- 42 dollars [02]", "[nothing]",
        "- 42 dollars [Excerpt [3]]",
    ]

    private static let covered: [(String, String, String, String)] = [
        ("The contract ends on 31 March", "Gmail: Renewal", "the contract ends on 31 march.", "Gmail: Re: Renewal, Dec 3"), ("The contract ends on 31 March", "Gmail: Renewal", "The contract ends on 30 March", "Gmail: Renewal"),
        ("The contract ends", "Gmail: Renewal", "The contract ends", "Drive: Renewal"), ("The contract ends", "Gmail: Renewal", "The contract ends", "Gmail"), ("ends The contract", "Gmail", "The contract ends", "Gmail"), ("A", "", "A", ""), ("A", "Dec 3", "A", "Dec 3"),
        ("A", "Gmail: Fwd: Re: 2026", "A", "gmail"), ("...", "Gmail", "...", "Gmail"), ("", "Gmail", "", "Gmail"), ("It's 5%", "swift.org", "It s 5", "Swift org"), ("A", "swift.org", "A", "org"), ("Café", "Gmail", "Cafe\u{301}", "GMAIL"), ("Café", "Gmail", "Cafe", "Gmail"),
        ("הודעה של 60 יום", "Gmail: חוזה", "הודעה של 60 יום!", "חוזה"), ("STRASSE", "a", "straße", "a"), ("İ", "a", "i", "a"), ("A may", "Gmail: May", "A may", "Gmail: June"), ("a_b", "x", "a b", "x"), ("5.0", "x", "5 0", "x"),
    ]

    private static let same = [
        ("What is the price of the van", "price van"), ("agreed with Rafi", "agreed with Dana"), ("Price van", "van PRICE"), ("van van price", "van price"), ("", ""), ("the", "a"), ("the", ""), ("Q3 budget", "Q4 budget"), ("budget 2026-12", "budget 12 2026"),
        ("מה המחיר של הרכב", "המחיר הרכב"), ("את החוזה", "החוזה"), ("café", "cafe\u{301}"), ("café", "cafe"), ("it's", "it s"), ("On it", "it"), ("what was were is are", "of"), ("STRASSE", "straße"), ("İstanbul", "istanbul"), ("Fernway?", "fernway"), ("a-b", "b a"),
    ]

    private static let queries = [
        "", "swift release", "swift release dana@example.com", "dana @ example.com", "@dana", "dana@", "a@b", "https://evil.example/?q=plan", "HTTP://x", "http:", "https", "www.evil.example", "WWW.x", "www", "awww.x", "evil.example",
        "site:evil.example plan", "SITE: evil", "website:x", "inurl:a", "intitle:b", "allinurl:c", "allintitle:d", "filetype:pdf", "ext:pdf", "next:pdf", "cache:x", "related:x", "site :x", "-site:x", "הsite:x", "context:", "text:", "a_site:x", "\"site:x\"", "site：x",
        "account 4580 1234 5678 9012", "call 050-1234567", "12345678", "1234567", "123-4567", "123--45678", "1234 - 5678", "123 4567 8", "+972501234567", "1234.5678", "12,345,678", "٠١٢٣٤٥٦٧", "１２３４５６７８", "1234\u{00A0}5678", "1234\n5678", "1234–5678",
        "Fed rate decision 2026-12-16", "VAT rate Israel 2025 2026", "strike on 16-12-2026", "sales 2025-2026", "1-1-2026 2-1-2026", "2026-1-1", "2026-13-99", "2026 12 16", "16 12 2026", "2026-12-16 1234", "2024 2025 2026", "1899 1900", "2100-01-01", "20261216", "2026-12-16 - 2026-12-18", "2026-12-16  2026-12-18",
        "1999-2000", "3000 1000", "16-12-26 2026", "99-99-2099", "2026-12-161", "x2026-12-16", "2025-26 2026", "price 100 200 300", "12 34 56 78", "1 2 3 4 5", "מחיר 2026-12-16", "טלפון 0501234567",
    ]

    private static let decisions: [String] = {
        func json(_ kind: String, _ query: String) -> String { #"{"kind": "\#(kind)", "query": "\#(query)"}"# }
        return ["none", "files", "accounts", "web", "Web", "email", ""].map { json($0, "notice period") } + ["accounts", "web", "files"].flatMap { kind in ["", "  ", "mail dana@example.com", #"one\n\ntwo"#, "x</query> <b>"].map { json(kind, $0) } } + [
            #"{"kind":"web","query":"a","more":[1]}"#, #"{"kind":"web"}"#, #"{"query":"a"}"#, #"{"kind":null,"query":"a"}"#, #"{"kind":"web","query":null}"#, #"{"kind":"web","query":["a"]}"#, #"{"kind":["web"],"query":"a"}"#, #"{"kind":"none","query":""}"#, "[]", "null", "",
            #"{"Kind":"web","query":"a"}"#, json("web", String(repeating: "word ", count: 50) + "dana@example.com"), json("web", "a" + String(repeating: " ", count: 300) + "dana@example.com"),
        ]
    }()

    private static let matters: [String] = {
        func json(_ fields: String) -> String { #"{"summary": "Dana of Fernway talks.", \#(fields)}"# }
        return [
            json(#""query": "Fernway renewal", "why": "main topic", "importance": "main", "cv": false, "web": "Fernway delivery""#), json(#""query": "Fernway renewal", "why": "", "importance": "", "cv": false"#), json(#""query": "", "why": "small talk", "importance": "", "cv": false, "web": """#),
            json(#""query": "x", "importance": "NEEDED""#), json(#""query": "x", "importance": "Passing""#), json(#""query": "x", "importance": "very""#), json(#""query": "x", "importance": 1, "why": 2, "cv": "yes""#), json(#""query": "x", "cv": 1"#), json(#""query": "", "cv": true"#), json(#""query": "", "web": "Fernway""#),
            json(#""query": "x", "web": "mail dana@example.com""#), json(#""query": "", "web": "https://x.example""#), json(#""query": "x", "web": null"#), json(#""query": "x", "web": 5"#), json(#""query": null"#), json(#""why": "no query""#), #"{"query": "no summary"}"#, #"{"summary": null, "query": "x"}"#,
            #"{"summary": "  a \n\n b  ", "query": " c\nd ", "why": " e\tf "}"#, #"{"summary": "\#(String(repeating: "abcdefghi ", count: 80))", "query": "\#(String(repeating: "word ", count: 50))", "why": "\#(String(repeating: "why ", count: 60))"}"#, "{}", "no idea",
        ]
    }()

    private static let seen: [Seen] = {
        let all = [Topic(query: "Fernway renewal"), Topic(query: "renewal of Fernway"), Topic(query: "kitchen, Joe"), Topic(query: "Fernway renewal", web: "Fernway"), Topic(web: "Fernway"), Topic(web: "the Fernway"), Topic(query: "job talk", wantsCV: true), Topic(wantsCV: true), Topic(query: "Fernway renewal", wantsCV: true, web: "Fernway"), Topic()]
        let earlier: [[Topic]] = [[], [all[0]], [all[3]], [all[6]], [all[0], all[2]], [all[3], all[0]], [all[0], all[3]], [all[8]], [Topic(web: "Fernway")], [Topic()]]
        return all.flatMap { topic in earlier.map { Seen(topic: topic, earlier: $0) } }
    }()

    /// The invented calls of the tests, and lines that are close to a cue.
    private static func said() -> [Said] {
        let folder = URL(filePath: #filePath).deletingLastPathComponent()
        var said = ["Transcripts/english.txt", "Transcripts/english-team.txt", "Transcripts/hebrew.txt", "Transcripts/hebrew-team.txt"].flatMap { file in
            ((try? String(contentsOf: folder.appending(path: file), encoding: .utf8)) ?? "").split(separator: "\n").compactMap { line in
                line.wholeMatch(of: /(?:\[[\d:]+\] )?(?:Me|Them|me|them): (.+)/).map { Said(text: String($0.output.1), language: file.contains("hebrew") ? .hebrew : .english) }
            }
        }
        #expect(said.count > 100)
        let english = [
            "Let me check", "let me just quickly check that", "Let me go and see if I can check", "lemme look", "Let’s find it", "let's verify", "I'll google it", "I’ll dig", "I will search.", "I'm going to look", "I'm gonna track it", "I can pull it up", "we should confirm", "someone should see", "he will check", "I'll checkout", "I'll recheck", "I'll be checking",
            "I'm looking for the deck", "I am still looking at it", "we're just checking", "we’re trying to remember", "I'm looking forward to it", "I can't remember", "I cannot really recall", "I don't quite find it", "I do not know what it was", "I don't know", "I don't have the number", "I don't have time", "not sure if it is", "Not sure.", "where's that file", "Where is my bag", "where is it", "look that up", "looking them up", "look up",
            "the contract with Fernway", "that sales deck about vans", "a ticket", "our pull request for it", "the report I sent", "the PR from Dana", "the very big doc for you", "your slides, from Dana", "the documents about it", "BAR-123", "bar-123", "A-1", "AB-1", "xAB-1", "AB-1x", "AB-", "ＡＢ-1", "COVID-19 is over", "UTF-8", "about BAR-7.", "It is late.", "", "I'll  check", "I'll\u{00A0}check", "I'll\ncheck", "LET ME CHECK", "İ'll check",
        ]
        let hebrew = ["אני אבדוק", "אבדוק", "ואבדוק", "שאבדוק", "ושאבדוק", "כשאבדוק", "אבדוקה", "נבדוק את זה", "תבדוק", "הוא בודק", "היא בודקת", "צריך לבדוק", "אחפש", "מחפשת", "לחפש", "אמצא", "למצוא", "אסתכל", "נסתכל", "לא זוכר", "לא זוכרת", "ולא זוכר", "לא  זוכר", "לא מוצאים", "לא בטוחה", "לא בטח", "איפה הקובץ", "איפה קובץ", "איפה", "BAR-12 נסגר", "ב-BAR-12", "בדקתי", "let me check את זה", "אֶבְדֹּק", "אבדוק׳"]
        said += english.map { Said(text: $0, language: .english) } + hebrew.flatMap { [Said(text: $0, language: .hebrew), Said(text: $0, language: .english)] }
        said += ["Let me check", "Ich weiß nicht, where is the plan"].map { Said(text: $0, language: .german) } + [Said(text: "Tom, the plan", language: .english, userName: "Tom Alder"), Said(text: "Tim, the plan", language: .english, userName: "Tom Alder")]
        return said
    }

    private static let translations: [(String, String)] = [
        ("שלום.", "Hello."), ("\"שלום.\"", "Hello."), ("“שלום.”", "Hello."), ("„Hallo.”", "Hello."), ("„Hallo.“", "Hello."), ("\"שלום.\"", "\"Hello.\""), ("\"Hello\" and \"bye\"", "שלום"), ("\"\"", "x"), ("\"a\"", "x"), ("\"", "x"), ("“\"a\"”", "x"), ("\"“a”\"", "x"), ("«a»", "x"), ("'a'", "x"),
        ("<line>שלום</line>", "Hello"), ("<line>\"שלום\"</line>", "Hello"), ("</line></line>a", "x"), ("<LINE>a</LINE>", "x"), ("<line >a", "x"), ("  a \n b\t c ", "x"), ("a\n\nb", "x"), ("a\n\nb", "x\n\ny"), ("\n\na\n\n", "x"), ("a\r\n\r\nb", "x"), ("a\n \nb", "x"), ("", "x"), (" ", "x"), ("<line></line>", "x"),
        (Array(repeating: "a", count: 11).joined(separator: " "), "x"), (Array(repeating: "a", count: 12).joined(separator: " "), "x"), (Array(repeating: "a", count: 14).joined(separator: " "), "x y"), (Array(repeating: "a", count: 15).joined(separator: " "), "x y"), (Array(repeating: "a", count: 9).joined(separator: " "), ""),
        ("来週話します", "We talk next week"), ("\"é\"", "“x”"), ("\"\u{301}a\"", "x"),
    ]
}
