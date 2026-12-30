import Foundation
import Testing
@testable import BaruchNotes

/// A made-up call for `CallLookups`, one step after the other, with the time and the AI in the test's hands.
struct LookupScript: Codable {
    struct Step: Codable, Equatable {
        /// Someone says something. `isLate`: too late for a lookup of its own.
        var say: String?, isLate: Bool?
        /// So much time goes by, in seconds. What isn't answered in its time fails.
        var wait: Double?
        /// The last open request of this kind gets this text, or the last one that was called off gets it all the same.
        var reply: WaitingLookups.Kind?, late: WaitingLookups.Kind?, text: String?
        /// Or it fails.
        var fail: WaitingLookups.Kind?, error: RecordedError?
        var allow: [LookupKind]?
        /// Which files there are from now on.
        var files: [String]?
        var quiet: Bool?
        var ask: Bool?
        var stop: Bool?
    }
    var name: String
    /// How many new words, and how many seconds, until the next check of what the call is about. Nil for as in the apps.
    var words: Int?, interval: Double?
    var steps: [Step]
}

/// Runs a script on `CallLookups` and says after each step what is new: requests, what was called off, what is on screen.
@MainActor
final class LookupRun {
    /// A word that is only in what one place had.
    enum Secret: String, CaseIterable { case briefing = "OTTER", accounts = "HERON", file = "BADGER", web = "FALCON" }

    static let contract = "The notice period of the contract is sixty days, says BADGER.\nEither side may end the contract in writing."
    static let prices = "The price list of the scaffolding says BADGER twice.\nScaffolding costs nine hundred a week."
    private static let texts = ["contract.txt": contract, "prices.txt": prices]
    private static let files = texts.mapValues { $0 }.reduce(into: [String: CallFile]()) { $0[$1.key] = try! CallFile(name: $1.key, text: $1.value) }

    let time = TestClock(), ai = WaitingLookups(), lookups: CallLookups
    private var lines: [TranscriptLine] = [], traces: [String] = []
    private var seen = 0, cancelled: Set<Int> = [], state = ""
    private let questions = QuestionFinder()

    init(_ script: LookupScript) {
        lookups = CallLookups(assistant: PausingAssistant(ai), allowed: [.accounts, .web], questions: questions)
        lookups.clock = time.clock
        if let words = script.words { lookups.matterWords = words }
        if let interval = script.interval { lookups.matterInterval = interval }
        lookups.conversation = { [weak self] in
            self.map { .init(language: .english, background: "", userName: "Noa", briefing: "- The offer went out, says OTTER [Mail: Offer]", participants: ["Dana Levi"], recent: $0.lines.suffix(8), microphoneOnly: false) }
        }
        lookups.trace = { [weak self] in self?.traces.append(Self.words($0)) }
    }

    var open: [WaitingLookups.Asked] { ai.asked().filter(\.isOpen) }
    func hasOpen(_ kind: WaitingLookups.Kind) -> Bool { open.contains { $0.kind == kind } }

    /// Does the step, and gives what came of it once that is as expected, or else once nothing more comes.
    func perform(_ step: LookupScript.Step, expecting expected: [String]?) async -> [String] {
        if let text = step.say {
            let line = TranscriptLine(id: Recorded.id(lines.count + 1), speaker: lines.count % 3 == 2 ? .me : .them, time: Date(timeIntervalSinceReferenceDate: 800_000_000 + Double(lines.count)), text: text)
            lines.append(line)
            lookups.heard(line, language: .english, userName: "Noa", isLate: step.isLate ?? false)
        }
        if let wait = step.wait { await pass(.seconds(wait)) }
        if let kind = step.reply { open.last { $0.kind == kind }?.reply(step.text ?? "") }
        if let kind = step.fail { open.last { $0.kind == kind }?.fail(step.error?.real ?? .failed("Overloaded", .overloaded)) }
        if let kind = step.late { ai.asked(kind).last { $0.wasCancelled }?.reply(step.text ?? "") }
        if let allow = step.allow { lookups.allowed = Set(allow) }
        if let names = step.files { lookups.files = CallFiles(files: names.compactMap { Self.files[$0] }) }
        if let quiet = step.quiet { lookups.isQuiet = quiet }
        if step.ask == true { lookups.lookUpNow() }
        if step.stop == true { lookups.stop() }
        return await settled(expecting: expected)
    }

    /// Stops at everything that is due in between, as time would.
    private func pass(_ wait: Duration) async {
        let end = time.now + wait
        while true {
            await settle()
            let due = (open.map { began[$0.number, default: time.now] + $0.timeout } + [time.next].compactMap { $0 }).filter { $0 <= end }.min()
            guard let due else { break }
            time.advance(by: max(.zero, due - time.now))
            for asked in open where began[asked.number, default: time.now] + asked.timeout <= time.now { asked.fail(ClaudeError.timedOut) }
        }
        time.advance(by: end - time.now)
    }
    private var began: [Int: Duration] = [:]
    /// What came in this step: requests, what was called off, and what happened behind them. Which of these is seen first is chance.
    private var came = (asked: [String](), calledOff: [String](), traces: [String]())

    private var all: [String] { came.asked + came.calledOff.sorted() + came.traces + (now == state ? [] : [now]) }

    private func settle(until isDone: () -> Bool = { false }, atMost most: Int = 12) async {
        var still = 0
        while still <= most {
            still = look() ? 0 : still + 1
            if isDone() { return }
            for _ in 0..<10 { await Task.yield() }
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    private func settled(expecting expected: [String]?) async -> [String] {
        // Nothing says that nothing more comes, so without knowing what to expect it takes a few quiet milliseconds.
        if let expected { await settle(until: { all == expected }, atMost: 1_500) } else { await settle() }
        defer { (came, state) = (([], [], []), now) }
        return all
    }

    private var now: String {
        (["\(lookups.automaticCount) by themselves", lookups.isBusy ? "busy" : nil, lookups.isFollowing ? "following" : nil, "\(lookups.ended.count) ended"].compactMap { $0 }
            + lookups.shown.map(Self.words)).joined(separator: "; ")
    }
    private var last = ""

    /// Whether anything is new.
    private func look() -> Bool {
        let asked = ai.asked(), before = (came.asked.count, came.calledOff.count, last)
        for one in asked[seen...] {
            began[one.number] = time.now
            came.asked.append("\(one.kind.rawValue) in \(String(format: "%g", (one.timeout.seconds * 1000).rounded() / 1000)) s\(one.request.map(Self.words) ?? "")")
            check(one)
        }
        seen = asked.count
        for one in asked where one.wasCancelled && cancelled.insert(one.number).inserted { came.calledOff.append("called off: \(one.kind.rawValue)") }
        let hasTraces = !traces.isEmpty
        (came.traces, traces, last) = (came.traces + traces, [], now)
        return hasTraces || before != (came.asked.count, came.calledOff.count, last)
    }

    /// What each kind of request may have of what was found. What writes a search, or searches, may have nothing.
    private func check(_ asked: WaitingLookups.Asked) {
        let allowed: Set<Secret> = switch asked.kind {
        case .files: [.file]
        case .sideAgent: [.briefing, .accounts, .web]
        default: []
        }
        for secret in Secret.allCases where !allowed.contains(secret) {
            #expect(!asked.prompt.contains(secret.rawValue) && asked.request?.instructions.contains(secret.rawValue) != true, "\(asked.kind) got what the \(secret) had")
        }
        guard let request = asked.request else { return }
        let isRight = switch (asked.kind, request.tools) {
        case (.choice, .none), (.check, .none), (.files, .none), (.accounts, .accounts), (.web, .web), (.aboutWeb, .web), (.sideAgent, .sideAgent(_, searchesWeb: false)): true
        default: false
        }
        #expect(isRight, "\(asked.kind) has the wrong tools")
    }

    // MARK: In words

    private static func words(_ request: AssistantRequest) -> String {
        let fixed: Set = ["time_now", "user_name", "participants", "background"]
        let sections = request.prompt.matches(of: /(?s)<([a-z_0-9]+)>\n(.*?)\n<\/\1>/).filter { !fixed.contains(String($0.output.1)) }
        var words = sections.map { " \($0.output.1)=\($0.output.2.replacing("\n", with: "/"))" }.joined()
        if request.job == .lookupChoice { words += " of \(LookupKind.allCases.filter { request.instructions.contains("- \($0.rawValue): ") }.map(\.rawValue).joined(separator: ","))" }
        if request.job == .topicCheck, request.instructions.contains("web is for") { words += " with web" }
        return words + (request.isByHand ? " by hand" : "") + (request.isSmall ? " small" : "") + (request.isAboutCall ? " about call" : "")
    }

    private static func words(_ lookup: Lookup) -> String {
        "[\(lookup.isAboutCall ? "about " : "")\(lookup.isRequested ? "asked " : "")\(lookup.kind?.rawValue ?? "-") \"\(lookup.query)\" \(lookup.state): \(lookup.facts.map { "\($0.text) (\($0.source))" }.joined(separator: ", "))]"
    }

    private static func words(_ trace: CallLookups.Trace) -> String {
        func rounded(_ seconds: Double) -> String { String(format: "%.1f", seconds) }
        return switch trace {
        case .cue(let text): "cue: \(text)"
        case .decided(let kind, let query, let seconds): "decided: \(kind?.rawValue ?? "none") \"\(query)\" after \(rounded(seconds))"
        case .dropped(let query): "dropped: \(query)"
        case .matter(let query, let importance, let why, let web, let cv, let summary, let seconds):
            "about: \(query ?? "-") \(importance?.rawValue ?? "-") why=\(why) web=\(web)\(cv ? " cv" : "") summary=\(summary) after \(rounded(seconds))"
        case .ended(let lookup, let seconds, let reply): "ended: \(words(lookup)) after \(rounded(seconds))\(reply == nil ? "" : " with a reply")"
        }
    }
}
