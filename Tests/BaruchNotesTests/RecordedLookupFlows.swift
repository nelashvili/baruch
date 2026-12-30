import BaruchBlood
import Foundation
import Testing
@testable import BaruchNotes

/// What `CallLookups` did, step by step, before its decisions moved to Blood: core/fixtures/lookup-flows.jsonl. And that nothing that was
/// found reaches a request that mustn't have it, on any of these paths.
@MainActor
struct RecordedLookupFlows {
    private struct Line: Codable { var script: LookupScript, came: [[String]] }
    nonisolated private static let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../core/fixtures/lookup-flows.jsonl").standardized

    @Test func flowsAreAsRecorded() async throws {
        if ProcessInfo.processInfo.environment["RECORD_FIXTURES"] != nil {
            await #expect(processExitsWith: .success) { @MainActor in try await RecordedLookupFlows.record() }
        }
        await #expect(processExitsWith: .success) { @MainActor in try await RecordedLookupFlows.check([(.blood, traps: false), (.swift, false), (.broken, false), (.blood, true)]) }
    }

    /// With `traps` the core traps at every event that comes while a request is under way: a choice, a listing, a search or a run of the side
    /// agent. All goes on as if it hadn't, and what was found still reaches only what it may, which `LookupRun` checks for each request.
    private static func check(_ modes: [(kind: CoreFunction.Mode.Kind, traps: Bool)]) async throws {
        let lines = try Data(contentsOf: file).split(separator: UInt8(ascii: "\n")).map { try JSONDecoder().decode(Line.self, from: Data($0)) }
        #expect(lines.count >= 150)
        Recorded.setZone(nil)
        for mode in modes {
            CoreFunction.mode.set(mode.kind)
            let failures = CoreFunction.mode.counts.failures
            await inGroups(lines) { line in
                let run = LookupRun(line.script)
                run.lookups.trapsCore = mode.traps
                for (number, (step, came)) in zip(line.script.steps, line.came).enumerated() {
                    let now = await run.perform(step, expecting: came)
                    if now != came {
                        Issue.record("\(line.script.name), step \(number + 1) in \(mode), \(String(decoding: (try? Recorded.encoded(step)) ?? Data(), as: UTF8.self))\n  was \(came.joined(separator: "\n      "))\n  is  \(now.joined(separator: "\n      "))")
                        break
                    }
                }
                run.lookups.stop()
            }
            let failed = CoreFunction.mode.counts.failures - failures
            #expect(usesBlood && (mode.traps || mode.kind == .broken) ? failed > 1_000 : failed == 0)
        }
    }

    /// Many at once, because each mostly waits.
    private static func inGroups<Item: Sendable>(_ items: [Item], _ work: @escaping @MainActor (Item) async -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            for (number, item) in items.enumerated() {
                if number >= 32 { await group.next() }
                group.addTask { await work(item) }
            }
        }
    }

    private static func record() async throws {
        Recorded.setZone(nil)
        let random = Int(ProcessInfo.processInfo.environment["FLOWS"] ?? "") ?? 120
        var lines: [Int: Line] = [:]
        let known = scripts
        await inGroups(Array(0..<known.count + random)) { number in
            if number < known.count {
                let run = LookupRun(known[number])
                var came: [[String]] = []
                for step in known[number].steps { came.append(await run.perform(step, expecting: nil)) }
                lines[number] = Line(script: known[number], came: came)
                run.lookups.stop()
            } else { lines[number] = await made(UInt64(number - known.count + 1)) }
        }
        var data = Data()
        for (_, line) in lines.sorted(by: { $0.key < $1.key }) { data += try Recorded.encoded(line) + Data("\n".utf8) }
        try data.write(to: file)
    }

    // MARK: Known ones

    typealias Step = LookupScript.Step
    nonisolated static func choose(_ kind: String, _ query: String = "") -> Step { Step(reply: .choice, text: FakeLookups.decide(kind, query)) }
    nonisolated static func about(_ query: String, web: String = "", cv: Bool = false, importance: String = "main", summary: String = "S") -> Step {
        Step(reply: .check, text: #"{"summary":"\#(summary)","query":"\#(query)","why":"w","importance":"\#(importance)","cv":\#(cv),"web":"\#(web)"}"#)
    }
    nonisolated static func fact(_ number: Int, _ word: String = "HERON", _ place: String = "Mail: Offer") -> String { "- Fact \(number) says \(word) [\(place)]" }
    nonisolated static let question = Step(say: "What does a seat cost?"), other = Step(say: "And when does the pilot begin?"), remark = Step(say: "Thanks, that works for me.")
    nonisolated static let talk = Step(say: "The drawings of the house are nearly finished and only the second floor is left.")
    nonisolated static let second = Step(wait: 1), tools = Step(reply: .list)
    nonisolated static func found(_ kind: WaitingLookups.Kind, _ facts: String...) -> Step { Step(reply: kind, text: facts.joined(separator: "\n")) }

    private static let scripts: [LookupScript] = {
        var all: [LookupScript] = []
        func add(_ name: String, words: Int? = nil, interval: Double? = nil, _ steps: Step...) { all.append(.init(name: name, words: words, interval: interval, steps: steps)) }
        let accounts = [question, second, choose("accounts", "price per seat"), tools, found(.accounts, fact(1))]
        func more(_ name: String, words: Int? = nil, interval: Double? = nil, after: [Step] = accounts, _ steps: Step...) { all.append(.init(name: name, words: words, interval: interval, steps: after + steps)) }

        // One lookup.
        more("found in the accounts, then asked for again twice", choose("none"), Step(ask: true), choose("accounts", "the price per seat"), Step(ask: true), choose("accounts", "price per seat"))
        more("the same again by itself", other, second, choose("accounts", "Price per seat?"), remark, Step(ask: true), choose("web", "price per seat"), found(.web, fact(2, "FALCON", "seat.example")))
        more("only what is new", remark, other, Step(say: "Or did we say March?"), second, choose("none"), Step(ask: true), choose("none"))
        add("on the web", question, second, choose("web", "seat price"), found(.web, fact(1, "FALCON", "seat.example")), Step(wait: 60))
        add("nothing to look up", question, second, choose("none"), Step(ask: true), choose("none"))
        add("a choice in another shape", question, second, Step(reply: .choice, text: "I would search the web."), Step(ask: true), Step(reply: .choice, text: #"{"kind":"shell","query":"x"}"#))
        add("a private query", question, second, choose("web", "call 050-1234567"), Step(ask: true), choose("web", "dana@example.com"))
        add("nothing found", question, second, choose("accounts", "the price"), tools, found(.accounts, "[nothing]"), other, second, choose("accounts", "the price"), Step(ask: true), choose("accounts", "the price"), tools, found(.accounts, fact(1)))
        add("the choice takes too long", question, second, Step(wait: 10), Step(ask: true), Step(wait: 10))
        add("the list takes too long", question, second, choose("accounts", "the price"), Step(wait: 10), Step(ask: true), Step(wait: 8), choose("accounts", "the price"), Step(wait: 10))
        add("the search takes too long", question, second, Step(wait: 5), choose("web", "the price"), Step(wait: 20), Step(ask: true), choose("web", "the price"), Step(wait: 30))
        add("just in time", question, second, Step(wait: 9.9), choose("accounts", "the price"), Step(wait: 9.9), tools, Step(wait: 5), found(.accounts, fact(1)), Step(wait: 1))
        add("the choice fails", question, second, Step(fail: .choice), Step(ask: true), Step(fail: .choice, error: .init(.notLoggedIn)))
        add("the list fails", question, second, choose("accounts", "the price"), Step(fail: .list), other, second, choose("accounts", "the price"))
        add("the search fails", question, second, choose("web", "the price"), Step(fail: .web), Step(ask: true), choose("web", "the price"), Step(fail: .web, error: .init(.timedOut)))
        add("lines during a lookup", question, second, choose("web", "a"), other, Step(wait: 5), Step(say: "Where is the plan?"), Step(wait: 19), found(.web, fact(1, "FALCON", "a.example")), second, choose("none"))
        add("a line that waited too long", question, second, choose("web", "a"), other, Step(wait: 20), found(.web, "[nothing]"), second, question, second, choose("none"))
        add("a line while it settles", question, Step(wait: 0.5), other, Step(wait: 0.5), choose("none"), second)
        add("asked for while one runs by itself", question, second, Step(ask: true), Step(late: .choice, text: FakeLookups.decide("web", "x")), choose("accounts", "the price"), Step(ask: true), tools, Step(ask: true), found(.accounts, fact(1)))
        add("asked for while it settles", question, Step(ask: true), second, choose("none"), second)
        add("asked for in the middle of a search", question, second, choose("web", "a"), Step(ask: true), Step(late: .web, text: fact(9, "FALCON", "x.example")), choose("web", "a"), found(.web, fact(1, "FALCON", "a.example")))
        add("asked for with nothing said", Step(ask: true), choose("accounts", "x"), tools, found(.accounts, fact(1), fact(2), fact(3), fact(4)))
        add("late lines", Step(say: "What does a seat cost?", isLate: true), second, question, second, choose("none"))
        all.append(.init(name: "twelve by themselves", steps: (1...13).flatMap { [question, second, choose("web", "thing \($0) x\($0)"), found(.web, "[nothing]")] } + [Step(ask: true), choose("web", "more"), found(.web, fact(1, "FALCON", "a.example"))]))
        all.append(.init(name: "twelve failed choices", steps: (1...13).flatMap { _ in [question, second, Step(reply: .choice, text: "no")] }))
        all.append(.init(name: "the AI keeps failing", steps: (1...5).flatMap { [question, second, choose("web", "thing \($0)"), Step(fail: .web)] } + [Step(ask: true), choose("web", "thing 1"), found(.web, fact(1, "FALCON", "a.example"))]))
        all.append(.init(name: "the accounts keep failing", steps: (1...5).flatMap { [question, second, choose("accounts", "thing \($0)"), tools, Step(fail: .accounts)] }))
        all.append(.init(name: "the choice keeps failing", steps: (1...5).flatMap { _ in [question, second, Step(fail: .choice)] } + [Step(ask: true), Step(fail: .choice)]))

        // Turned off, quiet and over.
        for (name, cut) in [("choice", 2), ("list", 3), ("search", 4)] {
            let before = Array([question, second, choose("accounts", "the price"), tools].prefix(cut))
            for (what, step) in [("the accounts off", Step(allow: [.web])), ("the web off", Step(allow: [.accounts])), ("all off", Step(allow: [])), ("quiet", Step(quiet: true)), ("over", Step(stop: true))] {
                more("\(what) during a \(name)", after: before, step, Step(late: name == "choice" ? .choice : name == "list" ? .list : .accounts, text: name == "choice" ? FakeLookups.decide("web", "x") : fact(1)), choose("accounts", "the price"), tools, found(.accounts, fact(1)), Step(quiet: false), Step(allow: [.accounts, .web]), question, second)
            }
        }
        add("quiet with one asked for", Step(ask: true), Step(quiet: true), question, choose("accounts", "x"), tools, found(.accounts, fact(1)), second, Step(ask: true), choose("none"))
        add("quiet while a line waits", question, second, other, Step(quiet: true), Step(quiet: false), second, remark, question, second, choose("none"))
        add("only the web", Step(allow: [.web]), question, second, choose("accounts", "x"), other, second, choose("web", "y"), found(.web, fact(1, "FALCON", "a.example")))
        add("nothing allowed", Step(allow: []), question, second, Step(ask: true), Step(allow: [.accounts]), question, second, choose("web", "x"))

        // Files.
        let notice = Step(say: "The notice period of that contract worries me."), fromFile = found(.files, fact(1, "BADGER", "1"))
        add("from a file", Step(files: ["contract.txt"]), notice, second, choose("files", "notice period"), fromFile, notice, Step(wait: 19), notice, Step(wait: 1), notice, second, choose("files", "notice period"), Step(files: []), Step(ask: true), choose("files", "notice period"))
        add("another file", Step(files: ["contract.txt"]), notice, second, choose("files", "price"), found(.files, "[nothing]"), Step(files: ["contract.txt", "prices.txt"]), question, second, choose("files", "price"), fromFile, Step(files: ["prices.txt"]), Step(files: []))
        add("a file taken away in the middle", Step(files: ["contract.txt", "prices.txt"]), notice, second, choose("files", "notice"), Step(files: ["prices.txt"]), Step(late: .files, text: fact(1, "BADGER", "1")), question, second, choose("web", "x"), Step(files: []), found(.web, fact(2, "FALCON", "a.example")))
        add("only files", Step(files: ["contract.txt"]), Step(allow: []), notice, second, choose("web", "x"), Step(ask: true), choose("files", "notice"), Step(files: []), question, second)
        add("files on a quiet call", Step(files: ["contract.txt"]), Step(quiet: true), notice, second, Step(ask: true), choose("files", "notice"), fromFile, talk)

        // What the call is about.
        func topic(_ name: String, words: Int? = 5, interval: Double? = 0, _ steps: Step...) { all.append(.init(name: name, words: words, interval: interval, steps: [talk] + steps)) }
        topic("a topic and the web", about("Joe, drawings", web: "Joe Architects"), tools, found(.sideAgent, "WEB: yes", fact(1), fact(2)), found(.aboutWeb, fact(3, "FALCON", "joe.example"), fact(4, "FALCON", "joe.example"), fact(5, "FALCON", "joe.example")), talk, about(""), Step(wait: 60))
        topic("the accounts don't know the name", about("Joe, drawings", web: "Joe Architects"), tools, found(.sideAgent, fact(1)), talk, about("Joe, drawings", web: "Joe Architects"))
        topic("nothing in the accounts", about("Joe, drawings", web: "Joe Architects"), tools, found(.sideAgent, "WEB: yes", "[nothing]"), found(.aboutWeb, fact(1, "FALCON", "joe.example")))
        topic("nothing anywhere", about("Joe, drawings", web: "Joe Architects"), tools, found(.sideAgent, "WEB: yes"), found(.aboutWeb, "[nothing]"), talk, about(""))
        topic("the web fails twice", about("Joe, drawings", web: "Joe Architects"), tools, found(.sideAgent, "WEB: yes", fact(1)), Step(fail: .aboutWeb), talk, about(""), Step(fail: .aboutWeb), talk, about(""))
        topic("the accounts fail twice", about("Joe, drawings", web: "Joe Architects", cv: true), tools, Step(fail: .sideAgent), talk, about(""), Step(fail: .list), talk, about("Joe, drawings", cv: true))
        topic("failed, then more is wanted", about("Joe, drawings", web: "Joe Architects"), Step(fail: .list), talk, about("joe drawings", cv: true), tools, found(.sideAgent, "WEB: yes", fact(1)), found(.aboutWeb, fact(2, "FALCON", "joe.example")), talk, about(""))
        topic("failed checks", Step(fail: .check), talk, Step(reply: .check, text: "no idea"), talk, Step(reply: .check, text: #"{"query":"x"}"#), talk, Step(wait: 25), talk, about("Joe"), tools, found(.sideAgent, fact(1)))
        topic("everything takes too long", about("Joe"), Step(wait: 25), talk, about(""), tools, Step(wait: 75), talk)
        topic("a slow topic", Step(wait: 24), about("Joe", web: "Joe Architects"), Step(wait: 24), tools, Step(wait: 26), found(.sideAgent, "WEB: yes", fact(1)), Step(wait: 1), talk, about(""))
        topic("no time left for the web", about("Joe", web: "Joe Architects"), tools, Step(wait: 74.9), found(.sideAgent, "WEB: yes", fact(1)), Step(wait: 0.1), talk, about(""), found(.aboutWeb, fact(2, "FALCON", "joe.example")))
        topic("three topics", about("one"), tools, found(.sideAgent, fact(1)), talk, about("remark", importance: "passing"), talk, about("two", importance: "needed"), tools, found(.sideAgent, "[nothing]"), talk, about("three", importance: "odd"), tools, found(.sideAgent, fact(3)), talk, about("four"), Step(wait: 30), talk, about("one", web: "One Ltd"), tools, found(.sideAgent, "WEB: yes", fact(1)), found(.aboutWeb, "[nothing]"))
        topic("a fourth topic while one failed", about("one"), tools, found(.sideAgent, fact(1)), talk, about("two"), Step(fail: .list), talk, about("three"), tools, found(.sideAgent, fact(3)), talk, about("four"), tools, found(.sideAgent, fact(4)))
        topic("a remark while one failed", about("one"), Step(fail: .list), talk, about("two", importance: "passing"), tools, found(.sideAgent, fact(1)))
        topic("the web wanted later", about("one"), tools, found(.sideAgent, fact(1)), talk, about("", web: "One Ltd"), tools, found(.sideAgent, "WEB: yes", fact(1), fact(2)), found(.aboutWeb, fact(3, "FALCON", "one.example")), talk, about("", web: "One Ltd", cv: true), tools, found(.sideAgent, "WEB: yes", fact(4)))
        topic("a private name for the web", about("one", web: "spy@example.com"), tools, found(.sideAgent, "WEB: yes", fact(1)))
        topic("the web off in the accounts", about("one", web: "One Ltd"), tools, Step(allow: [.accounts]), tools, found(.sideAgent, "WEB: yes", fact(1)), Step(allow: [.accounts, .web]), talk, about("one", web: "One Ltd"), tools, found(.sideAgent, "WEB: yes", fact(2)), found(.aboutWeb, fact(3, "FALCON", "one.example")))
        topic("the web off while it is searched", about("one", web: "One Ltd"), tools, found(.sideAgent, "WEB: yes", fact(1)), Step(allow: [.accounts]), Step(late: .aboutWeb, text: fact(9, "FALCON", "x.example")), talk, about(""), Step(allow: [.accounts, .web]), talk, about(""), found(.aboutWeb, fact(2, "FALCON", "one.example")))
        topic("the web off during a check", Step(allow: [.accounts]), about("one", web: "One Ltd"), tools, found(.sideAgent, "WEB: yes", fact(1)))
        topic("the web off without a web part", about("one"), tools, Step(allow: [.accounts]), found(.sideAgent, "WEB: yes", fact(1)))
        topic("the accounts off", about("one", web: "One Ltd"), Step(allow: [.web]), talk, talk, Step(allow: [.accounts, .web]), talk, about(""), tools, found(.sideAgent, "WEB: yes", fact(1)), Step(allow: [.web]), Step(allow: [.accounts, .web]), talk, about(""), found(.aboutWeb, fact(2, "FALCON", "one.example")))
        topic("the accounts off during a check", Step(allow: [.web]), Step(late: .check, text: #"{"summary":"S","query":"x"}"#), Step(allow: [.accounts, .web]), talk, about("one"))
        topic("quiet", about("one", web: "One Ltd"), tools, Step(quiet: true), talk, Step(quiet: false), remark, talk, about(""), tools, found(.sideAgent, "WEB: yes", fact(1)), Step(quiet: true), Step(quiet: false), talk, about(""), found(.aboutWeb, "[nothing]"))
        topic("quiet during a check", Step(quiet: true), Step(quiet: false), talk, about("one"))
        topic("over", about("one"), Step(stop: true), Step(late: .list), talk, question, Step(ask: true), second)
        topic("over during a check", Step(stop: true), Step(late: .check, text: #"{"summary":"S","query":"x"}"#))
        topic("as in the apps", words: nil, interval: nil, talk, talk, talk, about("", summary: "They draw"), talk, talk, talk, Step(wait: 29), talk, Step(wait: 1), talk, about("one", summary: "Still"), tools, talk, talk, talk, found(.sideAgent, fact(1)), Step(wait: 30), talk, about(""))
        topic("long talk while it is looked into", about("one"), tools, Step(say: String(repeating: "about the wall ", count: 200)), Step(say: String(repeating: "and the gate ", count: 200)), Step(say: String(repeating: "and the roof ", count: 150)), found(.sideAgent, fact(1)), remark, about(""))
        topic("late lines count", Step(fail: .check), Step(say: "When will the drawings of the house be ready then?", isLate: true), about("one"))
        topic("the same fact on both", about("one"), tools, Step(ask: true), choose("accounts", "x"), found(.sideAgent, fact(1), fact(2)), Step(reply: .list), found(.accounts, fact(1)), Step(ask: true), choose("accounts", "y"), tools, found(.accounts, fact(2)))
        topic("the web for a card that is gone", about("one", web: "One Ltd"), tools, found(.sideAgent, "WEB: yes", fact(1)), Step(ask: true), choose("accounts", "x"), tools, found(.accounts, fact(1)), found(.aboutWeb, fact(2, "FALCON", "one.example")))
        topic("what the briefing says already", about("one"), tools, Step(reply: .sideAgent, text: "- The offer went out, says OTTER [Mail: Offer]\n" + fact(1) + "\n" + fact(1)))
        topic("a lookup after a topic", about("one"), tools, found(.sideAgent, fact(1)), question, second, about(""), choose("accounts", "price"), tools, found(.accounts, fact(2)), talk, about("two"), tools)
        all.append(.init(name: "topics that keep failing", words: 5, interval: 0, steps: (1...4).flatMap { [talk, about("topic \($0)"), tools, Step(fail: .sideAgent)] }))
        all.append(.init(name: "checks that keep failing", words: 5, interval: 0, steps: (1...5).flatMap { _ in [talk, Step(fail: .check)] }))
        return all
    }()

    // MARK: Made-up ones

    /// Goes by what is waiting for an answer, so it is made while it runs.
    private static func made(_ seed: UInt64) async -> Line {
        var random = Recorded.Seeded(state: seed &* 7919), script = LookupScript(name: "random \(seed)", words: random.pick([5, 5, nil]), interval: random.pick([0, 10, nil]), steps: [])
        let run = LookupRun(script)
        var came: [[String]] = []
        if random.hits(2) { script.steps.append(Step(files: ["contract.txt"])) } else { script.steps.append(remark) }
        came.append(await run.perform(script.steps[0], expecting: nil))
        for _ in 0..<Int.random(in: 10...30, using: &random) {
            let step = next(run, &random)
            script.steps.append(step)
            came.append(await run.perform(step, expecting: nil))
        }
        run.lookups.stop()
        return Line(script: script, came: came)
    }

    private static func next(_ run: LookupRun, _ random: inout Recorded.Seeded) -> Step {
        if !run.open.isEmpty, random.hits(2) {
            let kind = random.pick(run.open.map(\.kind))
            if random.hits(8) { return Step(fail: kind, error: random.pick([RecordedError(.timedOut), RecordedError(.failed("Overloaded", .overloaded)), RecordedError(.failed("Odd", .other)), RecordedError(.notLoggedIn)])) }
            return reply(kind, &random)
        }
        switch Int.random(in: 0..<100, using: &random) {
        case ..<45:
            var line = random.pick([question, other, remark, talk, talk, Step(say: "The notice period of that contract worries me."), Step(say: "Scaffolding costs more, says the price list."), Step(say: "Let me check that."), Step(say: String(repeating: "so the wall and the gate ", count: 30))])
            if random.hits(12) { line.isLate = true }
            return line
        case ..<72: return Step(wait: random.pick([1, 1, 1, 1, 0.5, 3, 5, 9, 12, 20, 26, 31, 80]))
        case ..<80: return Step(ask: true)
        case ..<87: return Step(allow: random.pick([[.accounts, .web], [.accounts, .web], [.accounts], [.web], []]))
        case ..<91: return Step(files: random.pick([[], ["contract.txt"], ["prices.txt"], ["contract.txt", "prices.txt"]]))
        case ..<95: return Step(quiet: random.hits(3))
        case ..<99:
            let kind = random.pick([WaitingLookups.Kind.choice, .check, .list, .accounts, .web, .sideAgent, .aboutWeb, .files])
            var step = reply(kind, &random)
            (step.reply, step.late) = (nil, kind)
            return step
        default: return Step(stop: true)
        }
    }

    private static func reply(_ kind: WaitingLookups.Kind, _ random: inout Recorded.Seeded) -> Step {
        func facts(_ word: String, _ places: [String]) -> String {
            if random.hits(6) { return "[nothing]" }
            return (0..<Int.random(in: 1...5, using: &random)).map { _ in fact(Int.random(in: 1...6, using: &random), word, random.pick(places)) }.joined(separator: "\n")
        }
        switch kind {
        case .choice: return choose(random.pick(["none", "files", "accounts", "accounts", "web", "web"]), random.pick(["price per seat", "the price per seat", "start of the pilot", "notice period", "scaffolding", "call 050-1234567"]))
        case .check:
            return about(random.pick(["", "Joe, drawings", "the drawings, Joe", "Dana, renewal", "Leeds pilot", "daily", "CV"]), web: random.pick(["", "", "Joe Architects", "Northwind"]), cv: random.hits(5),
                         importance: random.pick(["main", "main", "needed", "passing", ""]), summary: "Summary \(Int.random(in: 1...9, using: &random))")
        case .list, .answer, .other: return Step(reply: kind)
        case .files: return Step(reply: kind, text: facts("BADGER", ["1", "2", "7"]))
        case .accounts: return Step(reply: kind, text: facts("HERON", ["Mail: Offer", "Mail: Offer", "Slack: sales"]))
        case .sideAgent: return Step(reply: kind, text: (random.hits(3) ? "" : "WEB: yes\n") + facts("HERON", ["Mail: Offer", "Mail: Offer", "Slack: sales"]))
        case .web, .aboutWeb: return Step(reply: kind, text: facts("FALCON", ["a.example", "b.example"]))
        }
    }
}
