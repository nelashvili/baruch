@testable import BaruchNotes
import Foundation
import Testing
@testable import BaruchKit

/// What Baruch tells about how it is used, and what never gets into it, in core/fixtures/usage.jsonl.
@MainActor
struct RecordedUsage {
    @Test func recordedUsageStillHolds() async {
        await #expect(processExitsWith: .success) { @MainActor in try await RecordedUsage.all().check("usage.jsonl", atLeast: 70, ported: ["amount", "requests", "tokens", "length", "problems", "call"]) }
    }

    /// In every text that must not come back.
    nonisolated static let secret = "SECRET"

    struct Problem: Codable {
        /// One of the AI's, or `kind`: cancelled, paused, urlCancelled, file (`code` is its name), or system (`domain` and `number`).
        var area: String, error: RecordedError? = nil, kind: String? = nil, code: String? = nil, domain: String? = nil, number: Int? = nil
        var goesOn = true

        var real: any Error {
            switch kind {
            case "cancelled": CancellationError()
            case "paused": AssistantPaused()
            case "urlCancelled": URLError(.cancelled)
            case "file": CallFile.Failure.all.first { "\($0)" == code }!
            case "system": NSError(domain: domain!, code: number!, userInfo: [NSLocalizedDescriptionKey: RecordedUsage.secret])
            default: error!.real
            }
        }
    }
    struct Problems: Codable {
        var provider: String? = nil
        var calls: [[Problem]]
    }
    struct Told: Encodable { var events: [Event], problems: Int }
    struct Event: Encodable { var name: String, values: [String: Value] }
    enum Value: Encodable {
        case flag(Bool), number(Int), name(String)
        init(_ value: UsageValue) { self = switch value.kind { case .flag(let flag): .flag(flag); case .number(let number): .number(number); case .name(let name): .name(name) } }
        func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .flag(let flag): try container.encode(flag)
            case .number(let number): try container.encode(number)
            case .name(let name): try container.encode(name)
            }
        }
    }

    enum Outcome: String, Codable {
        case works, fails
        /// For a lookup.
        case findsNothing
        /// Still being written when Baruch looks, and given up then.
        case isGivenUp
    }
    struct Call: Codable {
        var answers: [Outcome] = [], asked = 0, lookups: [LookupKind] = [], lookupOutcomes: [Outcome] = [], notesFail = false, translated: [Int] = [0], translationFailures = 0
        var fellBehind = false, seconds: Double? = nil, ending = "user", isKept = true
        /// Of each reply.
        var tokens = 0
        /// Asked besides, by what for.
        var more: [String: Int] = [:]
    }
    struct Ended: Encodable { var values: [String: Value], events: [Event] }

    static func all() -> Recorded {
        var recorded = Recorded()
        recorded.on("names", lists.keys.sorted()) { lists[$0]! }
        recorded.on("amount", [-1, 0, 1, 5, 6, 20, 21, 1_000]) { UsageAmount($0).rawValue }
        recorded.on("requests", [0, 1, 25, 26, 100, 101, 300, 301]) { CallTally.Requests($0).rawValue }
        recorded.on("tokens", [0, 1, 99_999, 100_000, 499_999, 500_000, 1_999_999, 2_000_000]) { CallTally.Tokens($0).rawValue }
        recorded.on("length", [-5, 0, 299.9, 300, 899, 900, 1_799, 1_800, 3_599.99, 3_600, 90_000]) { CallTally.Length($0).rawValue }
        recorded.on("area", RequestJob.allCases.map(\.rawValue)) { UsageArea(RequestJob(rawValue: $0)!).rawValue }
        recorded.on("problems", problems) { given in
            Usage.provider = given.provider.map { .name(Provider(rawValue: $0)!) }
            var count = 0
            let events = told {
                for call in given.calls {
                    Usage.forgetProblems()
                    for problem in call { Usage.problem(UsageArea(rawValue: problem.area)!, problem.real, goesOn: problem.goesOn) }
                    count = Usage.problemCount
                }
            }
            return try safe(Told(events: events, problems: count))
        }
        recorded.on("call", calls) { given in try await safe(ended(given)) }
        return recorded
    }

    private enum Provider: String, UsageName { case claude, codex }

    private static func told(_ work: () throws -> Void) rethrows -> [Event] {
        var all: [Event] = []
        Usage.report = { all.append(Event(name: $0.name.rawValue, values: values($0.values))) }
        defer { Usage.report = { _ in } }
        try work()
        return all
    }
    private static func values(_ values: [UsageEvent.Key: UsageValue]) -> [String: Value] { Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, Value($0.value)) }) }

    private static func safe<T: Encodable>(_ told: T) throws -> T {
        #expect(!String(decoding: try Recorded.encoded(told), as: UTF8.self).contains(secret))
        return told
    }

    private static let lists: [String: [String]] = {
        func names<T: UsageName>(_: T.Type) -> [String] { T.allCases.map(\.rawValue) }
        return ["event": names(UsageEvent.Name.self), "key": names(UsageEvent.Key.self), "step": names(UsageStep.self), "area": names(UsageArea.self), "code": names(UsageCode.self), "system": names(UsageSystem.self), "amount": names(UsageAmount.self),
                "limit": names(UsageLimit.Kind.self), "phrase": names(UsageLimit.Phrase.self), "ending": names(CallTally.Ending.self), "requests": names(CallTally.Requests.self), "tokens": names(CallTally.Tokens.self), "length": names(CallTally.Length.self)]
    }()

    // MARK: Problems

    private static func ai(_ error: ClaudeError, in area: String = "answer", goesOn: Bool = true) -> Problem { Problem(area: area, error: RecordedError(error), goesOn: goesOn) }
    private static func system(_ domain: String, _ number: Int, in area: String = "speech") -> Problem { Problem(area: area, kind: "system", domain: domain, number: number) }

    private static let problems: [Problems] = {
        func limit(_ kind: UsageLimit.Kind, _ phrase: UsageLimit.Phrase = .weeklyLimit, isFlagged: Bool = false, resets: Bool = false) -> ClaudeError {
            .usageLimit(resetsAt: resets ? Date(timeIntervalSince1970: 1_000_000) : nil, UsageLimit(kind: kind, model: secret, phrase: phrase, isFlagged: isFlagged, message: secret))
        }
        let domains = ["com.apple.ScreenCaptureKit.SCStreamErrorDomain", "AVFoundationErrorDomain", "SFSpeechErrorDomain", "NSURLErrorDomain", "NSCocoaErrorDomain", "NSPOSIXErrorDomain", "NSOSStatusErrorDomain", secret, "nsurlerrordomain"]
        var all = [
            Problems(calls: []), Problems(provider: "claude", calls: [ClaudeError.Reason.allCases.map { ai(.failed(secret, $0)) }]),
            Problems(provider: "codex", calls: [[.notInstalled, .notLoggedIn, .timedOut, .unavailable(secret), .wrongFormat].map { ai($0) }]),
            Problems(calls: [CallFile.Failure.all.map { Problem(area: "files", kind: "file", code: "\($0)") }]), Problems(calls: [domains.enumerated().map { system($1, $0) }]),
            // Of two systems with the same number, only the first.
            Problems(calls: [domains.prefix(3).map { system($0, 5) }]),
            // Giving up is none.
            Problems(calls: [[Problem(area: "start", kind: "cancelled"), Problem(area: "answer", kind: "paused"), Problem(area: "hebrew_download", kind: "urlCancelled"), system("NSURLErrorDomain", -999), system("NSCocoaErrorDomain", 3072)]]),
            // Each once in a call: by area, code and the number of the system.
            Problems(calls: [[ai(.timedOut), ai(.timedOut), ai(.timedOut, goesOn: false), ai(.timedOut, in: "lookup"), ai(.notInstalled)], [ai(.timedOut, goesOn: false)]]),
            Problems(calls: [[system("NSPOSIXErrorDomain", 28, in: "saving"), system("NSPOSIXErrorDomain", 28, in: "saving"), system("NSPOSIXErrorDomain", 13, in: "saving"), system("NSCocoaErrorDomain", 13, in: "saving"), system(secret, 1), system(secret, 2)]]),
            // The same limit once for all areas.
            Problems(provider: "claude", calls: [[ai(limit(.weekly, resets: true)), ai(limit(.weekly), in: "live_notes"), ai(limit(.model, .modelLimit, isFlagged: true)), ai(.usageLimit(resetsAt: nil)), ai(limit(.unknown, .status), in: "lookup")]]),
        ]
        // Which of them name the AI.
        all.append(Problems(provider: "claude", calls: [UsageArea.allCases.map { ai(.timedOut, in: $0.rawValue) }]))
        all.append(Problems(provider: "claude", calls: [UsageLimit.Kind.allCases.map { ai(limit($0)) }]))
        return all
    }()

    // MARK: A call

    private static func ended(_ given: Call) async throws -> Ended {
        Usage.provider = nil
        Usage.forgetProblems()
        let tally = CallTally()
        let usage = ClaudeUsage(calls: 1, inputTokens: given.tokens, outputTokens: 0)
        let outcomes = given.lookupOutcomes, kinds = given.lookups
        // What each lookup is about is its number.
        let fake = RecordedAssistant(lookups: [.accounts, .web]) { request in
            func reply(_ text: String) -> AssistantReply { AssistantReply(text: text, usage: usage) }
            /// The latest one that is in the prompt.
            let number = kinds.indices.last { request.prompt.contains("number \($0)!") } ?? 0
            switch request.job {
            case .answer:
                if request.prompt.contains("isGivenUp") { try await Task.sleep(for: .seconds(60)) }
                if request.prompt.contains("fails") { throw ClaudeError.failed(secret, .serverError) }
                return reply(secret)
            case .lookupChoice: return reply(#"{"kind":"\#(kinds[number].rawValue)","query":"number \#(number)!"}"#)
            case .lookup:
                switch outcomes[number] {
                case .fails: throw ClaudeError.failed(secret, .noAnswer)
                case .findsNothing: return reply("[nothing]")
                default: return reply("- \(secret) \(number) [\(secret)]")
                }
            case .notes: throw ClaudeError.failed(secret, .tooLong)
            default: return reply("")
            }
        }
        let assistant = CountingAssistant(fake, in: tally.requests)
        var configuration = CallNotes.Configuration(language: .english, answersAutomatically: false)
        configuration.lookups = [.accounts, .web]
        let notes = CallNotes(assistant: assistant, configuration: configuration)
        for outcome in given.answers {
            notes.answerNow("It \(outcome.rawValue)?")
            if outcome != .isGivenUp { try await wait { notes.answers.last?.state != .writing } }
        }
        for index in kinds.indices {
            notes.add(TranscriptLine(speaker: .them, time: Date(), text: "This is number \(index)!"))
            notes.lookups.lookUpNow()
            try await wait { !notes.lookups.isBusy }
        }
        if given.notesFail {
            notes.add(TranscriptLine(speaker: .them, time: Date(), text: secret))
            await notes.updateNotes()
        }
        for (job, count) in given.more { for _ in 0..<count { _ = try await assistant.run(AssistantRequest(instructions: "", prompt: "", job: RequestJob(rawValue: job)!)) } }
        (tally.asked, tally.fellBehind) = (given.asked, given.fellBehind)
        let failures = (0..<given.translationFailures).map { _ in ClaudeError.failed(secret, .overloaded) }
        let events = told {
            for count in given.translated { tally.look(at: notes, translated: count, translationProblems: failures) }
            notes.cancel()
            tally.look(at: notes, translated: 0, translationProblems: [])
        }
        let values = tally.values(ending: CallTally.Ending(rawValue: given.ending)!, began: given.seconds.map { Date() - $0 }, isKept: given.isKept)
        return Ended(values: Self.values(values), events: events)
    }

    private static func wait(_ isDone: () -> Bool) async throws {
        for _ in 0..<1_000 where !isDone() { try await Task.sleep(for: .milliseconds(5)) }
        try #require(isDone())
    }

    private static let calls: [Call] = [
        Call(), Call(answers: [.works, .works, .fails], asked: 2, seconds: 60, tokens: 40_000), Call(answers: [.works], asked: 5, seconds: 1_000), Call(answers: [.works, .isGivenUp], fellBehind: true, seconds: 4_000, ending: "app_quit", isKept: false),
        Call(lookups: [.accounts, .web, .web, .accounts], lookupOutcomes: [.works, .works, .findsNothing, .fails], tokens: 1), Call(answers: Array(repeating: .works, count: 7), asked: 1, seconds: 2_400, ending: "by_itself", tokens: 80_000),
        Call(notesFail: true, translated: [3, 0], translationFailures: 2, ending: "problem"), Call(translated: [0, 1], ending: "baruch_quit", more: ["topic": 6, "translation": 20]), Call(tokens: 5_000, more: ["translation": 301]),
    ]
}

private extension CallFile.Failure {
    static var all: [Self] { [.missing, .unreadable, .folder, .unsupported, .tooBig, .noText, .scanned, .locked, .keys] }
}
