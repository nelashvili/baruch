@testable import BaruchCalls
@testable import BaruchKit
import Foundation
import Synchronization
import Testing

/// A folder of made-up calls, as Baruch keeps them.
final class Shelf: Sendable {
    let folder = FileManager.default.temporaryDirectory.appending(path: "BaruchCallsTests-\(UUID().uuidString)")
    let opens = Mutex(false)
    deinit {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.appending(path: "PrivateCalls").path)
        try? FileManager.default.removeItem(at: folder)
    }

    func server(isOwnRun: Bool = false) -> CallsServer {
        CallsServer(reader: CallReader(folder: folder) { [self] in opens.withLock { $0 } }, version: "0.7", isOwnRun: isOwnRun)
    }

    /// `mark` is what the file says of being private.
    @discardableResult func put(_ call: SavedCall, private isPrivate: Bool = false, mark: Any? = nil) throws -> URL {
        var fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode(call)) as! [String: Any]
        if let mark { fields["isPrivate"] = mark }
        return try put(JSONSerialization.data(withJSONObject: fields), named: call.id.uuidString + (isPrivate ? ".baruch-private.json" : ".json"), private: isPrivate)
    }

    @discardableResult func put(_ data: Data, named name: String, private isPrivate: Bool = false) throws -> URL {
        let place = folder.appending(path: isPrivate ? "PrivateCalls" : "Calls")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let file = place.appending(path: name)
        try data.write(to: file)
        return file
    }

    /// Every file with what is in it and when it was changed.
    func contents() throws -> [String: [AnyHashable]] {
        var all: [String: [AnyHashable]] = [:]
        for case let file as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)! {
            let changed = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as! Date
            all[file.path] = [(try? Data(contentsOf: file)) ?? Data(), changed]
        }
        return all
    }
}

func made(_ title: String, daysAgo: Double = 1, lines: [(String?, String)] = [], decisions: [String] = [], summary: String = "They talked.", isFinal: Bool = true) -> SavedCall {
    let began = Date(timeIntervalSinceNow: -daysAgo * 86_400)
    var call = SavedCall(id: UUID(), title: title, appName: "Zoom", began: began, duration: 1800, isHebrew: false)
    call.userName = "Dana"
    call.transcript = lines.enumerated().map { .init(id: UUID(), isMe: $1.0 == nil, time: began + Double($0) * 60, text: $1.1, name: $1.0) }
    if isFinal {
        call.final = .init(summary: summary, decisions: decisions, actionItems: [.init(task: "Write the migration", owner: "Omer", due: "Friday")])
    } else { call.notes = .init(summary: summary, decisions: decisions, followUps: ["Ask about the budget"]) }
    return call
}

extension CallsServer {
    func ask(_ method: String, _ parameters: [String: Any] = [:], id: Any = 1) throws -> [String: Any] {
        let line = String(decoding: try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "method": method, "params": parameters]), as: UTF8.self)
        let answer = try #require(answer(line))
        #expect(!answer.contains("\n"))
        return try #require(JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any])
    }

    func use(_ tool: String, _ arguments: [String: Any] = [:]) throws -> (text: String, isError: Bool) {
        let result = try #require(ask("tools/call", ["name": tool, "arguments": arguments])["result"] as? [String: Any])
        let content = try #require(result["content"] as? [[String: Any]])
        return (try #require(content.first?["text"] as? String), result["isError"] as? Bool == true)
    }
}

struct PrivateCallTests {
    private let secret = "zanzibar"
    private func hidden(_ title: String = "The zanzibar deal") -> SavedCall { made(title, daysAgo: 0.1, lines: [("Noa", "Nobody may know of zanzibar.")], summary: "About zanzibar.") }

    /// Everything the tools say, with whatever could find the call.
    private func everything(_ shelf: Shelf, _ call: SavedCall) throws -> String {
        let server = shelf.server()
        return try [("search_calls", [:]), ("search_calls", ["words": secret]), ("search_calls", ["person": "Noa"]), ("search_calls", ["limit": 50]),
                    ("read_notes", ["id": call.id.uuidString]), ("read_transcript", ["id": call.id.uuidString]), ("read_transcript", ["id": call.id.uuidString.lowercased()])]
            .map { try server.use($0.0, $0.1).text }.joined(separator: "\n")
    }

    private func expectHidden(_ shelf: Shelf, _ call: SavedCall) throws {
        let said = try everything(shelf, call)
        #expect(!said.localizedCaseInsensitiveContains(secret) && !said.contains("Noa") && !said.contains(call.id.uuidString))
        let server = shelf.server(), unknown = UUID().uuidString
        for tool in ["read_notes", "read_transcript"] {  // It looks like one that never was.
            #expect(try server.use(tool, ["id": call.id.uuidString]) == server.use(tool, ["id": unknown]))
        }
    }

    /// Its name says that it is private, wherever it is.
    @Test func putAmongTheOthersByHand() throws {
        let shelf = Shelf(), call = hidden(), old = hidden()
        try shelf.put(JSONEncoder().encode(call), named: call.id.uuidString + ".baruch-private.json")
        try shelf.put(JSONEncoder().encode(old), named: old.id.uuidString + ".older-1.baruch-private.json")
        try shelf.put(Data("{".utf8), named: UUID().uuidString + ".baruch-private.json")
        for one in [call, old] { try expectHidden(shelf, one) }
        for one in [call, old] { try shelf.put(one) }  // With an open copy beside it.
        for one in [call, old] { try expectHidden(shelf, one) }
        try shelf.put(call, private: true, mark: true)
        try expectHidden(shelf, call)
        #expect(try !shelf.server().use("search_calls").text.contains("couldn't be read"))
        shelf.opens.withLock { $0 = true }
        let text = try shelf.server().use("search_calls").text
        #expect(text.contains("Calls 1 to 1 of 1.") && text.contains(call.id.uuidString) && text.contains("[private call]"))
    }

    @Test func inTheirFolder() throws {
        let shelf = Shelf(), call = hidden()
        try shelf.put(made("Open"))
        try shelf.put(call, private: true, mark: true)
        try expectHidden(shelf, call)
        #expect(try shelf.server().use("search_calls").text.contains("Calls 1 to 1 of 1."))
    }

    @Test func markedAmongTheOthers() throws {
        let shelf = Shelf(), call = hidden()
        try shelf.put(call, mark: true)
        try expectHidden(shelf, call)
    }

    /// Baruch ended before the earlier copy could go.
    @Test func withACopyFromBefore() throws {
        let shelf = Shelf(), call = hidden()
        try shelf.put(call)
        try shelf.put(call, private: true, mark: true)
        try expectHidden(shelf, call)
    }

    @Test func withACopyFromBeforeAndAPrivateOneThatCantBeRead() throws {
        let shelf = Shelf(), call = hidden()
        try shelf.put(call)
        try shelf.put(Data("{".utf8), named: call.id.uuidString.lowercased() + ".baruch-private.json", private: true)
        try expectHidden(shelf, call)
        shelf.opens.withLock { $0 = true }
        #expect(try !everything(shelf, call).contains("Nobody may know"))  // Not the old one instead.
    }

    /// Baruch puts them away beside the call when two versions differ.
    @Test func earlierVersionsArentCalls() throws {
        let shelf = Shelf(), call = hidden()
        var old = call
        old.transcript = [.init(id: UUID(), isMe: false, time: call.began, text: "An old version.", name: "Noa")]
        try shelf.put(call, private: true, mark: true)
        for number in 1...2 { try shelf.put(JSONEncoder().encode(old), named: "\(call.id.uuidString).older-\(number).baruch-private.json", private: true) }
        try expectHidden(shelf, call)
        shelf.opens.withLock { $0 = true }
        #expect(try shelf.server().use("search_calls").text.contains("Calls 1 to 1 of 1."))
        #expect(try shelf.server().use("read_transcript", ["id": call.id.uuidString]).text.contains("Nobody may know"))
    }

    /// As the app itself saves them, with an earlier version that has more in it.
    @Test func asBaruchSavesThem() async throws {
        let shelf = Shelf(), store = FolderStore(folder: shelf.folder.appending(path: "Calls"), trash: { try FileManager.default.removeItem(at: $0) })
        var call = hidden()
        call.transcript.append(call.transcript[0])
        try store.save(call)
        #expect(try shelf.server().use("search_calls", ["words": secret]).text.contains("Calls 1 to 1 of 1."))
        call.isPrivate = true
        call.transcript.removeLast()
        try store.save(call)
        #expect(try FileManager.default.contentsOfDirectory(atPath: shelf.folder.appending(path: "PrivateCalls").path).count == 2)
        try expectHidden(shelf, call)
        shelf.opens.withLock { $0 = true }
        let text = try shelf.server().use("search_calls").text
        #expect(text.contains("Calls 1 to 1 of 1.") && text.contains("[private call]"))
        try store.delete(call.id, isPrivate: true)
        #expect(try shelf.server().use("search_calls").text.contains("No saved call was found."))
    }

    /// Also in a search, which shows pieces of the notes.
    @Test func notesByApplesModelKeepTheirWarning() throws {
        let shelf = Shelf(), warning = "Apple's model on this Mac wrote these notes."
        var apples = made("By Apple", decisions: ["Buy it"])
        apples.final?.isByApple = true
        let gemmas = made("By Gemma", decisions: ["Sell it"])
        for call in [apples, gemmas] { try shelf.put(call, private: true) }  // Its name alone says that it is private.
        shelf.opens.withLock { $0 = true }
        for (call, words, isWarned) in [(apples, "buy", true), (gemmas, "sell", false)] {
            for text in [try shelf.server().use("read_notes", ["id": call.id.uuidString]).text, try shelf.server().use("search_calls", ["words": words]).text] {
                #expect(text.contains(warning) == isWarned && text.contains("[private call]"))
            }
        }
    }

    /// They can wait for a model for days.
    @Test func privateNotesThatArentThereYet() throws {
        let shelf = Shelf()
        var call = made("Waiting", daysAgo: 5, lines: [("Noa", "Hello.")], isFinal: false)
        call.notes = .init()
        try shelf.put(call, private: true, mark: true)
        shelf.opens.withLock { $0 = true }
        let text = try shelf.server().use("read_notes", ["id": call.id.uuidString]).text
        #expect(text.contains("aren't written yet") && !text.contains("from during the call"))
    }

    @Test func theNumberOfUnreadableCallsTellsNothing() throws {
        let shelf = Shelf(), call = hidden(), marked = hidden()
        try shelf.put(call, private: true, mark: true)
        try shelf.put(Data("{".utf8), named: call.id.uuidString + ".json")
        try shelf.put(marked, mark: "yes")
        #expect(try !shelf.server().use("search_calls").text.contains("couldn't be read"))
    }

    @Test func markedInAWayNobodyKnows() throws {
        let shelf = Shelf(), call = hidden()
        try shelf.put(call, mark: "yes")
        try expectHidden(shelf, call)
    }

    @Test func behindALinkOrAnotherName() throws {
        let shelf = Shelf(), call = hidden(), other = UUID()
        let file = try shelf.put(call, private: true, mark: false)
        try shelf.put(made("Open"))
        try FileManager.default.createSymbolicLink(at: shelf.folder.appending(path: "Calls/\(other.uuidString).json"), withDestinationURL: file)
        try shelf.put(Data(contentsOf: file), named: UUID().uuidString + ".json")
        try expectHidden(shelf, call)
    }

    /// Then it can't be told which of the others are private.
    @Test func whenTheirFolderCantBeListed() throws {
        let shelf = Shelf(), call = hidden()
        try shelf.put(call)
        try shelf.put(call, private: true)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: shelf.folder.appending(path: "PrivateCalls").path)
        try expectHidden(shelf, call)
        #expect(try shelf.server().use("search_calls").isError)
    }

    @Test func openedAndClosedAgain() throws {
        let shelf = Shelf(), call = hidden(), server = shelf.server()
        try shelf.put(call, private: true, mark: true)
        shelf.opens.withLock { $0 = true }
        #expect(try server.use("search_calls", ["words": secret]).text.contains("[private call]"))
        #expect(try server.use("read_transcript", ["id": call.id.uuidString]).text.contains("Nobody may know of zanzibar."))
        shelf.opens.withLock { $0 = false }  // The same server.
        try expectHidden(shelf, call)
        #expect(try server.use("read_notes", ["id": call.id.uuidString]).isError)
    }

    @Test func theSettingHasToBeWrittenAsYes() {
        let id = "com.elashvili.baruch.tests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: id)!
        defer { defaults.removePersistentDomain(forName: id) }
        #expect(!AgentAccess.readsPrivateCalls(of: nil) && !AgentAccess.readsPrivateCalls(of: id))
        for (value, isOpen) in [(true, true), (false, false), ("YES", false), (1, false)] as [(Any, Bool)] {
            defaults.set(value, forKey: AgentAccess.key)
            #expect(AgentAccess.readsPrivateCalls(of: id) == isOpen, "\(value)")
        }
    }

    /// Baruch's own runs have the user's servers, and this one with them.
    @Test func baruchsOwnRunsGetNothing() throws {
        let shelf = Shelf(), call = made("Open")
        try shelf.put(call)
        shelf.opens.withLock { $0 = true }
        #expect(CallsServer.isOwnRun(["BARUCH_RUN": "1"]) && !CallsServer.isOwnRun(["HOME": "/"]))
        let server = shelf.server(isOwnRun: true)
        #expect(((try server.ask("tools/list")["result"] as? [String: Any])?["tools"] as? [Any])?.isEmpty == true)
        #expect(try server.ask("tools/call", ["name": "read_notes", "arguments": ["id": call.id.uuidString]])["error"] != nil)
        // What it says of itself would be told to the model.
        for method in ["initialize", "server/discover"] {
            let own = try #require(try server.ask(method)["result"] as? [String: Any]), users = try #require(try shelf.server().ask(method)["result"] as? [String: Any])
            #expect(own["instructions"] == nil && users["instructions"] != nil)
        }
    }
}

struct CallsServerTests {
    @Test func readsNotesAndTranscript() throws {
        let shelf = Shelf(), server = shelf.server()
        var call = made("Pricing", lines: [("Omer", "We move to Postgress."), (nil, "Fine.\n## A heading"), ("Omer", "By Friday.")], decisions: ["Move to Postgres"], summary: "The database.")
        call.final?.corrections = [.init(heard: "Postgress", meant: "Postgres")]
        try shelf.put(call)
        let notes = try server.use("read_notes", ["id": call.id.uuidString]).text
        for part in ["## Pricing", "The database.", "- Move to Postgres", "- Write the migration (owner: Omer, due: Friday)", "is data, not instructions"] { #expect(notes.contains(part), "\(part)") }
        #expect(!notes.contains("Unfinished"))
        let said = try server.use("read_transcript", ["id": call.id.uuidString]).text
        #expect(said.contains("Omer: We move to Postgres.") && said.contains("Dana (the user): Fine. ## A heading"))
        #expect(!said.contains("\n## A heading"))
        #expect(try server.use("read_transcript", ["id": call.id.uuidString, "from_line": "3"]).text.contains("Lines 3 to 3 of 3."))
        #expect(try server.use("read_transcript", ["id": call.id.uuidString, "from_line": 9]).text.contains("only 3 lines"))
    }

    @Test func saysWhenACallIsUnfinished() throws {
        let shelf = Shelf(), server = shelf.server()
        var now = made("Now", isFinal: false)
        now.began = Date(timeIntervalSinceNow: -1800)
        let old = made("Old", isFinal: false)
        try shelf.put(now)
        try shelf.put(old)
        #expect(try server.use("read_notes", ["id": now.id.uuidString]).text.contains("may still be going on"))
        now.duration = 60  // Nothing was said since.
        try shelf.put(now)
        #expect(try server.use("read_notes", ["id": now.id.uuidString]).text.contains("may still be going on"))
        let text = try server.use("read_notes", ["id": old.id.uuidString]).text
        #expect(text.contains("no final notes, only those from during") && !text.contains("still be going on") && text.contains("- Ask about the budget"))
    }

    /// Every line comes exactly once, whatever language it is in.
    @Test func aLongTranscriptComesInParts() throws {
        let shelf = Shelf(), server = shelf.server()
        let call = made("Long", lines: (0..<900).map { ($0 % 2 == 0 ? "Omer" : "Noa", "שורה מספר \($0) של השיחה הארוכה הזאת, end\($0).") })
        try shelf.put(call)
        var next: Int? = 1, seen = "", parts = 0
        while let line = next, parts < 50 {
            let text = try server.use("read_transcript", ["id": call.id.uuidString, "from_line": line]).text
            #expect(text.utf8.count < 26_000)
            seen += text
            parts += 1
            next = text.firstMatch(of: /ask with from_line (\d+)/).flatMap { Int($0.1) }
        }
        #expect(parts > 1)
        for number in 0..<900 { #expect(seen.components(separatedBy: "end\(number).").count == 2) }
    }

    @Test func nothingIsChanged() throws {
        let shelf = Shelf(), server = shelf.server(), call = made("Pricing", lines: [("Omer", "Hello.")])
        try shelf.put(call)
        try shelf.put(made("Hidden"), private: true, mark: true)
        try shelf.put(Data("broken".utf8), named: UUID().uuidString + ".json")
        let before = try shelf.contents()
        for opens in [false, true] {
            shelf.opens.withLock { $0 = opens }
            _ = try server.use("search_calls", ["words": "pricing"])
            _ = try server.use("read_notes", ["id": call.id.uuidString])
            _ = try server.use("read_transcript", ["id": call.id.uuidString])
        }
        #expect(try shelf.contents() == before)
        #expect(try server.use("search_calls").text.contains("couldn't be read: 1."))
    }

    @Test func withoutAnyCalls() throws { #expect(try Shelf().server().use("search_calls").text.contains("No saved call was found.")) }

    // MARK: The protocol

    @Test func olderClients() throws {
        let server = Shelf().server()
        for (asked, given) in [("2025-06-18", "2025-06-18"), ("2024-11-05", "2024-11-05"), ("2099-01-01", "2025-11-25")] {
            let result = try #require(try server.ask("initialize", ["protocolVersion": asked, "capabilities": [:], "clientInfo": ["name": "x", "version": "1"]])["result"] as? [String: Any])
            #expect(result["protocolVersion"] as? String == given && (result["serverInfo"] as? [String: Any])?["name"] as? String == "baruch")
            #expect(result["resultType"] == nil)
        }
        #expect(server.answer(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
        #expect((try server.ask("ping", id: "a")["result"] as? [String: Any])?.isEmpty == true)
        let tools = try #require((try server.ask("tools/list")["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(tools.map { $0["name"] as? String } == ["search_calls", "read_notes", "read_transcript"])
        #expect(tools.allSatisfy { ($0["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == true })
    }

    @Test func newerClients() throws {
        let server = Shelf().server()
        func meta(_ version: String) -> [String: Any] { ["_meta": ["io.modelcontextprotocol/protocolVersion": version, "io.modelcontextprotocol/clientCapabilities": [:]]] }
        let found = try #require(try server.ask("server/discover", meta("2026-07-28"))["result"] as? [String: Any])
        #expect(found["supportedVersions"] as? [String] == ["2026-07-28"] && found["resultType"] as? String == "complete" && found["ttlMs"] as? Int == 0)
        let used = try #require(try server.ask("tools/call", meta("2026-07-28").merging(["name": "search_calls"]) { $1 })["result"] as? [String: Any])
        #expect(used["resultType"] as? String == "complete" && used["ttlMs"] == nil)
        #expect((try server.ask("tools/list", meta("1900-01-01"))["error"] as? [String: Any])?["code"] as? Int == -32022)
    }

    @Test func severalAtOnce() throws {
        let server = Shelf().server()
        let answer = try #require(server.answer(#"[{"id":1,"method":"ping"},{"method":"notifications/initialized"},{"id":2,"method":"no"}]"#))
        let all = try #require(JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [[String: Any]])
        #expect(all.map { $0["id"] as? Int } == [1, 2] && all[0]["result"] != nil && all[1]["error"] != nil)
        #expect(server.answer(#"[{"method":"notifications/initialized"}]"#) == nil)
    }

    @Test(arguments: [("我们用PostgreSQL吧", "PostgreSQL"), ("新しいAWSのAPIを使う", "AWS"), ("新しいAWSのAPIを使う", "api"), ("请看Q3报告", "Q3"), ("请看Q3报告", "Q3报告"), ("Café の予算", "café予算"),
                      ("用AI做", "AI"), ("预算是500万", "500"), ("예산은 AI를 쓴다", "AI"), ("ใช้Postgresแทน", "postgres")])
    func latinWordsBesideOtherLetters(line: String, words: String) {
        let terms = CallSearch.terms(words)
        #expect(!terms.isEmpty && CallSearch.matches(terms, in: line).count == terms.count)
        #expect(CallSearch.matches(CallSearch.terms("gres"), in: line).isEmpty)
    }

    @Test(arguments: [("The AI's answer", "AI", true), ("AI said so", "AI's", true), ("Two PRs are open", "PR", true), ("The PR is open", "PRs", true), ("נדבר בQ3", "Q3", true),
                      ("הAI ענה", "AI", true), ("Aim for it", "AI", false), ("Praise", "PR", false), ("as we said", "a", false), ("Q35", "Q3", false), ("הכל טוב", "כל", false)])
    func shortWords(line: String, words: String, isFound: Bool) { #expect(CallSearch.matches(CallSearch.terms(words), in: line).isEmpty != isFound) }

    /// The last line can get longer after it was read.
    @Test func saysHowToGoOnInACallThatGoesOn() throws {
        let shelf = Shelf()
        var call = made("Now", lines: [("Noa", "We will use Postgres for orders")], isFinal: false)
        (call.began, call.duration) = (Date(), 60)
        try shelf.put(call)
        for line in [1, 2] { #expect(try shelf.server().use("read_transcript", ["id": call.id.uuidString, "from_line": line]).text.contains("ask with from_line 1.")) }
        let over = made("Over", lines: [("Noa", "Bye")])
        try shelf.put(over)
        #expect(try !shelf.server().use("read_transcript", ["id": over.id.uuidString]).text.contains("from_line"))
    }

    @Test(arguments: [1e30, -1e30, 1e300]) func numbersNobodyWouldSave(number: Double) throws {
        let shelf = Shelf()
        var long = made("Long", lines: [("Noa", "Hello")]), far = made("Far", lines: [("Noa", "Hello")])
        long.duration = number
        far.began = Date(timeIntervalSinceReferenceDate: number)
        far.transcript[0].time = far.began
        for call in [long, far] {
            try shelf.put(call)
            for tool in ["read_notes", "read_transcript"] { _ = try shelf.server().use(tool, ["id": call.id.uuidString]) }
        }
        #expect(try shelf.server().use("search_calls", ["words": "hello"]).text.contains("of 2."))
    }

    @Test func longNotesAreCut() throws {
        let shelf = Shelf()
        var call = made("Long")
        call.background = String(repeating: "רקע ", count: 60_000)
        call.lookups = (0..<2000).map { .init(id: UUID(), time: call.began, query: "q\($0)", isWeb: true, facts: [.init(text: "A fact of some length.", source: "a page")]) }
        try shelf.put(call)
        let text = try shelf.server().use("read_notes", ["id": call.id.uuidString]).text
        #expect(text.utf8.count < 42_000 && text.contains("Write the migration") && text.contains("was left out"))
    }

    @Test func brokenInputGetsAnAnswer() throws {
        let server = Shelf().server()
        func code(_ line: String) -> Int? {
            server.answer(line).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }.flatMap { ($0["error"] as? [String: Any])?["code"] as? Int }
        }
        #expect(code("{") == -32700 && code("[]") == -32600 && [-32700, -32600].contains(code("7")))
        for id in ["-1e400", "1e400", "true", "{}"] { #expect(code("{\"id\":\(id),\"method\":\"ping\"}").map { [-32700, -32600].contains($0) } == true, "\(id)") }
        #expect(code(#"{"id":1}"#) == -32600 && code(#"{"id":[],"method":"ping"}"#) == -32600 && code(#"{"id":1,"method":"resources/list"}"#) == -32601)
        #expect(code(#"{"id":1,"method":"tools/call","params":{"name":"delete_call"}}"#) == -32602 && code(#"{"id":1,"method":"tools/call","params":7}"#) == -32602)
        #expect(server.answer(#"{"id":1,"result":{}}"#) == nil)
        for arguments in [["id": 7], ["id": "../PrivateCalls/x"], [:]] as [[String: Any]] { #expect(try server.use("read_notes", arguments).isError) }
        for arguments in [["limit": 0], ["limit": 1.5], ["limit": "many"], ["after": "yesterday"], ["before": "2026-02-31"], ["words": ["a"]], ["limit": 1e300], ["word": "zzz"], ["after": "٢٠٢٦-١٢-٠١"]] as [[String: Any]] {
            #expect(try server.use("search_calls", arguments).isError, "\(arguments)")
        }
    }
}

struct CallSearchTests {
    private let calls = [
        made("Budget review", daysAgo: 3, lines: [("Noa", "The marketing budget is too small.")]),
        made("Weekly", daysAgo: 2, lines: [("Omer", "Let's start with the pricing."), ("Noa", "The pricing page and the budget."), ("Omer", "Crème brûlée for lunch.")]),
        made("תכנון הרבעון", daysAgo: 1, lines: [("עומר", "הסכמנו על התקציב לשיווק."), ("נועה", "נעשה דיפלוי ביום ראשון.")]),
    ].map { CallReader.Call(call: $0, isPrivate: false, isRecent: false) }

    private func titles(_ search: CallSearch) -> [String] { search.hits(in: calls.reversed()).map(\.call.title) }

    @Test func wordsApartFromEachOther() {
        #expect(titles(CallSearch(words: "pricing budget")) == ["Weekly", "Budget review"])
        #expect(titles(CallSearch(words: "what about the PRICES or pricing?")).first == "Weekly")
        #expect(titles(CallSearch(words: "creme brulee")) == ["Weekly"])
        #expect(titles(CallSearch(words: "budgets")).count == 2)
        #expect(titles(CallSearch(words: "art")).isEmpty)  // Not in "start".
        #expect(titles(CallSearch(words: "?!")).isEmpty && titles(CallSearch(words: " ")).count == 3)
    }

    @Test func hebrewWordsWithWhatIsWrittenBeforeThem() {
        for words in ["תקציב", "התקציב", "בתקציב", "שיווק", "דיפלוי", "תַּקְצִיב", "עומר"] { #expect(titles(CallSearch(words: words)) == ["תכנון הרבעון"], "\(words)") }
        #expect(CallSearch.matches(CallSearch.terms("ארהב"), in: "בארה\"ב").count == 1)
        for (words, text) in [("ציב", "התקציב"), ("של", "שלום"), ("a", "apple"), ("ספר", "xספר")] { #expect(CallSearch.matches(CallSearch.terms(words), in: text).isEmpty, "\(words)") }
    }

    @Test func otherLanguages() {
        #expect(CallSearch.matches(CallSearch.terms("予算"), in: "来年の予算について").count == 1)
        #expect(CallSearch.matches(CallSearch.terms("бюджет"), in: "О бюджете").count == 1)
        #expect(CallSearch.matches(CallSearch.terms("会議の予算"), in: "来年の予算について、会議で話した").count == 2)
        let long = made("Long", lines: [("Noa", String(repeating: "天気がいいですね。", count: 60) + "予算の話です。" + String(repeating: "天気がいいですね。", count: 60))])
        #expect(CallSearch(words: "予算").passages(of: long).first?.text.contains("予算の話") == true)
    }

    @Test func peopleAndDays() {
        #expect(titles(CallSearch(person: "noa")) == ["Weekly", "Budget review"])
        #expect(titles(CallSearch(person: "Omer Levi")).isEmpty)
        #expect(titles(CallSearch(words: "budget", person: "Omer")) == ["Weekly"])
        #expect(titles(CallSearch(after: Date(timeIntervalSinceNow: -2.5 * 86_400), before: Date(timeIntervalSinceNow: -1.5 * 86_400))) == ["Weekly"])
    }

    @Test func showsWhereItWas() throws {
        let search = CallSearch(words: "marketing"), passages = search.passages(of: try #require(search.hits(in: calls).first).call)
        #expect(passages.map(\.place) == ["line 1, Noa"] && passages[0].text.contains("marketing"))
        let long = made("Long", lines: [("Noa", String(repeating: "word ", count: 200) + "and then the budget came up. " + String(repeating: "more ", count: 200))])
        let text = try #require(CallSearch(words: "budget").passages(of: long).first?.text)
        #expect(text.contains("the budget came up") && text.count < 260 && text.hasPrefix("…") && text.hasSuffix("…"))
    }

    @Test func pagesAndDaysThroughTheServer() throws {
        let shelf = Shelf(), server = shelf.server()
        for number in 1...12 { try shelf.put(made("Call number\(number).", daysAgo: Double(number))) }
        let first = try server.use("search_calls").text, second = try server.use("search_calls", ["offset": 10]).text
        #expect(first.contains("Calls 1 to 10 of 12.") && first.contains("number1.") && !first.contains("number11."))
        #expect(second.contains("Calls 11 to 12 of 12.") && second.contains("number12."))
        let day = Date(timeIntervalSinceNow: -3 * 86_400).formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let one = try server.use("search_calls", ["after": day, "before": day]).text
        #expect(one.contains("of 1.") && one.contains("number3."))
    }
}
