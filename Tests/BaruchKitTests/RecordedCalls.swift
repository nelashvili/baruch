@testable import BaruchNotes
import Foundation
import Synchronization
import Testing
@testable import BaruchKit

/// Saved calls: reading every older version of the file, writing, new names, search and the texts for sharing, in
/// core/fixtures/saved-calls.jsonl. All of the calls are made up.
@MainActor
struct RecordedCalls {
    @Test func recordedCallsStillHold() async {
        await #expect(processExitsWith: .success) { @MainActor in try await RecordedCalls.all().check("saved-calls.jsonl", atLeast: 180, ported: ["fileName", "readable", "renameInText", "rename", "match", "markdown", "plainText", "html", "withoutLinks", "email", "words", "earlierCall", "described"]) }
    }

    struct Zoned: Codable {
        var call: SavedCall
        var zone: String? = nil
    }
    struct Name: Codable {
        var title: String, began: Date
        var zone: String? = nil
    }
    struct Rename: Codable { var call: SavedCall, was, name: String }
    struct Renamed: Encodable {
        var isRenamed: Bool
        var call: SavedCall?
    }
    struct Parts: Codable { var was, name: String, names: [String] }
    struct Part: Encodable { var was, name: String }
    struct Query: Codable { var call: SavedCall, query: String }
    struct Title: Codable { var app: String, participants: [String], microphoneOnly: Bool }
    struct Mail: Codable { var title, text: String }
    struct Earlier: Encodable { var title: String, began: Date, people: [String], summary: String, decisions, openItems: [String], transcript: String }
    struct Described: Codable {
        var call: SavedCall
        var path: String? = nil, zone: String? = nil
    }
    struct Found: Codable {
        var kind: LookupKind
        var state = "found", isAboutCall = false
    }
    struct Setup: Encodable { var language: NotesLanguage, background, userName: String, participants: [String], microphoneOnly: Bool }

    /// One thing done to the library. `save` has a call, and the others the number of one.
    struct Step: Codable {
        var what: String
        var call: SavedCall? = nil, ids: [Int]? = nil, was: String? = nil, name: String? = nil
        /// The store can't do it.
        var fails: Bool? = nil
    }
    struct Library: Codable { var stored: [SavedCall], steps: [Step] }
    struct Listed: Encodable {
        /// In the order they are listed, and what is in the store, by number.
        var titles: [String], stored: [Int]
        var problem: String?
        var isRenamed: Bool?
        var kept: [Int]?
        var why: String?
    }
    struct Loaded: Encodable {
        var titles: [String]
        var problem: String?
    }

    static func all() -> Recorded {
        var recorded = Recorded()
        // Nil when it can't be read.
        recorded.on("read", files) { try? JSONDecoder().decode(SavedCall.self, from: Data($0.utf8)) }
        recorded.on("write", [small, full, hebrew, room]) { call in
            // Its keys come in any order. This is the one thing that is sorted here and not in the app.
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return String(decoding: try encoder.encode(call), as: UTF8.self)
        }
        recorded.on("folder", folders) { try await load($0) }
        recorded.on("library", libraries) { await play($0) }

        recorded.on("title", [[], ["Maya"], ["דנה"], ["Maya", "Tom"], ["Maya", "Tom", "דנה"]].flatMap { people in [false, true].map { Title(app: "Zoom", participants: people, microphoneOnly: $0) } }) {
            SavedCall.title(app: $0.app, participants: $0.participants, microphoneOnly: $0.microphoneOnly)
        }
        recorded.on("fileName", ["Checkout review", "a/b:c\nd\r\ne\u{2028}f\\g", "", String(repeating: "👩🏽‍💻", count: 90), "שיחה", "..", "a\0b"].map { Name(title: $0, began: day) }
            + ["America/Los_Angeles", "Pacific/Kiritimati", "UTC"].map { Name(title: "Late", began: day + 11 * 3600, zone: $0) } + [Name(title: "Old", began: Date(timeIntervalSinceReferenceDate: -70_000_000_000))]) {
            Recorded.setZone($0.zone)
            return SavedCall.fileName($0.title, $0.began)
        }
        recorded.on("readable", readable) { $0.readable }
        recorded.on("renameInText", parts) { given in Renaming.inText(given.was, to: given.name, of: given.names).map { Part(was: $0.was, name: $0.name) } }
        recorded.on("rename", renames) { given in
            var call = given.call
            let isRenamed = call.rename(given.was, to: given.name)
            return Renamed(isRenamed: isRenamed, call: isRenamed ? call : nil)
        }
        recorded.on("match", queries.map { Query(call: full, query: $0) } + [Query(call: small, query: "beta"), Query(call: hebrew, query: "שלום"), Query(call: hebrew, query: "החלטה"), Query(call: accents, query: "cafe"), Query(call: accents, query: "STRASSE"), Query(call: accents, query: "istanbul")]) { $0.call.match($0.query) }
        recorded.on("setup", [small, full, hebrew, room, oldHebrew]) { call in
            let setup = call.notesConfiguration
            return Setup(language: setup.language, background: setup.background, userName: setup.userName, participants: setup.participants, microphoneOnly: setup.microphoneOnly)
        }
        recorded.on("linesForNotes", [full, room]) { $0.linesForNotes }

        recorded.on("markdown", shared.map { Zoned(call: $0) } + zones) { Recorded.setZone($0.zone); return $0.call.markdown }
        recorded.on("plainText", shared.map { Zoned(call: $0) } + zones) { Recorded.setZone($0.zone); return $0.call.plainText }
        recorded.on("html", [small, full, hebrew, oldHebrew, bare, markup]) { $0.html }
        recorded.on("withoutLinks", ["[a](b)", "![a][1] [[b]] [c]: d", "<b>&amp;</b>", "- [ ] task", "[[[", "]((", "] (", "", "]\u{301}(", "]\n("]) { SavedCall.withoutLinks($0) }
        recorded.on("email", [("Plan", "One\ntwo\n"), ("a&cc=x@y.example", "?body=1&to=2%0A+ \r\n"), ("שיחה", "é 👍 e\u{301}"), ("", "")].map { Mail(title: $0.0, text: $0.1) }) { SavedCall.email($0.title, $0.text)?.absoluteString }
        recorded.on("words", RecordedCalls.languages) { language in
            [["locale", language.locale.identifier]] + Mirror(reflecting: CallWords(language)).children.map { [$0.label!, $0.value as! String] }
        }

        recorded.on("final", [#"{"title":"Plan","summary":"All agreed.","decisions":["Ship it"],"actionItems":[{"task":"Send","owner":"Maya","due":"Friday"},{"task":"Call"}],"corrections":[{"heard":"fern way","meant":"Fernway"}]}"#, #"{"summary":"","decisions":[],"actionItems":[]}"#]) {
            SavedCall.Final(try JSONDecoder().decode(CallSummary.self, from: Data($0.utf8)))
        }
        recorded.on("lookup", LookupKind.allCases.map { Found(kind: $0) } + [Found(kind: .accounts, isAboutCall: true)] + ["looking", "nothing", "failed"].map { Found(kind: .web, state: $0) }) { given in
            var lookup = Lookup(isRequested: true)
            (lookup.kind, lookup.query, lookup.isAboutCall, lookup.facts) = (given.kind, "notice period", given.isAboutCall, [.init(text: "60 days", source: "offer.pdf, page 2")])
            lookup.state = switch given.state { case "looking": .looking; case "nothing": .nothing; case "failed": .failed(.timedOut); default: .found }
            // The id and time are its own, of when it was made.
            return SavedCall.Lookup(lookup).map { found in
                #expect(found.id == lookup.id && found.time == lookup.askedAt)
                return SavedCall.Lookup(id: Recorded.id(1), time: day, query: found.query, isWeb: found.isWeb, facts: found.facts, isFile: found.isFile, isAboutCall: found.isAboutCall)
            }
        }
        recorded.on("earlierCall", [small, full, hebrew, room, bare]) { call in
            EarlierCall(call).map { Earlier(title: $0.title, began: $0.began, people: $0.people, summary: $0.summary, decisions: $0.decisions, openItems: $0.openItems, transcript: $0.transcript?() ?? "") }
        }
        recorded.on("described", [small, full, hebrew, long].map { Described(call: $0) } + [Described(call: small, path: "/tmp/1.txt", zone: "America/New_York"), Described(call: small, zone: "UTC")]) {
            Recorded.setZone($0.zone)
            return EarlierCall($0.call)?.described(at: $0.path)
        }
        return recorded
    }

    // MARK: The store and the library

    private static func load(_ files: [String: String]) async throws -> Loaded {
        let folder = FileManager.default.temporaryDirectory.appending(path: "baruch-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, text) in files { try Data(text.utf8).write(to: folder.appending(path: name)) }
        // In no order: the library sorts them.
        let loaded = await FolderStore(folder: folder, trash: { _ in }).load()
        return Loaded(titles: loaded.calls.map(\.title).sorted(), problem: loaded.problem?.replacingOccurrences(of: folder.path, with: "FOLDER"))
    }

    private final class MemoryStore: CallStore {
        struct Full: LocalizedError { var errorDescription: String? { "The disk is full." } }
        let calls: Mutex<[SavedCall]>, fails = Mutex(false)
        init(_ calls: [SavedCall]) { self.calls = Mutex(calls) }
        private func check() throws { if fails.withLock({ $0 }) { throw Full() } }
        func load() async -> (calls: [SavedCall], problem: String?) { (calls.withLock { $0 }, fails.withLock { $0 } ? "Some couldn't be read." : nil) }
        func read(_ id: SavedCall.ID) throws -> SavedCall? { calls.withLock { $0.first { $0.id == id } } }
        func save(_ call: SavedCall) throws {
            try check()
            calls.withLock { calls in calls.removeAll { $0.id == call.id }; calls.append(call) }
        }
        func delete(_ id: SavedCall.ID, isPrivate: Bool) throws {
            try check()
            calls.withLock { $0.removeAll { $0.id == id } }
        }
    }

    private static func play(_ given: Library) async -> [Listed] {
        let store = MemoryStore(given.stored), library = CallLibrary(store: store, findAssistant: { throw ClaudeError.notInstalled })
        var all: [Listed] = []
        for step in given.steps {
            store.fails.withLock { $0 = step.fails == true }
            let ids = (step.ids ?? []).map(Recorded.id)
            var listed = Listed(titles: [], stored: [])
            switch step.what {
            case "load": await library.load()
            case "save": library.save(step.call!)
            case "delete":
                let result = library.delete(Set(ids))
                (listed.kept, listed.why) = (result.kept.map(Recorded.number).sorted(), result.why)
            case "rename": library.rename(ids[0], to: step.name!)
            default: listed.isRenamed = library.renameSpeaker(ids[0], step.was!, to: step.name!)
            }
            (listed.titles, listed.problem) = (library.calls.map(\.title), library.problem)
            listed.stored = store.calls.withLock { $0.map { Recorded.number($0.id) }.sorted() }
            all.append(listed)
        }
        return all
    }

    // MARK: Calls

    nonisolated private static let day = Date(timeIntervalSince1970: 1_797_411_907)  // 2026-12-16, 11:05:07 in Jerusalem
    private static let languages: [NotesLanguage] = [.english, .hebrew, .german, .french, .spanish, .russian, .portuguese, .japanese, .korean, .chinese, .simplifiedChinese, .italian]

    /// Each line some seconds after the last.
    nonisolated private static func lines(_ lines: [(isMe: Bool, name: String?, text: String, after: Double)], translations: [Int: String] = [:]) -> [SavedCall.Line] {
        var time = day
        return lines.enumerated().map { number, line in
            time += line.after
            return .init(id: Recorded.id(100 + number), isMe: line.isMe, time: time, text: line.text, name: line.name, translation: translations[number])
        }
    }

    nonisolated private static let small = SavedCall(id: Recorded.id(1), title: "Zoom call", appName: "Zoom", began: day, duration: 600, isHebrew: false,
                                         transcript: lines([(false, nil, "Is the beta done?", 2), (true, nil, "Yes, with 340 users.", 3)]), notes: .init(summary: "Talking about the beta.", decisions: ["Keep going"], followUps: ["Who signs off?"]))

    nonisolated private static let full = SavedCall(
        id: Recorded.id(2), title: "Call with Maya and Tom", appName: "Google Chrome", began: day, duration: 5_430, isHebrew: false, language: .english, userName: "Noa", participants: ["Maya", "Tom"], background: "The renewal of Fernway, see https://fernway.example/plan",
        transcript: lines([(false, "Maya", "Hello, is the fern way plan ready?", 1), (false, "Maya", "We need it by Friday.", 4), (true, nil, "Yes. <b>Almost</b> [done](https://x.example).", 5), (false, "Speaker 3 · Board Room", "Maya's team waits.", 20), (false, nil, "Bye.", 3)]),
        notes: .init(summary: "Maya asks.", decisions: ["Wait"], followUps: ["When?"]),
        final: .init(summary: "Maya and Speaker 3 want the plan.\n\nTom listens & waits.", decisions: ["Maya sends it on Friday"], actionItems: [.init(task: "Send the plan", owner: "Me", due: "Friday"), .init(task: "Tell Maya", owner: "Maya"), .init(task: "Rest")], corrections: [.init(heard: "fern way", meant: "Fernway")]),
        lookups: [.init(id: Recorded.id(50), time: day + 60, query: "Fernway notice period", isWeb: false, facts: [.init(text: "60 days", source: "offer.pdf, page 2")], isFile: true), .init(id: Recorded.id(51), time: day + 90, query: "Fernway", isWeb: true, facts: [.init(text: "Rents vans", source: "fernway.example"), .init(text: "Founded in Haifa", source: "news.example")])],
        files: ["offer.pdf", "Rollout plan.md"])

    nonisolated private static let hebrew = SavedCall(
        id: Recorded.id(3), title: "שיחה על החוזה", appName: "Zoom", began: day + 86_400 * 20, duration: 89, isHebrew: true, language: .hebrew, userName: "נועה", participants: ["דנה לוי"],
        transcript: lines([(false, "דנה לוי", "שלום לכולם.", 1), (true, nil, "שלום, דנה.", 2), (true, nil, "Let's go.", 2)], translations: [2: "בואו נתחיל."]),
        final: .init(summary: "דיברו על החוזה.", decisions: ["החלטה: 60 יום"], actionItems: [.init(task: "לשלוח ללקוח", owner: "אני", due: "יום שישי")], corrections: nil))

    private static let room = SavedCall(
        id: Recorded.id(4), title: "Conversation", appName: "Microphone", began: day, duration: 30, isHebrew: false, language: .german, userName: "Noa",
        transcript: lines([(true, nil, "Guten Tag.", 1), (false, "Someone", "Hallo.", 1), (false, "Speaker 2", "Wir beginnen.", 1), (true, "Dana", "Gut.", 1)]), microphoneOnly: true)

    private static let oldHebrew: SavedCall = {
        var call = hebrew
        (call.language, call.final, call.participants) = (nil, nil, [])
        call.notes = .init(summary: "סיכום ביניים.", decisions: ["להמשיך"], followUps: [])
        return call
    }()
    nonisolated private static let bare = SavedCall(id: Recorded.id(5), title: "Zoom call", appName: "Zoom", began: day, duration: 0, isHebrew: false, final: .init(summary: "", decisions: [], actionItems: []))
    private static let markup = SavedCall(id: Recorded.id(6), title: "<Plan> & \"more\"", appName: "Zoom", began: day, duration: 60, isHebrew: false, notes: .init(summary: "- one\n- two\nthen <b>\n- three\n\n* four", decisions: ["- nested & <i>"], followUps: []))
    private static let accents = SavedCall(id: Recorded.id(7), title: "Talk", appName: "Zoom", began: day, duration: 60, isHebrew: false, notes: .init(summary: "They met at the Cafe\u{301}, on Hauptstraße, near İstanbul.", decisions: [], followUps: []))
    private static let long: SavedCall = {
        var call = full
        call.final = .init(summary: String(repeating: "Long summary. ", count: 120), decisions: (1...60).map { "Decision \($0)" }, actionItems: (1...60).map { .init(task: "Task \($0)") })
        (call.transcript, call.lookups) = ([], nil)
        return call
    }()

    nonisolated private static func changed(_ call: SavedCall, _ change: (inout SavedCall) -> Void) -> SavedCall {
        var call = call
        change(&call)
        return call
    }

    private static let shared: [SavedCall] = [small, full, hebrew, room, oldHebrew, bare, markup] + languages.map { language in changed(small) { $0.language = language; $0.participants = ["Maya"] } }
        + [59, 89, 90, 91, 150, 151, 3_569, 3_570, 3_599, 3_600, 90_000].map { seconds in changed(bare) { $0.duration = seconds } }
    private static let zones: [Zoned] = ["America/Los_Angeles", "Pacific/Kiritimati", "UTC"].flatMap { zone in [Zoned(call: changed(small) { $0.began += 11 * 3600 }, zone: zone), Zoned(call: changed(hebrew) { $0.began += 11 * 3600 }, zone: zone)] }

    private static let readable: [SavedCall] = {
        func call(_ all: [(isMe: Bool, name: String?, text: String, after: Double)], translations: [Int: String] = [:], fixes: [SavedCall.Fix]? = nil) -> SavedCall {
            changed(bare) { $0.transcript = lines(all, translations: translations); $0.final?.corrections = fixes }
        }
        let run = [11.9, 12, 0, -5].map { (isMe: false, name: String?.none, text: "Words.", after: $0) }
        return [
            bare, full, call([(false, nil, "First.", 1)] + run), call([(false, nil, String(repeating: "x", count: 349), 1), (false, nil, "joined", 1), (false, nil, "new", 1)]), call([(false, nil, String(repeating: "x", count: 350), 1), (false, nil, "new", 1)]),
            call([(true, nil, "a", 1), (true, "Dana", "b", 1), (true, "Dana", "c", 1), (false, "Dana", "d", 1), (false, "Tom", "e", 1)]), call([(false, nil, "Hello.", 1), (false, nil, "Hallo.", 1), (false, nil, "Tschüss.", 1), (false, nil, "Bye.", 1)], translations: [1: "Hello.", 2: "Bye."]),
            call([(false, nil, "The fern way and Fern Way's plan", 1), (false, nil, "fern", 1), (false, nil, "way", 1)], fixes: [.init(heard: "fern way", meant: "Fernway"), .init(heard: "Fernway", meant: "Fernway Ltd")]),
        ]
    }()

    // MARK: New names

    private static let parts: [Parts] = [
        ("Speaker 2", "Dana", ["Speaker 2", "Tom"]), ("Them", "Dana", ["Tom"]), ("Someone", "Dana", ["Someone"]), ("Speaker 3 · Board Room", "Dana", ["Speaker 3 · Board Room"]), ("Speaker 3 · Board Room", "Dana", ["Speaker 3 · Board Room", "Speaker 3"]), ("Speaker 3 · Board Room", "Dana", ["Speaker 3 · Board Room", "Speaker 3 · Lounge"]), ("Board Room", "Dana", []), ("", "Dana", []), (" · Room", "Dana", []),
    ].map { Parts(was: $0.0, name: $0.1, names: $0.2) }

    private static let renames: [Rename] = [
        Rename(call: full, was: "Maya", name: "Maya Cohen"), Rename(call: full, was: "Speaker 3 · Board Room", name: "Dana"), Rename(call: full, was: "Them", name: "Rafi"), Rename(call: full, was: "Tom", name: "Rafi"), Rename(call: full, was: "maya", name: "Rafi"),
        Rename(call: hebrew, was: "דנה לוי", name: "רותם"), Rename(call: room, was: "Someone", name: "Rafi"), Rename(call: room, was: "Dana", name: "Rafi"), Rename(call: room, was: "Them", name: "Rafi"), Rename(call: small, was: "Them", name: "Zoom"),
        // A title that the user or the notes gave changes too.
        Rename(call: changed(full) { $0.title = "Maya's plan" }, was: "Maya", name: "Dana"),
    ]

    private static let queries = ["", "maya and tom", "chrome", "Maya, Tom", "want the plan", "WAITS", "friday", "Send the plan · Me", "rest", "Fernway plan", "fern way", "notice", "vans", "offer", "fernway.example", "https://fernway", "when?", "asks", "nowhere", "\n", "Hello, is the Fernway plan ready? We need", "60 days", "board room"]

    // MARK: Files

    /// As each version wrote them: in any order, with "/" as "\/", and without what came later.
    private static let files: [String] = {
        let id = "\"id\":\"00000000-0000-0000-0000-000000000001\"", line = #"{"text":"Is it 1\/2 done?","time":787100000.5,"isMe":false,"id":"00000000-0000-0000-0000-000000000101"}"#
        func call(_ more: String = "", line: String = line, final: String? = nil, began: String = "787100000.25") -> String {
            #"{"participants":["Maya"],"isHebrew":false,"background":"About it","notes":{"followUps":["Who?"],"summary":"The beta.","decisions":[]},"transcript":[\#(line)],"title":"Call with Maya",\#(id),"userName":"Noa","appName":"Zoom","began":\#(began),"duration":61.5"#
                + (final.map { #","final":\#($0)"# } ?? "") + more + "}"
        }
        let final = #"{"summary":"Done.","decisions":["Ship"],"actionItems":[{"task":"Send","owner":"Maya","due":"Friday"},{"task":"Rest"}]"#
        let lookup = #"{"id":"00000000-0000-0000-0000-000000000201","time":787100060,"query":"notice","isWeb":false,"facts":[{"text":"60 days","source":"Gmail: Renewal"}]"#
        let versions = [
            call(), call(final: final + "}"), call(final: final + #","corrections":[{"heard":"beater","meant":"beta"}]}"#), call(line: line.replacing("\"isMe\"", with: #""name":"Maya","isMe""#)), call(line: line.replacing("\"isMe\":false", with: #""name":"Dana","isMe":true"#)),
            call(#","microphoneOnly":true"#), call(#","language":"english""#), call(#","lookups":[\#(lookup)}]"#), call(#","files":["offer.pdf"],"lookups":[\#(lookup),"isFile":true}]"#), call(#","lookups":[\#(lookup),"isAboutCall":true}]"#), call(line: line.replacing("\"isMe\"", with: #""translation":"האם זה מוכן?","isMe""#)),
        ]
        let inEach = languages.map { call(#","language":"\#($0.rawValue)""#) }
        let odd = [
            call(#","language":null,"files":null,"lookups":null,"microphoneOnly":null"#), call(#","later":{"a":[1]}"#), call(#","files":[],"lookups":[]"#), call(began: "787100000"), call(began: "7.871e8"), call(began: "-1"), call(#","title":"Second""#), " \n" + call() + "\n",
            // Without one of the first fields, or with one that is wrong, the whole call can't be read.
            call(#","language":"klingon""#), call(#","files":"offer.pdf""#), call().replacing("\"userName\":\"Noa\",", with: ""), call().replacing("\"background\":\"About it\",", with: ""), call().replacing("\"participants\":[\"Maya\"],", with: ""), call().replacing("\"followUps\":[\"Who?\"],", with: ""), call().replacing(id + ",", with: ""), call().replacing("000001\"", with: "00000x\""),
            call(began: "\"2026-12-16\""), call(line: line + ","), call(line: "{}"), String(call().dropLast()), "", "{}", "[]", "null", "{ not a call",
        ]
        return versions + inEach + odd
    }()

    private static let folders: [[String: String]] = {
        let good = files[0], other = files[1].replacing("Call with Maya", with: "Another")
        return [[:], ["1.json": good, "2.json": other], ["1.json": good, "2.json": "{ not a call", "readme.txt": "notes"], ["1.json": "", "2.json": "{}", "3.json": good], ["1.JSON": good, "2.json.bak": good, ".3.json": good]]
    }()

    private static let libraries: [Library] = {
        func call(_ number: Int, _ title: String, at seconds: Double) -> SavedCall { changed(small) { ($0.id, $0.title, $0.began) = (Recorded.id(number), title, day + seconds) } }
        let one = call(1, "One", at: 1), two = call(2, "Two", at: 2), three = call(3, "Three", at: 3), named = changed(full) { $0.id = Recorded.id(4) }
        return [
            Library(stored: [one, three, two], steps: [Step(what: "load"), Step(what: "save", call: call(5, "Between", at: 2.5)), Step(what: "save", call: call(6, "Same time", at: 2)), Step(what: "save", call: call(7, "Oldest", at: 0)), Step(what: "save", call: call(8, "Newest", at: 9)), Step(what: "load")]),
            // Saved again it stays where it is, also with another time.
            Library(stored: [one, two], steps: [Step(what: "load"), Step(what: "save", call: call(1, "One again", at: 50)), Step(what: "load")]), Library(stored: [one, two], steps: [Step(what: "save", call: call(1, "Begun meanwhile", at: 1)), Step(what: "load")]),
            Library(stored: [one, two, three], steps: [Step(what: "load"), Step(what: "delete", ids: [1, 3]), Step(what: "delete", ids: [2], fails: true), Step(what: "delete", ids: [9]), Step(what: "delete", ids: [2])]),
            Library(stored: [one], steps: [Step(what: "load", fails: true), Step(what: "save", call: two, fails: true), Step(what: "rename", ids: [1], name: "One"), Step(what: "rename", ids: [1], name: "Renamed"), Step(what: "rename", ids: [9], name: "Nobody")]),
            Library(stored: [named], steps: [Step(what: "load"), Step(what: "renameSpeaker", ids: [4], was: "Maya", name: "Dana"), Step(what: "renameSpeaker", ids: [4], was: "Maya", name: "Dana"), Step(what: "renameSpeaker", ids: [9], was: "Dana", name: "Maya")]),
        ]
    }()
}
