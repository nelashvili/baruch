import BaruchBlood
import Foundation
import Testing
@testable import BaruchNotes

/// What `QuestionDetector` returns today, in core/fixtures/question-detector.jsonl, for its port to Blood to match.
/// To write the file again: RECORD_FIXTURES=1 swift test --filter Recorded
struct RecordedQuestions {
    struct Case: Codable, Hashable {
        var text: String
        var language: NotesLanguage
        var userName: String
        var question: String?

        init(_ text: String, _ language: NotesLanguage, _ userName: String) {
            (self.text, self.language, self.userName) = (text, language, userName)
            question = QuestionDetector.question(in: text, language: language, userName: userName)
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(text, forKey: .text)
            try container.encode(language, forKey: .language)
            try container.encode(userName, forKey: .userName)
            try container.encode(question, forKey: .question)  // Null rather than left out.
        }
    }

    private static let tests = URL(filePath: #filePath).deletingLastPathComponent()
    private static let file = tests.appending(path: "../../core/fixtures/question-detector.jsonl").standardized

    @Test func recordedCasesStillHold() throws {
        if ProcessInfo.processInfo.environment["RECORD_FIXTURES"] != nil { try record() }
        let recorded = try String(contentsOf: Self.file, encoding: .utf8).split(separator: "\n")
            .map { try JSONDecoder().decode(Case.self, from: Data($0.utf8)) }
        #expect(recorded.count > 1_000)
        let finder = QuestionFinder()  // What the apps use.
        for item in recorded {
            let now = Case(item.text, item.language, item.userName).question
            // By scalars, because == takes é and e + ◌́ as the same.
            #expect(now.map { Array($0.unicodeScalars) } == item.question.map { Array($0.unicodeScalars) }, "\(item.text)")
            let found = finder.question(in: item.text, language: item.language, userName: item.userName)
            #expect(found.map { Array($0.unicodeScalars) } == item.question.map { Array($0.unicodeScalars) }, "in the app: \(item.text)")
        }
        #expect(finder.isOnBlood == usesBlood)
    }

    private func record() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var seen: Set<Data> = [], lines = Data()
        for item in try Self.cases() {
            let line = try encoder.encode(item)
            if seen.insert(line).inserted { lines += line + Data("\n".utf8) }
        }
        try lines.write(to: Self.file)
    }

    private static func cases() throws -> [Case] {
        var cases: [Case] = []
        func add(_ text: String, _ languages: [NotesLanguage] = [.english, .hebrew], names: [String] = [""]) {
            for language in languages { for name in names { cases.append(Case(text, language, name)) } }
        }

        let folders = ["Transcripts", "../scripts"].map { tests.appending(path: $0) }
        for folder in folders {
            for file in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() where file.hasSuffix(".txt") {
                let name = switch file {
                case "english-team.txt": "Sam Reyes"
                case "hebrew-team.txt": "נועה רגב"
                case _ where file.hasPrefix("hebrew"): "יעל"
                default: "Tom Alder"
                }
                for line in try String(contentsOf: folder.appending(path: file), encoding: .utf8).split(separator: "\n") {
                    // Without the time and the speaker, as the app gives it.
                    let said = line.wholeMatch(of: /(?:\[[\d:]+\] )?(?:Me|Them|me|them): (.+)/)?.output.1
                    add(String(said ?? line), names: ["", name])
                }
            }
        }
        for item in englishTuned + englishFresh + englishSpoken + hebrewTuned + hebrewFresh + hebrewSpoken { add(item.text) }
        // Every text in the detector's own tests, and with the names used there.
        let source = try String(contentsOf: tests.appending(path: "QuestionDetectorTests.swift"), encoding: .utf8)
        for match in source.matches(of: /"([^"\\]+)"/) { add(String(match.output.1), names: ["", "Sam Reyes", "נעם ברק"]) }

        for text in edges { add(text, [.english, .hebrew, .german, .japanese]) }
        for (text, name) in named { add(text, names: ["", name]) }
        for text in long { add(text) }
        return cases
    }

    private static let edges = [
        // Nothing, or nearly
        "", " ", "\n", "\t \n ", "?", "??", "?!", "!?", "...", "…", ".", "？", "。", "a", "א", "?\n?", "\u{200F}", "\u{FEFF}", "\u{00A0}?\u{00A0}",
        // Apostrophes
        "What’s the plan", "What's the plan", "What‘s the plan", "Whatʼs the plan", "What`s the plan", "isn’t it done", "isn't it done",
        "so don’t you think it is late", "I’d love to hear more", "how’s it going", "How’s it going with the new release then",
        "I’m curious about that", "we’re wondering whether it works", "who’d want that", "let’s design a cache",
        // Stutters
        "what what is it", "is is there a plan", "the the the plan is is ready", "can can you see it", "how, how do you do it", "how how how do you do it",
        "I, I, I think so", "it's it's fine", "don't don't do that", "that that is what I said", "What what is the plan", "WHAT what is the plan",
        "no no no", "go go go gopher", "what whatever is it", "מה מה זה", "אז אז מתי זה קורה", "יש יש לך זמן", "כמה, כמה זה עולה", "é é what is it",
        "any 5 5 updates", "a_b a_b what is it", "what  what is it", "you, you know",
        // Fillers
        "um what is it", "uh, is there a plan", "Um. Is there a plan", "any update on the, uh, the migration", "erm, er, uhm how do you do it", "uh", "um?", "uh?",
        "so uh you support it", "umbrella is there", "is uh there a plan", "אה מתי זה קורה", "אמ, כמה זה עולה", "אהה, אתם מגיעים", "אמא שלי באה מחר", "אה?",
        // Tag questions
        "right?", "Right?", "RIGHT?", "okay?", "ok?", "yeah?", "really?", "no?", "you know?", "you know what I mean?", "make sense?", "and right?", "so, right?",
        "well, okay?", "but yeah, no?", "right ?", "right??", "right？", "right!?", "It works, right?", "It works, right.", "It works, right", "It works, yeah.",
        "it's done, no.", "it's done, correct", "נכון?", "בסדר?", "אוקיי?", "באמת?", "כן?", "לא?", "טוב?", "אז נכון?", "נכון？", "זה עובד, נכון?", "is it right?",
        // Small talk
        "can you hear me", "Can you hear me? What is the plan for today?", "can you hear me okay", "do you see the screen", "how are you", "how are you doing today my friend",
        "how are you going to do it by Friday", "How are you handling the migration", "How are you handling the migration?", "שומעים אותי?", "רואים את המסך?", "מה נשמע?", "מה שלומך?", "מה שלומכם היום חברים יקרים שלי", "שומעת אותי טוב עכשיו או שיש בעיה",
        // Told rather than asked
        "He asked me why it broke", "he asked me why it broke, do you know", "they were like what is this", "no idea what is wrong", "it doesn't matter who is there",
        "it doesn’t matter who is there", "she keeps asking when it is ready", "הוא שאל אותי מתי זה קורה", "הוא שאל מתי זה קורה, אולי אתם יודעים", "לא משנה מה זה", "אני לא יודע איפה זה",
        "אין לי מושג למה זה קרה", "אין מה לעשות",
        // Lookahead, and words that only look like others
        "what is why we are here", "what is it", "what we need is time", "why we do it", "how is why", "what that is what I meant", "why not", "who else", "why that", "why that is how",
        "whatever", "somewhat is", "what-is", "what_is it", "what is_", "what1 is it", "tell me", "retell me", "tell men", "describe a thing", "describer a", "what's", "whats the plan",
        "the who plays there", "so who plays there", "so, who plays there", "who plays there", "Is", "is it", "it is", "Or is it", "then is it", "nor is it",
        "how much", "how much is it", "how many red cars are there", "how many big red cars are there", "how many very big red cars are there", "how longer is it",
        "מה שאמרת", "מה שלום", "מי שרוצה יבוא", "מתי שתרצה", "איך שתרצו", "מה ש", "מה שa", "כשמתי הגיע", "ושמתי זה", "ומתי זה", "שמתי זה", "ומה זה", "מהיר מאוד", "מיכל באה",
        "הצוות שלך ומשהו", "הצוות שלך עובד", "המערכת שלכם ועוד", "המערכת שלכם מהירה", "שלחתם את זה", "אז שלחתם את זה", "ואז שלחתם את זה", "הם אמרו ששלחתם", "רגע, שלחתם את זה", "אתם שם",
        "כמה לקוחות", "יש כמה לקוחות", "עוד כמה לקוחות", "בכמה זה", "הנה, כמה דברים", "בכל כמה ימים", "אתמול כמה אנשים באו", "אפשר לדחות", "אפשר, לדחות", "אפשר בבקשה",
        // Hebrew with and without vowel letters, and with points
        "מה זה", "מָה זֶה", "מַה זה", "לָמָּה זה קרה", "למה זה קרה", "אתם יכולים לבוא", "אתם יכלים לבוא", "איזו גרסה", "אזו גרסה", "אִיזוֹ גרסה", "היכן זה", "היכן־זה", "מה־זה", "מה-זה",
        "אוקיי קיבלת", "אוקי קיבלת", "תוכלי לבוא", "תכלי לבוא", "מתי׳", "ארה\"ב מתי", "ארה״ב מתי", "צ'ק מתי", "\u{200F}מתי זה\u{200F}", "מ\u{200F}תי זה",
        // Mixed
        "how does זה עובד עם ה-API", "אנחנו ב-production, is it stable", "ה-API שלכם עובד", "ה-API שלכם stable", "what is המחיר", "מתי ה-deadline", "I told them מתי זה", "שלחתי email, what do you think",
        "the קמיליון system", "כן, sure", "yes, מתאים לך", "מה what", "whatמה is", "מהwhat is", "send לי", "he said שלום",
        // Punctuation
        "It is late。Is it？Yes！", "it is late。is it", "你好吗？", "これは何ですか？", "これは何ですか。", "ＷＨＡＴ is it", "what is it？", "what is it?.", "what is it.?", "Is it؟", "is it⁇", "is it?!?!",
        "It costs 0.4 percent. Is it a lot?", "Does it cost 0.4 percent?", "What is in app.js or main.py?", "e.g. is it", "Go to example.com? No.", "U.S. is it", "\"What is it?\" he said.", "(is it done?)", "(is it done)", "¿Qué es?", "is it done?\"", "What is it?? Really??",
        "First line\nis it done\nlast line", "First line\r\nis it done\r\nlast line", "First line\ris it done\rlast line", "First\u{2028}is it done\u{2028}last", "First\u{85}is it done", "a\u{0B}is it", "is\u{00A0}it done", "is it\tdone",
        "what\tis it", "what  is it", "  what is it  ", "what is it \u{200B}", "\u{200B}what is it?\u{200B}", "One. Two? Three. Four? Five.", "One.Two?Three.Four?Five.",
        "He left, is it done", "He left,is it done", "He left ,is it done", "He left; is it done", "He left - is it done", "He left — is it done",
        // Capitals and combining marks
        "WHAT IS IT", "What Is It", "ıs it done", "İs it done", "IŞ IT", "ſo is it", "What is the café\u{301}", "cafe\u{301} is it?", "wha\u{301}t is it", "what\u{301} is it", "what is it?\u{301}", "what is it\u{301}", "is\u{301} it done",
        "no\u{301}?", "right?\u{FE0F}", "so\u{301}, is it", "naïve? naïve is it", "STRASSE is it", "straße is it",
        // Emoji
        "👍", "👍?", "is it done 👍", "👍 is it done", "👍is it done", "is it 👨‍👩‍👧‍👦 done?", "what 👍 is it", "is it done?👍", "🇮🇱 מתי זה", "🇮🇱מתי זה", "what is it 1️⃣", "right?👍", "👩🏽‍💻 can you see it", "❓", "is it❓", "is it ⁉️",
        // Other languages and digits
        "Was ist das", "Wie geht es dir?", "Können Sie das wiederholen", "Что это?", "Что это", "무엇입니까?", "ما هذا؟", "3 is it 4", "4 4 is it", "what is 4", "٣ what is it", "a\\b is it", "$1 what is it", "\\1 \\1 what is it",
    ]

    private static let named = [
        ("Sam, thoughts", "sam"), ("SAM thoughts", "Sam"), ("sam's idea", "Sam"), ("Sams idea", "Sam"), ("Sam thanks", "Sam"), ("Hi Sam", "Sam"), ("Highway Sam", "Sam"),
        ("Good morning Sam", "Sam"), ("good morning. Sam", "Sam"), ("Thanks. Sam, thoughts. Bye.", "Sam"), ("Sam?", "Sam"), ("the same", "Sam"), ("_Sam_", "Sam"), ("Sam1", "Sam"), ("👍Sam", "Sam"),
        ("Sam", "  Sam   Reyes "), ("Sam", " "), ("J, thoughts", "J"), ("Jo, thoughts", "Jo"), ("Reyes, thoughts", "Sam Reyes"), ("Jean-Luc, thoughts", "Jean-Luc Picard"), ("Jean, thoughts", "Jean-Luc Picard"),
        ("O'Brien, thoughts", "O'Brien"), ("O’Brien, thoughts", "O’Brien"), ("José, thoughts", "José"), ("Jose\u{301}, thoughts", "José"), ("José, thoughts", "Jose\u{301}"), ("Jose, thoughts", "José"),
        ("Sam Sam, thoughts", "Sam"), ("uh Sam", "Sam"), ("Um, thoughts", "Um"), ("he asked Sam why it broke", "Sam"), ("Can you hear me Sam", "Sam"), ("can you hear me Sam my old friend", "Sam"),
        ("İpek, thoughts", "İpek"), ("ipek, thoughts", "İpek"), ("Straße, thoughts", "STRASSE"), ("Анна, что думаешь", "Анна"), ("美咲、どう", "美咲"), ("美咲 どう", "美咲"),
        ("נועם משהו להוסיף", "נעם"), ("נעם משהו להוסיף", "נועם"), ("נוֹעם משהו להוסיף", "נעם"), ("נֹעַם משהו להוסיף", "נעם"), ("דויד בוא", "דוד"), ("דוד בוא", "דויד"), ("דור בוא", "דר"), ("דר בוא", "דור"),
        ("יעל בואי", "יעל"), ("ליעל יש רעיון", "יעל"), ("יואל בוא", "יעל"), ("שירי בואי", "שיר"), ("שיר בואי", "שירי"), ("תודה נועם", "נעם"), ("היי נועם", "נעם"), ("שלום נועם", "נעם"), ("יום טוב נועם", "נעם"),
        ("רון בוא", "רן"), ("רן בוא", "רון"), ("ואו בוא", "או"), ("אביב הגיע", "אבב"), ("גל, מוכן", "גל"), ("גיל, מוכן", "גל"), ("Noam בוא", "Noam"), ("נועם, ready", "נועם ברק"), ("ליאור-דן בוא", "ליאור"),
    ]

    private static let long: [String] = {
        let english = "we moved the servers over the weekend and nobody noticed anything until Monday morning when the alerts came in "
        let hebrew = "העברנו את השרתים בסוף השבוע ואף אחד לא שם לב עד יום שני בבוקר כשהתחילו להגיע התראות "
        return [
            String(repeating: english, count: 45), String(repeating: english, count: 45) + "so what do you think",
            "what " + String(repeating: english, count: 20) + "you", String(repeating: english, count: 20) + "is it done? " + String(repeating: english, count: 20),
            String(repeating: hebrew, count: 45), String(repeating: hebrew, count: 45) + "מתי זה קורה",
            String(repeating: "It moved. ", count: 200) + "Is it done?", String(repeating: "Is it done? It moved. ", count: 100),
            String(repeating: "a", count: 3_000), String(repeating: "what ", count: 500), String(repeating: "no, ", count: 500), String(repeating: "?", count: 500),
            String(repeating: "the plan ", count: 300) + "is ready", String(repeating: "👨‍👩‍👧‍👦", count: 200) + " is it",
        ]
    }()
}
