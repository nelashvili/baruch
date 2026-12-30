import Foundation

/// A call made up by chance: who says what, what the user does, and what the AI answers, sometimes late, wrong or never.
func randomScript(_ seed: Int) -> ([String: String], (Case) -> Void) {
    var chance = Chance(seed)
    var files: [String: String] = [:]
    for i in 0..<chance.below(5) { files["calls/\(savedID(i)).json"] = randomCall(i, &chance) }
    if chance.happens(20) { files["calls/\(savedID(8)).json"] = String(randomCall(8, &chance).dropLast(chance.below(60) + 1)) }
    if chance.happens(50) { files["my-voice.json"] = json(["voice": voice(0, &chance), "calls": chance.below(12) + 1], sorted: true) }
    return (files, { run($0, chance) })
}

private func savedID(_ n: Int) -> String { "EEEEEEEE-0000-4000-8000-" + String(format: "%012d", n) }
private func json(_ value: Any, sorted: Bool) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self) }

private func randomCall(_ n: Int, _ c: inout Chance) -> String {
    let began = 780_000_000 + Double(c.below(30_000_000)) + Double(c.below(4)) / 4
    let isHebrew = c.happens(40)
    func sentence(_ c: inout Chance) -> String { c.one(isHebrew ? Talk.hebrew : Talk.english) }
    var time = began
    var call: [String: Any] = ["id": savedID(n), "title": c.one(["Zoom call", "The renewal", "Call with Dana", "Conversation"]), "appName": c.one(["Zoom", "WhatsApp", "Microphone"]),
                               "began": began, "duration": Double(c.below(9000)), "isHebrew": isHebrew, "userName": c.one(["", "Netta"]), "participants": c.some(["Dana", "Tom", "דנה"], most: 2), "background": c.one(["", "About the renewal"]),
                               "transcript": (0..<c.below(9)).map { i -> [String: Any] in
                                   time += Double(c.below(20))
                                   var line: [String: Any] = ["id": String(format: "FFFFFFFF-0000-4000-%04d-%012d", n, i), "isMe": c.happens(40), "time": time, "text": sentence(&c)]
                                   if c.happens(50) { line["name"] = c.one(Talk.names) }
                                   if c.happens(20) { line["translation"] = c.one(Talk.english) }
                                   return line
                               },
                               "notes": ["summary": c.one(["", sentence(&c)]), "decisions": c.some(Talk.english, most: 2), "followUps": c.some(Talk.english, most: 2)]]
    if c.happens(50) { call["language"] = isHebrew ? "hebrew" : "english" }
    if c.happens(50) {
        var final: [String: Any] = ["summary": sentence(&c), "decisions": c.some(Talk.english, most: 2), "actionItems": [["task": sentence(&c), "owner": "Dana"], ["task": "Call back", "due": "Friday"]]]
        if c.happens(50) { final["corrections"] = [["heard": "renewal", "meant": "renewals"]] }
        call["final"] = final
    }
    if c.happens(20) { call["microphoneOnly"] = true }
    if c.happens(30) { call["files"] = ["Offer.pdf"] }
    if c.happens(30) { call["lookups"] = [["id": String(format: "FFFFFFFF-0000-4000-9000-%012d", n), "time": began + 5, "query": "renewal", "isWeb": c.happens(50), "facts": [["text": "In March.", "source": "a.example"]], "isAboutCall": true]] }
    if c.happens(10) { call["aFieldFromLater"] = ["a": 1] }
    return json(call, sorted: true)
}

private func run(_ c: Case, _ given: Chance) {
    c.isApart = true
    var chance = given
    let trouble = chance.one([0, 0, 5, 20, 60]), speed = chance.one([2, 4, 12])
    var replies = Chance(chance.below(1_000_000))
    c.ai = { c, ask in randomReply(ask, trouble: trouble, speed: speed, isLive: c.isLive, &replies) }
    var now = settings(["accountTools": chance.happens(60) ? ["mail_search", "calendar_list"] : [String](), "hasKey": chance.happens(90), "userName": chance.one(["", "Netta", "תום"]), "writesBriefing": chance.happens(50)])
    func change(_ chance: inout Chance) {
        let key = chance.one(["isProactive", "looksThingsUp", "searchesWeb", "writesBriefing", "tellsVoicesApart", "translatesWithAssistant", "hasKey", "isProactive"])
        now[key] = !(now[key] as! Bool)
        if chance.happens(20) { now["monthlyLimit"] = chance.below(50) }
        c.tell("settings", ["settings": now])
    }
    c.tell("setUp", ["settings": now])
    c.wait(chance.below(3))
    for number in 1...(1 + chance.below(3)) {
        let id = uuid(number), main = chance.one(["english", "english", "hebrew"]), other = chance.one([0, 10, 50]), microphone = chance.happens(20), people = chance.below(3) + 1
        if chance.happens(30) { addFile(c, &chance) }
        var more: [String: Any] = ["appName": chance.one(["Zoom", "WhatsApp", "Meet"]), "participants": chance.some(["Dana", "Tom", "Maya", "רפי"], most: 3), "background": chance.one(["", "Weekly sync about the renewal."]), "microphoneOnly": microphone]
        if chance.happens(50) { more["language"] = main }
        c.tell("start", start(number, more))
        for _ in 0..<(chance.one([5, 20, 60])) {
            c.wait(chance.one([1, 2, 3, 6, 10, 20]))
            switch chance.below(100) {
            case 0..<70:
                let language = chance.happens(other) ? (main == "english" ? "hebrew" : "english") : main
                let isMe = microphone || chance.happens(35), who = isMe && !microphone ? (chance.happens(85) ? 0 : 3) : chance.below(people) + (microphone ? 0 : 1)
                let text = chance.one(language == "hebrew" ? Talk.hebrew : Talk.english)
                c.say(text, me: isMe, language: language, voice: chance.happens(85) ? voice(who, &chance) : nil, late: chance.one([0, 0, 0, 2, 10, 70]), long: chance.one([0.5, 2, 3.5, 5, 9, 14, 25]))
                if !microphone, chance.happens(10) { c.say(text, me: !isMe, language: language, late: 1) }  // The microphone hears the speaker.
            case 70..<74: c.tell("answerNow", chance.happens(40) ? ["text": chance.one(Talk.english)] : [:])
            case 74..<77: c.tell("lookUp")
            case 77..<79: c.tell("updateNotes")
            case 79..<84: change(&chance)
            case 84..<87: c.tell("translate", chance.happens(80) ? ["text": chance.one(["english", "hebrew", "german"])] : [:])
            case 87..<90: addFile(c, &chance)
            case 90..<91: if let file = c.fileIDs.first { c.tell("removeFile", ["id": file]) }
            case 91..<95:
                let names = ((c.news["lines"] as? [String: Any])?["lines"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
                c.tell("renameSpeaker", ["id": chance.happens(80) ? id : savedID(0), "was": chance.happens(70) && !names.isEmpty ? chance.one(names) : "Them", "name": chance.one(Talk.names + ["Me", " "])])
            case 95: c.tell("search", ["text": chance.one(["renewal", "dana", "", "חידוש"])])
            case 96: c.tell("open", ["id": chance.one([id, savedID(0), savedID(1)])])
            case 97: c.tell("writeNotes", ["id": chance.one([savedID(0), savedID(1), uuid(1)])])
            case 98: c.tell("delete", ["ids": chance.some([savedID(0), savedID(2), uuid(1)], most: 2)])
            default: c.tell("forgetVoice")
            }
        }
        c.tell("stop", ["text": chance.one(["user", "by_itself", "problem"])])
        c.wait(chance.one([0, 1, 8, 30, 120]))
        c.tell("open", ["id": id])
        if chance.happens(50) { c.tell("share", ["id": id]) }
        if chance.happens(30) { c.tell("renameCall", ["id": id, "name": "A new name"]) }
        if chance.happens(20) { c.tell("writeNotes", ["id": id]) }
    }
    c.wait(100)
}

private func addFile(_ c: Case, _ chance: inout Chance) {
    let text = chance.one(Talk.documents + [""]), isPaged = chance.happens(40)
    c.tell("addFile", ["name": chance.one(["Offer.pdf", "Renewal notes.md", "People\nand roles.csv"]), "pages": isPaged ? text.components(separatedBy: "\n\n") : [text], "isPaged": isPaged, "isMarkdown": chance.happens(50)])
}

extension Case {
    var fileIDs: [String] { ((news["live"] as? [String: Any])?["files"] as? [[String: Any]] ?? []).map { $0["id"] as! String } }
    var isLive: Bool { (news["live"] as? [String: Any])?["state"] as? String == "listening" }
}

private func randomReply(_ ask: [String: Any], trouble: Int, speed: Int, isLive: Bool, _ c: inout Chance) -> Said {
    let job = job(ask), after = 1 + c.below(job == "side" || job == "briefing" ? 5 * speed : speed)
    if c.happens(trouble) {
        switch c.below(8) {
        case 0: return Said(after: after, end: ["error": "key"])
        case 1: return Said(after: after, end: ["error": "limit"])
        case 2: return Said(after: after, end: ["error": "Overloaded"])
        case 3: return Said(after: after, end: ["error": "connection error"])
        case 4: return Said(after: after, pieces: ["Well, "], end: ["error": "API Error: 400 something"])
        case 5: return Said()
        case 6: return Said(after: after, end: end("I can't help with that."))
        default: return Said(after: after, end: end("{\"summary\": 5, \"kind\": 1}"))
        }
    }
    let sentence = c.one(Talk.english + Talk.hebrew)
    switch job {
    case "notes":
        var notes: [String: Any] = ["summary": "Dana said: \(sentence)", "decisions": c.some(Talk.english, most: 3), "followUps": c.some(Talk.english + Talk.hebrew, most: 5)]
        if c.happens(80) { notes["memory"] = c.happens(20) ? "One fact\n- and another" as Any : c.some(Talk.english, most: 6) as Any }
        return said((c.happens(20) ? "Here it is: " : "") + json(notes, sorted: true), after: after)
    case "final":
        return said(json(["title": c.happens(70) ? "  The \n\(sentence.prefix(20)) " as Any : NSNull(), "corrections": [["heard": "Blue Harbor", "meant": "Blue Harbour"], ["heard": "nobody said", "meant": "this"]], "summary": sentence,
                          "decisions": c.some(Talk.english + [" "], most: 3), "actionItems": [["task": "Call Dana", "owner": c.one(["Me", "Dana", " "]), "due": NSNull()], ["task": " ", "owner": NSNull(), "due": NSNull()]]], sorted: true), after: after)
    case "names":
        let labels = (ask["prompt"] as! String).matches(of: /\[(\d+)\] ((?:Room v|V)oice \d+): (.*)/).map { (Int($0.1)!, String($0.2), String($0.3)) }
        let found = labels.compactMap { number, label, text -> [String: Any]? in
            for name in ["Dana", "Rafi", "דנה", "רפי"] where text.contains("this is \(name)") || text.contains("My name is \(name)") || text.contains("מדברת \(name)") || text.contains("קוראים לי \(name)") {
                return ["label": label, "name": name, "evidence": [["kind": "introduced", "line": number, "said": name]]]
            }
            return nil
        }
        return said(json(["speakers": found], sorted: true), after: after)
    case "translation": return said(c.happens(10) ? "" : c.one(["A translation of it", "<line>זה תרגום</line>", "\"Quoted\""]), after: c.below(4) + 1)
    case "choice": return said(json(["kind": c.one(["none", "files", "accounts", "web", "web"]), "query": c.one(["renewal date", "Blue Harbor discount", "the renewal date", "dollar rate 2026-12-16", "write to a@b.example", ""])], sorted: true), after: after)
    case "check":
        var topic: [String: Any] = ["summary": "They talk about it. \(sentence)", "query": c.one(["", "Northwind renewal", "the support contract", "Kubernetes migration"]), "why": "It came up", "importance": c.one(["main", "needed", "passing", "huge"]), "cv": c.happens(20), "web": c.one(["", "Northwind Traders", "Blue Harbor"])]
        if c.happens(20) { topic["importance"] = nil }
        return said(json(topic, sorted: true), after: after)
    case "answer":
        let text = c.one(["[skip]", "I would \(sentence)", "- First the renewal\n- Then the launch\n+ The import", "-", "We agreed on March, I think."])
        var pieces: [String] = [], rest = Substring(text)
        while !rest.isEmpty { pieces.append(String(rest.prefix(9))); rest = rest.dropFirst(9) }
        return said(text, after: after, pieces: pieces)
    case "hints": return said(c.one(["- The renewal\n+ The launch", "+ The renewal\n+ The launch", "[done]"]), after: after)
    case "briefing", "accounts", "web", "side", "files": return said(c.happens(20) ? "[nothing]" : (c.some(Talk.facts, most: 4) + (c.happens(50) ? ["WEB: yes"] : [])).joined(separator: "\n"), after: after)
    default: return said("?")
    }
}
