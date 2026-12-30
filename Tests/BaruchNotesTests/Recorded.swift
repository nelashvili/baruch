import BaruchBlood
import Foundation
import Testing
@testable import BaruchNotes

/// What the shared Swift does today, in a file of core/fixtures, for its port to Blood to match. Each line is one call: the function,
/// what it got and what it gave. core/fixtures/README.md describes the files. BaruchKitTests has a link to this file.
///
/// To write the files again: RECORD_FIXTURES=1 swift test --filter Recorded
@MainActor
struct Recorded {
    private struct Name: Decodable { var call: String }
    private struct Given<In: Decodable>: Decodable {
        var `in`: In
    }
    private struct Line<In: Encodable, Out: Encodable>: Encodable {
        var call: String, `in`: In, out: Out
    }

    private var replays: [String: (Data) async throws -> Data] = [:]
    private var cases: [() async throws -> Data] = []

    /// Only in a process of its own (`processExitsWith`): the time zone and region it sets are the whole process's. Before anything
    /// else, because the region is asked for once.
    init() { Self.pinRegion() }

    /// `work` gets nothing but what is in the file, so a port can do the same with it.
    mutating func on<In: Codable, Out: Encodable>(_ call: String, _ inputs: [In], _ work: @escaping @MainActor (In) async throws -> Out) {
        func line(_ input: In) async throws -> Data { try await Self.encoded(Line(call: call, in: input, out: work(input))) }
        replays[call] = { try await line(JSONDecoder().decode(Given<In>.self, from: $0).in) }
        // Read back first, as it will be when it is checked.
        cases += inputs.map { input in { try await line(JSONDecoder().decode([In].self, from: Self.encoded([input]))[0]) } }
    }

    static func encoded(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    /// Checks Swift, and for `ported` calls the core too, and what comes of them when the core fails.
    func check(_ name: String, atLeast count: Int, ported: Set<String> = [], isAllPorted: Bool = false) async throws {
        let ported = !usesBlood ? [] : isAllPorted ? Set(replays.keys) : ported
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../core/fixtures/\(name)").standardized
        if ProcessInfo.processInfo.environment["RECORD_FIXTURES"] != nil {
            var seen: Set<Data> = [], lines = Data()
            for item in cases {
                Self.setZone(nil)
                let line = try await item()
                if seen.insert(line).inserted { lines += line + Data("\n".utf8) }
            }
            try lines.write(to: file)
        }
        let recorded = try Data(contentsOf: file).split(separator: UInt8(ascii: "\n"))
        #expect(recorded.count >= count)
        #expect(ported.isSubset(of: replays.keys))
        for mode in ported.isEmpty ? [.swift] : [CoreFunction.Mode.Kind.blood, .swift, .broken] {
            CoreFunction.mode.set(mode)
            var answered: Set<String> = []
            let before = CoreFunction.mode.counts
            for (number, line) in recorded.enumerated() {
                let line = Data(line), call = try JSONDecoder().decode(Name.self, from: line).call
                guard let replay = replays[call] else { Issue.record("\(name):\(number + 1) has an unknown call, \(call)"); continue }
                if mode != .swift, !ported.isEmpty, !ported.contains(call) { continue }
                Self.setZone(nil)
                let asked = CoreFunction.mode.counts.answers
                let now = try await replay(line)
                if CoreFunction.mode.counts.answers > asked { answered.insert(call) }
                // By bytes, because == takes é and e + ◌́ as the same.
                if now != line { Issue.record("\(name):\(number + 1) in \(mode) is now \(String(decoding: now, as: UTF8.self).prefix(3_000))") }
            }
            let counts = CoreFunction.mode.counts
            #expect(answered == (mode == .blood ? ported : []), "What the core answered")
            #expect((counts.failures > before.failures) == (mode == .broken), "How often it failed")
        }
    }

    // MARK: What depends on the Mac

    static let zone = "Asia/Jerusalem"

    static func setZone(_ zone: String?) {
        setenv("TZ", zone ?? Self.zone, 1)
        tzset()
        NSTimeZone.resetSystemTimeZone()
    }

    private static func pinRegion() {
        // Kept in memory only.
        UserDefaults.standard.setVolatileDomain(["AppleLocale": "en_US", "AppleLanguages": ["en"]], forName: UserDefaults.argumentDomain)
        #expect(Locale.current.identifier == "en_US")
        setZone(nil)
        #expect(TimeZone.current.identifier == zone)
    }

    /// The same in every run.
    nonisolated static func id(_ number: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))! }
    nonisolated static func number(_ id: UUID) -> Int { Int(id.uuidString.suffix(12))! }

    /// SplitMix64: the same numbers each time.
    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func pick<T>(_ items: [T]) -> T { items[Int.random(in: 0..<items.count, using: &self)] }
        /// One in `count`.
        mutating func hits(_ count: Int) -> Bool { Int.random(in: 0..<count, using: &self) == 0 }
    }
}

/// An AI that says what the test tells it to.
struct RecordedAssistant: Assistant {
    var lookups: Set<LookupKind> = []
    var answer: @Sendable (AssistantRequest) async throws -> AssistantReply

    func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
        AsyncThrowingStream { continuation in
            let work = Task {
                do {
                    continuation.yield(.reply(try await answer(request)))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }

    func account() async throws -> ClaudeAccount { ClaudeAccount(isLoggedIn: true, email: nil, organization: nil, plan: nil) }
    func prepare(_ request: AssistantRequest) {}
    func stopWaiting() {}
    var canLookUp: Bool { true }
    func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { .init() }
}

/// A failure of the AI, as the files have it: `words` is what is shown to the user, and `reset` when a limit ends.
struct RecordedError: Codable, Equatable {
    struct Limit: Codable, Equatable {
        var kind: String, model: String?, phrase: String, isFlagged: Bool, message: String?

        init(_ limit: UsageLimit) { (kind, model, phrase, isFlagged, message) = (limit.kind.rawValue, limit.model, limit.phrase.rawValue, limit.isFlagged, limit.message) }
        var real: UsageLimit { .init(kind: .init(rawValue: kind)!, model: model, phrase: .init(rawValue: phrase)!, isFlagged: isFlagged, message: message) }
    }
    var kind: String
    var words: String?, reason: String?, reset: Date?, limit: Limit?

    init(_ error: ClaudeError) {
        switch error {
        case .notInstalled: kind = "notInstalled"
        case .notLoggedIn: kind = "notLoggedIn"
        case .keyRefused: kind = "keyRefused"
        case .timedOut: kind = "timedOut"
        case .unavailable(let words): (kind, self.words) = ("unavailable", words)
        case .failed(let words, let reason): (kind, self.words, self.reason) = ("failed", words, "\(reason)")
        case .usageLimit(let reset, let limit): (kind, self.reset, self.limit) = ("usageLimit", reset, limit.map(Limit.init))
        }
    }

    var real: ClaudeError {
        switch kind {
        case "notInstalled": .notInstalled
        case "notLoggedIn": .notLoggedIn
        case "keyRefused": .keyRefused
        case "timedOut": .timedOut
        case "unavailable": .unavailable(words ?? "")
        case "usageLimit": .usageLimit(resetsAt: reset, limit?.real)
        default: .failed(words ?? "", ClaudeError.Reason.allCases.first { "\($0)" == reason } ?? .other)
        }
    }
}
