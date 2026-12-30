import Foundation
import Testing
@testable import BaruchNotes

/// The files of a call: their parts, where each is from, and what of them goes with a request, in core/fixtures/files.jsonl.
@MainActor
struct RecordedFiles {
    @Test func recordedFilesStillHold() async {
        await #expect(processExitsWith: .success) { @MainActor in try await RecordedFiles.all().check("files.jsonl", atLeast: 200, ported: ["words", "forms", "index", "parts", "excerpts", "isTouched", "overview"]) }
    }

    /// `text`, or for a PDF the `pages` as read from it.
    struct File: Codable {
        var name: String, text: String? = nil, pages: [String]? = nil
        /// What macOS takes its language for, in English. Not worked out by Baruch.
        var language: String? = nil

        func read() throws -> CallFile {
            let maker = try FileMaker()
            defer { maker.remove() }
            return try CallFile(id: Recorded.id(1), reading: pages.map { try maker.pdf(name, $0) } ?? maker.text(name, text ?? ""))
        }
        /// With its language filled in.
        var known: File {
            var file = self
            file.language = (try? read())?.language
            return file
        }
    }
    struct Part: Encodable { var source: String, page: Int? = nil, heading: String? = nil, line: Int? = nil, text: String, length: Int }
    struct Parts: Encodable { var name: String? = nil, pages: Int? = nil, pagesWithoutText: Int? = nil, parts: [Part]? = nil, failure: String? = nil }
    struct Search: Codable { var files: [File], words: String, length: Int, fills: Bool }
    /// `file` counts from 0.
    struct Excerpt: Encodable { var file: Int, source, text: String }
    struct Touch: Codable { var files: [File], line: String }
    struct Overview: Codable { var files: [File], talk: [String] }
    struct Index: Codable { var texts, words: [String] }
    /// `scores` by the number of the text, to nine digits: the words are added up in no fixed order.
    struct Found: Encodable { var scores: [String: Double], telling: [String], together: Int }

    static func all() throws -> Recorded {
        var recorded = Recorded()
        recorded.on("words", words) { FileIndex.words($0) }
        recorded.on("forms", forms) { FileIndex.forms($0) }
        recorded.on("common", [0]) { _ in FileIndexInSwift.common.sorted { Array($0.unicodeScalars.map(\.value)).lexicographicallyPrecedes(Array($1.unicodeScalars.map(\.value))) } }
        recorded.on("index", indexes) { given in
            let index = FileIndex { given.texts }
            let scores = index.scores(given.words).map { (String($0.key), ($0.value * 1e9).rounded() / 1e9) }
            return Found(scores: Dictionary(uniqueKeysWithValues: scores), telling: given.words.filter(index.isTelling), together: index.together(Set(given.words)))
        }
        recorded.on("parts", files) { given in
            do {
                let file = try given.read()
                return Parts(name: file.name, pages: file.pages, pagesWithoutText: file.pagesWithoutText, parts: file.parts.indices.map { number in
                    let part = file.parts[number]
                    return Part(source: file.source(of: number), page: part.page, heading: part.heading, line: part.line, text: part.text, length: part.length)
                })
            } catch let failure as CallFile.Failure { return Parts(failure: "\(failure)") }
        }
        recorded.on("excerpts", searches) { given in
            let files = try given.files.enumerated().map { try numbered($1, $0) }
            return CallFiles(files: files).excerpts(for: given.words, length: given.length, fills: given.fills).map { Excerpt(file: Recorded.number($0.file), source: $0.source, text: $0.text) }
        }
        recorded.on("isTouched", touches) { given in try CallFiles(files: given.files.map { try $0.read() }).isTouched(by: given.line) }
        recorded.on("overview", overviews) { given in try CallFiles(files: given.files.map { try $0.read() }).overview(talk: given.talk) }
        recorded.on("holdsKeys", paths) { CallFile.holdsKeys(URL(filePath: $0), home: "/Users/noa") }
        return recorded
    }

    private static func numbered(_ file: File, _ number: Int) throws -> CallFile {
        let maker = try FileMaker()
        defer { maker.remove() }
        return try CallFile(id: Recorded.id(number), reading: file.pages.map { try maker.pdf(file.name, $0) } ?? maker.text(file.name, file.text ?? ""))
    }

    // MARK: Words

    private static let words = [
        "", "Hello, World!", "don't DON’T \"quoted\" ״ציטוט״", "BAR-123 v2.0 1,000", "a_b", "דו״ח ארה\"ב צ׳ק", "בית־ספר", "שָׁלוֹם עֲלֵיכֶם", "\u{05D0}\u{05BE}\u{05D1}", "Cafe\u{301} café", "İSTANBUL", "Straße", "½ ² ① Ⅷ", "٣٤", "三 五十", "来週の会議", "김민수는", "👍 ok 👩🏽‍💻", "a\u{200B}b", "x\u{00AD}y", "हिन्दी", "ไทย", "one\ntwo\r\nthree\tfour", "É", "ǅ", "ﬁne", "ª º", "#tag @name",
    ]
    private static let forms = [
        "", "price", "prices", "pricing", "priced", "payments", "payment", "pay", "pays", "meetings", "meeting", "ring", "string", "studies", "studied", "study", "agreed", "agree", "notes", "note", "note's", "class", "classes", "bus", "sees", "seed", "eyes", "moments", "agreement", "agreements", "cities", "city", "yyyyy", "eeeee", "essee", "1234", "2026s",
        "חוזה", "החוזה", "שהחוזה", "ושבחוזה", "וכשבחוזה", "חוזים", "החוזים", "מחיר", "המחירים", "למחיר", "במחירה", "ים", "מים", "שם", "שמות", "בית", "הבית", "בבית", "לקוחות", "הלקוחות", "ץץץץץ", "ארץ", "הארץ", "כסף", "הכסף", "והכסף", "משכנתא", "שלום", "ושלום", "של", "הה", "ההההה", "אbc", "aבג", "Ünites", "éclairs", "e\u{301}clairs", "анализы",
    ]

    private static let indexes: [Index] = {
        let clauses = ["The supplier delivers vans each month.", "Notice is 60 days in writing.", "Price: 42 dollars a seat, prices rise yearly.", "Vans are returned clean. Vans, vans!", "Payment is due in 30 days.", "Insurance covers drivers.", "Drivers report on vans.", "The supplier insures vans."]
        let hebrew = ["הספק מוסר את הרכבים כל חודש.", "הודעה מוקדמת של 60 יום בכתב.", "המחיר הוא 42 דולר למשתמש.", "החזרת הרכבים נקיים.", "ביטוח הנהגים"]
        return [
            Index(texts: [], words: ["price"]), Index(texts: [""], words: []), Index(texts: clauses, words: ["van", "vans", "price", "60", "days", "notice", "missing", "which", "42"]), Index(texts: clauses, words: ["supplier", "insurance", "driver", "van"]), Index(texts: Array(clauses.prefix(5)), words: ["vans", "days", "the", "each", "month"]),
            Index(texts: hebrew, words: ["הרכב", "רכבים", "ברכבים", "מחיר", "למחיר", "60", "משתמש", "הודעה", "ביטוח"]), Index(texts: ["Price price", "price"], words: ["prices", "price", "Price"]),
        ]
    }()

    // MARK: Files

    private static let contract = (1...24).map { clause in
        clause == 9 ? "Clause 9. Notice of termination is 60 days, in writing, to the office in Haifa." : "Clause \(clause). The supplier keeps the equipment of site \(clause * 7) in good order and reports on it each month. General terms apply to deliveries."
    }
    private static let plain = File(name: "contract.txt", text: contract.joined(separator: "\n\n"))
    private static let plan = File(name: "Rollout plan.md", text: "Written by Dana.\n\n# Goals\nMove 40 vans to the new depot by March.\n\n## Risks ##\nThe depot in Haifa has no charger yet.\n\n```\n# not a heading\n```\n### Budget\n" + (1...30).map { "Item \($0) costs \($0 * 130) shekels." }.joined(separator: "\n"))
    private static let hebrew = File(name: "חוזה שכירות.txt", text: "החוזה הוא בין הספק ללקוח.\nהודעה מוקדמת על סיום היא 60 יום, בכתב.\nהמחיר למשתמש הוא 42 דולר לחודש, קבוע עד סוף מרץ.\nהרכבים מוחזרים נקיים למחסן בחיפה.")
    private static let offer = File(name: "offer.pdf", pages: ["The price is 42 dollars a seat, fixed until March.", "", "Notice of termination is 60 days.", "Support is included on weekdays."])

    private static let files: [File] = {
        let long = "This sentence is about forty letters. "
        return [
            plain, plan, hebrew, offer, File(name: "empty.txt", text: ""), File(name: "blank.txt", text: " \n\n\t\n"), File(name: "a.txt", text: "x"), File(name: "a.exe", text: "x"), File(name: "a", text: "x"), File(name: "A.TXT", text: "x"), File(name: "list.csv", text: "seat,42\r\nvan,18\r\n"), File(name: "a.json", text: "{\"a\": 1}"),
            File(name: "zero.txt", text: "a\0b"), File(name: "mark.txt", text: "\u{FEFF}After the mark"), File(name: "marks.txt", text: "\u{FEFF}\u{FEFF}Two"),
            File(name: "scan.pdf", pages: ["", ""]), File(name: "stamp.pdf", pages: ["7", ""]), File(name: "short.pdf", pages: ["7"]),
            // Forty lines, or 900 letters, or 600 before an empty line: then a new part begins.
            File(name: "lines.txt", text: (1...85).map { "entry \($0)" }.joined(separator: "\n")), File(name: "wide.txt", text: Array(repeating: String(long.prefix(37)), count: 60).joined(separator: "\n")), File(name: "gaps.txt", text: Array(repeating: String(repeating: long, count: 9), count: 6).joined(separator: "\n \n")),
            // Longer than a part, with paragraphs, sentences, words or nothing to cut at.
            File(name: "sentences.txt", text: String(repeating: long, count: 70)), File(name: "words.txt", text: String(repeating: "word ", count: 500)), File(name: "solid.txt", text: String(repeating: "x", count: 2_500)), File(name: "emoji.txt", text: String(repeating: "👩🏽‍💻", count: 1_300)), File(name: "early.txt", text: String(repeating: "x", count: 500) + "\n\n" + String(repeating: "y", count: 900)),
            File(name: "headings.md", text: "# One\n\n#Two\n####### Three\n###### Four ######\n#\n# \n  # Five\n# " + String(repeating: "Six ", count: 40) + "\ntext\n# C# #\nsharp\n~~~\n# Tilde\n~~~\n```swift\n# Code\n```\n#\tTab\nend"), File(name: "notes.markdown", text: "# One\r\ntext\r\n\r\n# Two\r\nmore"), File(name: "not.txt", text: "# One\ntext"),
            File(name: "long.md", text: "# Long\n" + String(repeating: long, count: 80)), File(name: "return.txt", text: "one\rtwo\rthree"), File(name: String(repeating: "name ", count: 26) + ".txt", text: "x"), File(name: "two\nlines.txt", text: "x"), File(name: "cafe\u{301}.txt", text: "e\u{301}"),
        ]
    }()

    private static let searches: [Search] = {
        let all = [plain, plan, hebrew, offer].map(\.known)
        var searches: [Search] = []
        for words in ["What is the notice of termination?", "vans depot Haifa", "מה המחיר למשתמש?", "", "of the a 7", "Clause 9 clause 10", "supplier"] {
            for (length, fills) in [(1_500, true), (1_500, false), (CallFiles.answerLength, false)] { searches.append(Search(files: all, words: words, length: length, fills: fills)) }
        }
        return searches + [
            Search(files: [], words: "x", length: 100, fills: true), Search(files: [all[3]], words: "x", length: 0, fills: true), Search(files: [all[3]], words: "price", length: 129, fills: false), Search(files: [all[3]], words: "price", length: 128, fills: false), Search(files: [all[3]], words: "nothing here", length: 24_000, fills: false),
            Search(files: [all[0], all[0]], words: "Haifa notice", length: 2_000, fills: false), Search(files: [all[2]], words: "החזרת הרכב למחסן", length: 200, fills: false),
        ]
    }()

    private static let touches: [Touch] = {
        let all = [plain, plan, hebrew, offer].map(\.known)
        return ["", "Did you open the contract?", "contracts", "The rollout is late", "planning", "What about the offer", "off", "The notice of termination is in writing", "notice and writing", "the supplier keeps equipment in order", "החוזה אצלך?", "בחוזים", "שכירות", "הודעה מוקדמת בכתב", "The weather is nice", "txt pdf", "40 vans, new depot, March"].map { Touch(files: all, line: $0) }
            + [Touch(files: [], line: "contract"), Touch(files: [File(name: "2026.txt", text: "x")], line: "2026"), Touch(files: [File(name: "about this.txt", text: "x")], line: "about this")]
    }()

    private static let overviews: [Overview] = {
        let all = [plain, plan, hebrew, offer].map(\.known)
        return [
            Overview(files: all, talk: []), Overview(files: all, talk: ["What notice do we give?", "In writing, I think, to Haifa. The termination, and the vans at the depot."]), Overview(files: all, talk: ["מה המחיר למשתמש?", "42 דולר, ההודעה 60 יום"]), Overview(files: [], talk: ["x"]),
            Overview(files: [File(name: "short.txt", text: "x 1")], talk: ["x 1"]), Overview(files: [all[1]], talk: [(1...30).map { "\($0 * 130)" }.joined(separator: " ")]),
        ]
    }()

    private static let paths = [
        "/Users/noa/Documents/plan.txt", "/Users/noa/.ssh/id.txt", "/Users/noa/.SSH/config.txt", "/System/Volumes/Data/Users/noa/.aws/a.txt", "/Users/dana/.ssh/id.txt", "/Users/noa/.ssh", "/Users/noa/x/.ssh/a", "/Users/noa/.env", "/tmp/.env.local", "/tmp/x.env", "/tmp/key.pem", "/tmp/a/b/server.KEY", "/tmp/keys/a.txt", "/Users/noa/.claude.json",
        "/Users/noa/.claude/settings.json", "/Users/noa/.netrc", "/Users/noa/.config/gh/hosts.yml", "/Users/noa/.config/x", "/Users/noa/Library/Keychains/login.txt", "/Users/noa/a/../.ssh/id", "/Users/noa/Library/Cookies/a", "/Users/noa/.password-store/a/b", "/Users/noa/.kube/config", "/env", "/tmp/.environment/a.txt",
    ]
}
