import Foundation

/// In time.c, which is only there once the program runs.
private let runUntil = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "recorder_run_until"), to: (@convention(c) (Int) -> Void).self)
@_silgen_name("baruch_perform") private func perform(_ json: UnsafePointer<CChar>)
@_silgen_name("baruch_reply") private func reply(_ id: Int32, _ json: UnsafePointer<CChar>)

/// What the made-up AI says to one request: pieces of text, each half a second after the last, and then all of it or an error.
struct Said {
    var after = 1
    var pieces: [String] = []
    /// Nil never ends it.
    var end: [String: Any]?
}

/// One call from its script: everything that goes in, and what comes out of it. Things happen at half seconds only. News is looked at 0.4 seconds
/// later, when what comes ten times a second at most has settled.
final class Case {
    nonisolated(unsafe) static var current: Case!
    let name: String, folder: URL
    var log: [[Any]] = []
    /// Half seconds since the start.
    private(set) var time = 0
    /// Decides what the AI says to a request.
    var ai: (Case, _ ask: [String: Any]) -> Said = { _, _ in Said(end: ["error": "limit"]) }
    private(set) var news: [String: Any] = [:]
    private var changed: Set<String> = [], shown: [String: [String: Any]] = [:]
    /// Instructions and schemas, which come again and again. The log has their places here.
    private var texts: [String] = []
    private var coming: [(at: Int, ask: Int, body: [String: Any])] = []
    private var files: [String: String] = [:]
    var isWaiting: Bool { !coming.isEmpty }
    /// One thing at a time. What comes in the same instant is done in an order that only Swift's tasks know.
    var isApart = false
    private var busy = -1

    init(_ name: String, files start: [String: String] = [:]) {
        self.name = name
        folder = FileManager.default.temporaryDirectory.appending(path: "baruch-record-\(getpid())")
        try? FileManager.default.removeItem(at: folder)
        try! FileManager.default.createDirectory(at: folder.appending(path: "calls"), withIntermediateDirectories: true)
        for (file, text) in start { try! Data(text.utf8).write(to: folder.appending(path: file)) }
        files = start
    }

    var millisecond: Int { 1_000_000 + time * 500 }

    func tell(_ kind: String, _ values: [String: Any] = [:]) {
        while isApart && busy == time { wait() }
        busy = time
        var command = values
        command["kind"] = kind
        log.append([time, "perform", command])
        if kind == "setUp" { command["folder"] = folder.path }
        text(command).withCString(perform)
    }

    /// Half seconds go by.
    func wait(_ steps: Int = 1) {
        for _ in 0..<steps {
            runUntil(millisecond + 400)
            look()
            runUntil(millisecond + 499)
            time += 1
            runUntil(millisecond)
            var now = coming.filter { $0.at <= time }
            coming.removeAll { $0.at <= time }
            if isApart, now.count > 1 {
                coming = now.dropFirst() + coming
                now = [now[0]]
            }
            if !now.isEmpty { busy = time }
            for one in now {
                log.append([time, "reply", one.ask, one.body])
                text(one.body).withCString { reply(Int32(one.ask), $0) }
            }
        }
    }

    private func look() {
        // Only the fields that changed, null for one that is gone.
        for kind in changed.sorted() {
            let new = news[kind] as! [String: Any], old = shown[kind] ?? [:]
            var difference: [String: Any] = [:]
            for key in Set(new.keys).union(old.keys) where new[key].map(text) != old[key].map(text) { difference[key] = new[key] ?? NSNull() }
            if !difference.isEmpty { log.append([time, kind, difference]) }
            shown[kind] = new
        }
        changed = []
        var found: [String: String] = [:]
        for file in ["my-voice.json"] + ((try? FileManager.default.contentsOfDirectory(atPath: folder.path + "/calls")) ?? []).sorted().map({ "calls/" + $0 }) {
            if let data = try? Data(contentsOf: folder.appending(path: file)) { found[file] = String(decoding: data, as: UTF8.self) }
        }
        for (file, content) in found.sorted(by: { $0.key < $1.key }) where files[file] != content {
            log.append([time, "file", file, (try? JSONSerialization.jsonObject(with: Data(content.utf8))) ?? content])
        }
        for file in files.keys.sorted() where found[file] == nil { log.append([time, "file", file]) }
        files = found
    }

    /// From the bridge.
    func came(_ kind: String, _ id: Int, _ body: String) {
        let json = try! JSONSerialization.jsonObject(with: Data(body.utf8)) as! [String: Any]
        switch kind {
        case "live", "lines", "calls", "report":
            news[kind] = json
            changed.insert(kind)
        case "ask":
            var asked = json
            asked["instructions"] = textID(json["instructions"] as! String)
            asked["schema"] = (json["schema"] as? String).map(textID)
            // They are gone once the run is over.
            let paths = (json["prompt"] as! String).split(separator: "\n").filter { $0.hasPrefix("Transcript: /") }.map { String($0.dropFirst("Transcript: ".count)) }
            if !paths.isEmpty { asked["transcripts"] = paths.map { (try? String(contentsOfFile: $0, encoding: .utf8)) ?? "?" } }
            log.append([time, kind, id, asked])
            let said = ai(self, json)
            for (i, piece) in said.pieces.enumerated() { coming.append((time + said.after + i, id, ["text": piece])) }
            if let end = said.end { coming.append((time + said.after + said.pieces.count, id, end)) }
        case "cancel":
            log.append([time, kind, id])
            coming.removeAll { $0.ask == id }
        default: log.append([time, kind, json])
        }
    }

    private func textID(_ text: String) -> Int {
        if let i = texts.firstIndex(of: text) { return i }
        texts.append(text)
        return texts.count - 1
    }

    func text(_ value: Any) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]), as: UTF8.self)
    }

    /// Without what is another each time: the name of the folder, and the ids that the bridge makes up.
    func line(files start: [String: String]) -> String {
        var ids: [Substring: String] = [:]
        return text(["name": name, "zone": TimeZone.current.identifier, "files": start, "texts": texts, "log": log]).replacing(folder.path, with: "/folder")
            .replacing(/Transcript: [^ ]*?\/BaruchEarlierCalls\/[^\/]*\//, with: "Transcript: /earlier/")
            .replacing(/[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}/) { match in
                if match.output.dropFirst(8).hasPrefix("-0000-4") { return String(match.output) }
                if ids[match.output] == nil { ids[match.output] = "00000000-0000-4000-A000-" + String(format: "%012d", ids.count + 1) }
                return ids[match.output]!
            }
    }
}

@_cdecl("bridge_send") public func bridgeSend(_ kind: UnsafePointer<CChar>, _ id: Int32, _ body: UnsafePointer<CChar>) {
    Case.current.came(String(cString: kind), Int(id), String(cString: body))
}
