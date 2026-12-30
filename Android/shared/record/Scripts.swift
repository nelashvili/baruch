import Foundation

func json(_ value: Any) -> String { Case.current.text(value) }

/// What a request is for, from what the bridge says of it.
func job(_ ask: [String: Any]) -> String {
    let prompt = ask["prompt"] as! String, tools = ask["tools"] as! String, instructions = ask["instructions"] as! String
    if tools == "web" || tools == "side" { return tools }
    if tools == "accounts" { return instructions.hasPrefix("A call is about to start") ? "briefing" : "accounts" }
    if let schema = ask["schema"] as? String { return schema.contains("followUps") ? "notes" : schema.contains("actionItems") ? "final" : "names" }
    if instructions.hasPrefix("You are an interpreter") { return "translation" }
    if ask["model"] as? String == "matter" { return "check" }
    if instructions.contains("Someone else does the looking up") { return "choice" }
    if instructions.contains("in the excerpts, which are from files") { return "files" }
    return prompt.hasSuffix("Update the hints.") ? "hints" : "answer"
}

func end(_ text: String, usd: Double = 0.01) -> [String: Any] { ["text": text, "isEnd": true, "inputTokens": 1200, "outputTokens": 80, "usd": usd, "toolsUsed": [String](), "webQueries": [String]()] }
func said(_ text: String, after: Int = 2, pieces: [String] = []) -> Said { Said(after: after, pieces: pieces, end: end(text)) }

func settings(_ more: [String: Any] = [:]) -> [String: Any] {
    ["userName": "Netta", "isProactive": true, "looksThingsUp": true, "searchesWeb": true, "writesBriefing": true, "tellsVoicesApart": true,
     "translatesWithAssistant": true, "hasKey": true, "monthlyLimit": 20, "accountTools": ["mail_search", "calendar_list"]].merging(more) { $1 }
}
func start(_ id: Int, _ more: [String: Any] = [:]) -> [String: Any] {
    ["start": ["id": uuid(id), "appName": "Zoom", "participants": ["Dana", "Tom"], "background": "Weekly sync with Northwind about the renewal.", "microphoneOnly": false].merging(more) { $1 }]
}
func uuid(_ n: Int) -> String { "AAAAAAAA-0000-4000-8000-" + String(format: "%012d", n) }

/// A voice near one of a few directions.
func voice(_ who: Int, _ chance: inout Chance) -> [Double] { (0..<12).map { i in (i == who * 3 ? 1.0 : 0.05) + Double(chance.below(100)) / 1000 } }

extension Case {
    /// Heard just now.
    func say(_ text: String, me: Bool = false, language: String = "english", voice: [Double]? = nil, late: Double = 0, long: Double = 5) {
        let end = 1_790_000_000 + Double(millisecond) / 1000 - late
        var line: [String: Any] = ["isMe": me, "text": text, "began": end - long, "ended": end, "language": language]
        if let voice { line["voice"] = voice }
        tell("line", ["line": line])
    }
}

/// An AI that does its job, with what is given here in place of its usual replies, each once.
func helpful(_ given: [String: [String]] = [:]) -> (Case, [String: Any]) -> Said {
    var left = given
    return { _, ask in
        let job = job(ask)
        if var texts = left[job], !texts.isEmpty {
            let text = texts.removeFirst()
            left[job] = texts
            if text.hasPrefix("error:") { return Said(after: 2, end: ["error": String(text.dropFirst(6))]) }
            if text == "never" { return Said() }
            return job == "answer" ? said(text, after: 1, pieces: text.split(separator: " ", maxSplits: 2).map { $0 + " " }) : said(text)
        }
        switch job {
        case "notes": return said(json(["summary": "They talk about the renewal.", "decisions": ["The launch is on Thursday."], "followUps": ["Who sends the contract?"], "memory": ["Renewal: 4,200 a year"]]))
        case "final": return said(json(["title": "Renewal with Northwind", "corrections": [["heard": "Blue Harbor", "meant": "Blue Harbour"]], "summary": "The renewal was agreed.",
                                        "decisions": ["Launch on Thursday"], "actionItems": [["task": "Send the contract", "owner": "Me", "due": "Friday"], ["task": "Check the import", "owner": NSNull(), "due": NSNull()]]]), after: 6)
        case "names": return said(json(["speakers": [Any]()]))
        case "translation": return said("זה תרגום של השורה", after: 1)
        case "choice": return said(json(["kind": "none", "query": ""]))
        case "check": return said(json(["summary": "The renewal.", "query": "", "why": "", "importance": "passing", "cv": false, "web": ""]))
        case "answer": return said("I'd start with the renewal.", after: 1, pieces: ["I'd ", "start with "])
        case "hints": return said("- The renewal\n+ The launch")
        default: return said("[nothing]")
        }
    }
}

/// Each about one thing. Every name, number and word in them is made up.
nonisolated(unsafe) let scripts: [(String, [String: String], (Case) -> Void)] = [
    ("a call in English, from start to final notes", [:], { c in
        c.ai = helpful(["answer": ["We could take the discount and renew for two years."], "choice": [#"{"kind": "accounts", "query": "Blue Harbor discount"}"#],
                        "accounts": ["- Blue Harbor gets 10% off. [Slack: #sales]"]])
        c.tell("setUp", ["settings": settings()]); c.wait(2)
        c.tell("start", start(1)); c.wait(4)
        c.say("Hi, this is Dana from Northwind."); c.wait(8)
        c.say("Hello Dana, good to hear you.", me: true); c.wait(10)
        c.say("What do you think about the new pricing?"); c.wait(20)
        c.say("I think it is fair, but we should get a discount for two years.", me: true); c.wait(12)
        c.say("Do you remember what we agreed with Blue Harbor about the discount?"); c.wait(30)
        c.tell("answerNow"); c.wait(14)
        c.tell("lookUp"); c.wait(30)
        c.tell("updateNotes"); c.wait(120)
        c.say("Great, then let's talk on Thursday."); c.wait(8)
        c.tell("stop", ["text": "user"]); c.wait(60)
        c.tell("open", ["id": uuid(1)]); c.wait(1)
        for kind in ["plain", "html", "markdown"] { c.tell("share", ["id": uuid(1), "text": kind]) }
        c.wait(1)
    }),
    ("a call in Hebrew, with names from the talk", [:], { c in
        var chance = Chance(5)
        c.ai = helpful(["names": [#"{"speakers": [{"label": "Voice 1", "name": "דנה", "evidence": [{"kind": "introduced", "line": 0, "said": "דנה"}]}]}"#]])
        c.tell("setUp", ["settings": settings(["accountTools": [String]()])]); c.wait(1)
        c.tell("start", start(1, ["language": "hebrew", "participants": [String](), "appName": "WhatsApp"])); c.wait(2)
        for text in ["שלום, מדברת דנה מחברת צפון.", "החלטנו לדחות את ההשקה ליום חמישי.", "כמה עולה החידוש לשנה הבאה?", "אני אבדוק מתי סיכמנו על החידוש.", "תודה, דנה."] {
            c.say(text, language: "hebrew", voice: voice(1, &chance)); c.wait(7)
            c.say("אוקיי, נשמע טוב מאוד לכולנו.", me: true, language: "hebrew", voice: voice(0, &chance)); c.wait(6)
        }
        c.wait(40)
        c.tell("stop"); c.wait(80)
        c.tell("open", ["id": uuid(1)]); c.wait(1)
        c.tell("renameSpeaker", ["id": uuid(1), "was": "דנה", "name": "דנה לוי"])
        c.tell("share", ["id": uuid(1)]); c.wait(1)
    }),
    ("both languages, read in English", [:], { c in
        c.ai = helpful(["translation": ["We decided to postpone the launch.", "error:Overloaded", "How much is the renewal?"]])
        c.tell("setUp", ["settings": settings()]); c.wait(1)
        c.tell("start", start(1)); c.wait(1)
        c.say("Which version of Kubernetes do you run?"); c.wait(6)
        c.tell("translate", ["text": "english"]); c.wait(2)
        for text in ["החלטנו לדחות את ההשקה ליום חמישי.", "כמה עולה החידוש לשנה הבאה?", "צריך לדבר עם Blue Harbor על ההנחה."] { c.say(text, language: "hebrew"); c.wait(9) }
        c.tell("translate", ["text": "hebrew"]); c.wait(30)
        c.tell("translate"); c.wait(3)
        c.tell("translate", ["text": "english"]); c.wait(2)
        c.say("קוראים לי רפי ואני אחראי על התמיכה.", language: "hebrew")
        c.tell("stop"); c.wait(60)
        c.tell("open", ["id": uuid(1)]); c.wait(1)
    }),
    ("quiet, then not, then without lookups", [:], { c in
        c.ai = helpful()
        c.tell("setUp", ["settings": settings(["isProactive": false])]); c.wait(1)
        c.tell("start", start(1)); c.wait(1)
        c.say("What do you think about the new pricing?"); c.wait(130)
        c.tell("answerNow", ["text": "What is the price?"]); c.wait(10)
        c.tell("settings", ["settings": settings()]); c.wait(12)
        c.say("How does the import of the old orders work, and who takes care of it?"); c.wait(3)
        c.tell("settings", ["settings": settings(["isProactive": false])]); c.wait(6)
        c.tell("settings", ["settings": settings(["looksThingsUp": false])]); c.wait(6)
        c.say("Can you look up the contract?"); c.wait(20)
        c.tell("stop"); c.wait(40)
    }),
    ("limits and failures, and a key that comes late", [:], { c in
        c.ai = helpful(["answer": ["error:limit"], "notes": ["error:The connection was lost: connection error", "no json"], "final": ["error:Overloaded", "{\"summary\": 1}"]])
        c.tell("setUp", ["settings": settings(["hasKey": false])]); c.wait(1)
        c.tell("start", start(1)); c.wait(2)
        c.say("What do you think about the new pricing?"); c.wait(8)
        c.tell("settings", ["settings": settings()]); c.wait(8)
        c.say("Can you tell us about yourself?"); c.wait(10)
        c.tell("updateNotes"); c.wait(12)
        c.tell("answerNow"); c.wait(12)
        c.tell("settings", ["settings": settings(["monthlyLimit": 50])]); c.wait(3)
        c.say("Which version of Kubernetes do you run?"); c.wait(20)
        c.tell("updateNotes"); c.wait(10)
        c.tell("stop"); c.wait(60)
        c.tell("writeNotes", ["id": uuid(1)]); c.wait(40)
        c.tell("open", ["id": uuid(1)]); c.wait(1)
    }),
    ("an AI that never answers", [:], { c in
        c.ai = { _, _ in Said() }
        c.tell("setUp", ["settings": settings()]); c.wait(1)
        c.tell("start", start(1)); c.wait(1)
        c.say("What do you think about the new pricing?"); c.wait(4)
        c.tell("lookUp"); c.wait(2)
        c.tell("updateNotes"); c.wait(120)
        c.say("We decided to move the launch to Thursday because the security review isn't done yet.")
        c.tell("translate", ["text": "hebrew"]); c.wait(160)
        c.tell("stop"); c.wait(1300)
        c.tell("open", ["id": uuid(1)]); c.wait(1)
    }),
    ("files: added, used, taken away and refused", [:], { c in
        c.ai = helpful(["choice": [#"{"kind": "files", "query": "renewal price"}"#], "files": ["- The renewal costs 4,200 a year. [1]"]])
        c.tell("setUp", ["settings": settings()]); c.wait(1)
        c.tell("addFile", ["name": "Renewal.md", "pages": [Talk.documents[0]], "isPaged": false, "isMarkdown": true])
        c.tell("addFile", ["name": "Offer.pdf", "pages": Talk.documents[1].components(separatedBy: "\n\n"), "isPaged": true]); c.wait(1)
        c.tell("addFile", ["name": "Scan.pdf", "pages": ["", " 2 "], "isPaged": true])
        c.tell("addFile", ["name": "Empty.txt", "pages": [" \n "]]); c.wait(1)
        c.tell("start", start(1)); c.wait(2)
        c.say("What does the renewal cost, is it in the offer?"); c.wait(16)
        c.tell("lookUp"); c.wait(14)
        c.tell("answerNow", ["text": "What does the renewal cost?"]); c.wait(8)
        if let files = (c.news["live"] as? [String: Any])?["files"] as? [[String: Any]], let first = files.first { c.tell("removeFile", ["id": first["id"]!]) }
        c.wait(4)
        c.tell("stop"); c.wait(40)
        for i in 1...11 { c.tell("addFile", ["name": "More \(i).txt", "pages": ["Line \(i)"]]) }
        c.wait(2)
        c.tell("open", ["id": uuid(1)]); c.wait(1)
    }),
    ("only the microphone, with a voice that is known", ["my-voice.json": #"{"voice":[1,0.05,0.05,0.05,0.05,0.05,0.05,0.05,0.05,0.05,0.05,0.05],"calls":3}"#], { c in
        var chance = Chance(8)
        c.ai = helpful()
        c.tell("setUp", ["settings": settings()]); c.wait(1)
        c.tell("start", start(1, ["microphoneOnly": true, "participants": [String]()])); c.wait(2)
        for i in 0..<14 {
            c.say(Talk.english[i], me: true, voice: i % 5 == 4 ? nil : voice(i % 3, &chance)); c.wait(8)
        }
        c.tell("renameSpeaker", ["id": uuid(1), "was": "Speaker 2", "name": "Dana  Levi"]); c.wait(6)
        c.say("Which version of Kubernetes do you run?", me: true, voice: voice(1, &chance)); c.wait(8)
        c.tell("stop"); c.wait(70)
        c.tell("forgetVoice"); c.wait(1)
        c.tell("open", ["id": uuid(1)]); c.wait(1)
    }),
    ("what the call is about, from the accounts and the web, with an earlier call",
     ["calls/BBBBBBBB-0000-4000-8000-000000000001.json": #"{"id":"BBBBBBBB-0000-4000-8000-000000000001","title":"Weekly","appName":"Zoom","began":811600000,"duration":900,"isHebrew":false,"userName":"Netta","participants":["Dana"],"background":"","transcript":[{"id":"CCCCCCCC-0000-4000-8000-000000000001","isMe":false,"time":811600010,"text":"We renew in March.","name":"Dana"}],"notes":{"summary":"The renewal is in March.","decisions":["Renew"],"followUps":[]}}"#], { c in
        c.ai = helpful(["check": [#"{"summary": "A renewal with Northwind.", "query": "Northwind renewal", "why": "It is what they talk about", "importance": "main", "cv": true, "web": "Northwind Traders"}"#],
                        "side": ["- The renewal was agreed on 3 March. [Gmail: Renewal]\n- Dana leads it. [Past call: Weekly]\nWEB: yes"], "web": ["- Northwind sells food. [northwind.example]"],
                        "briefing": ["- Dana leads the project. [Calendar: Kickoff]"]])
        c.tell("setUp", ["settings": settings()]); c.wait(1)
        c.tell("start", start(1)); c.wait(1)
        for i in [0, 3, 9, 10, 12, 13, 19] { c.say(Talk.english[i]); c.wait(9) }
        c.wait(80)
        c.tell("answerNow"); c.wait(8)
        c.tell("stop"); c.wait(60)
        c.tell("open", ["id": uuid(1)]); c.wait(1)
        c.tell("delete", ["ids": ["BBBBBBBB-0000-4000-8000-000000000001"]]); c.wait(1)
    }),
    ("saved calls: old, broken, renamed, searched and deleted", oldCalls, { c in
        c.ai = helpful()
        c.tell("setUp", ["settings": settings()]); c.wait(2)
        for word in ["renewal", "חידוש", "  Dana ", "nothing like it", ""] { c.tell("search", ["text": word]); c.wait(1) }
        for id in oldCalls.keys.sorted().compactMap({ UUID(uuidString: String($0.dropFirst(6).dropLast(5)))?.uuidString }) {
            c.tell("open", ["id": id]); c.wait(1)
            c.tell("share", ["id": id]); c.wait(1)
        }
        let first = "DDDDDDDD-0000-4000-8000-000000000001"
        c.tell("renameCall", ["id": first, "name": "Another <name>"])
        c.tell("renameSpeaker", ["id": first, "was": "Dana", "name": "Maya"]); c.wait(1)
        c.tell("renameSpeaker", ["id": first, "was": "Them", "name": "Tom"]); c.wait(1)
        c.tell("writeNotes", ["id": "DDDDDDDD-0000-4000-8000-000000000002"]); c.wait(3)
        c.tell("renameSpeaker", ["id": "DDDDDDDD-0000-4000-8000-000000000002", "was": "Dana", "name": "Dana Levi"]); c.wait(20)
        c.tell("delete", ["ids": [first, "DDDDDDDD-0000-4000-8000-00000000FFFF"]]); c.wait(2)
        c.tell("start", start(1)); c.wait(1); c.tell("stop"); c.wait(2)
    }),
    ("commands that make no sense", [:], { c in
        c.tell("setUp", ["settings": settings()]); c.wait(1)
        c.tell("dance")
        c.tell("start", ["start": ["id": "no"]])
        c.tell("line", ["line": ["text": 5]])
        c.tell("settings", ["settings": ["userName": "x"]])
        c.tell("answerNow"); c.tell("lookUp"); c.tell("updateNotes"); c.tell("stop"); c.tell("open", ["id": uuid(9)]); c.tell("share", ["id": uuid(9)]); c.tell("writeNotes", ["id": uuid(9)])
        c.say("Nobody listens."); c.wait(2)
    }),
]

let oldCalls: [String: String] = [
    "calls/DDDDDDDD-0000-4000-8000-000000000001.json": #"{"id":"DDDDDDDD-0000-4000-8000-000000000001","title":"Zoom call","appName":"Zoom","began":790000000.25,"duration":61.5,"isHebrew":false,"userName":"","participants":[],"background":"","transcript":[{"id":"CCCCCCCC-0000-4000-8000-000000000011","isMe":false,"time":790000001,"text":"The renewal \u2028is in <March> 🙂."},{"id":"CCCCCCCC-0000-4000-8000-000000000012","isMe":true,"time":790000004.5,"text":"Fine by me."},{"id":"CCCCCCCC-0000-4000-8000-000000000013","isMe":false,"time":790000009,"text":"Thanks.","name":"Dana"}],"notes":{"summary":"Dana says when.","decisions":[],"followUps":["Ask Dana"]}}"#,
    "calls/DDDDDDDD-0000-4000-8000-000000000002.json": #"{"future":{"a":[1,2]},"id":"dddddddd-0000-4000-8000-000000000002","title":"Call with Dana","appName":"Meet","began":795000000,"duration":4000,"isHebrew":true,"language":"hebrew","userName":"Netta","participants":["Dana"],"background":"על החידוש","transcript":[{"id":"CCCCCCCC-0000-4000-8000-000000000021","isMe":false,"time":795000001,"text":"החידוש במרץ.","name":"Dana","translation":"The renewal is in March."}],"notes":{"summary":"Dana מדברת על החידוש.","decisions":["לחדש"],"followUps":[]},"files":["הצעה.pdf"],"lookups":[{"id":"CCCCCCCC-0000-4000-8000-000000000022","time":795000100,"query":"renewal","isWeb":true,"facts":[{"text":"It is in March.","source":"a.example"}]}]}"#,
    "calls/DDDDDDDD-0000-4000-8000-000000000003.json": #"{"id":"DDDDDDDD-0000-4000-8000-000000000003","title":"The budget: a/b","appName":"Microphone","began":801234567.89,"duration":7322,"isHebrew":false,"language":"german","userName":"Netta","participants":["Dana","Tom","Maya"],"background":"","transcript":[],"notes":{"summary":"","decisions":[],"followUps":[]},"final":{"summary":"One.\nTwo & three.","decisions":["A [link](x)"],"actionItems":[{"task":"Send it","owner":"Me","due":"Friday"},{"task":"Read it"}],"corrections":null},"microphoneOnly":true}"#,
    "calls/DDDDDDDD-0000-4000-8000-000000000004.json": #"{"id":"DDDDDDDD-0000-4000-8000-000000000004","title":"Cut off","appName":"Zo"#,
    "calls/DDDDDDDD-0000-4000-8000-000000000005.json": #"{"id":"DDDDDDDD-0000-4000-8000-000000000005","title":"No date","appName":"Zoom","duration":1,"isHebrew":false}"#,
    "calls/empty.json": "", "calls/notes.txt": "Not a call.",
]
