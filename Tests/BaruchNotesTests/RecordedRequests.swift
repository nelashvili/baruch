import Foundation
import Testing
@testable import BaruchNotes

/// Models, limits, when the AI is left alone and what the requests came to, in core/fixtures/requests.jsonl.
@MainActor
struct RecordedRequests {
    @Test func recordedRequestsStillHold() async {
        await #expect(processExitsWith: .success) { @MainActor in try await RecordedRequests.all().check("requests.jsonl", atLeast: 200, ported: ["family", "newest", "pick", "model", "agyModels", "pauses", "outcome", "limitInWords", "limitPhrase", "limit", "refuses", "limitSentence", "reason"]) }
    }

    struct Model: Codable {
        var id, name: String
        init(_ id: String, _ name: String) { (self.id, self.name) = (id, name) }
        init(_ model: AssistantModel) { (id, name) = (model.id, model.name) }
        var real: AssistantModel { .init(id, name) }
    }
    struct Choice: Codable { var provider: String, choice: String? = nil, offered: [Model] }
    struct Pick: Codable { var id: String, models: [Model] }
    struct Chosen: Encodable { var model: Model, isGone: Bool }
    struct Offer: Encodable { var known: [Model], isListed: Bool, lastResort: String? = nil }

    struct Key: Codable { var model: String, usesTools: Bool }
    /// Times are in seconds from the start, which is 1,000,000 after 1970. `ticket` is the number of the event that began it.
    struct Event: Codable {
        enum Kind: String, Codable { case begin, end, isPaused, startOver }
        var what: Kind, at: Double, key: Key? = nil, job: RequestJob? = nil, isByHand: Bool? = nil, ticket: Int? = nil
        /// worked, unknown, or a failure.
        var outcome: String? = nil, error: RecordedError? = nil
    }
    struct Pause: Encodable { var error: RecordedError, until: Double, job: RequestJob, isOnlyLookups, isLimit: Bool }
    /// `answer` is whether it was let through, or for isPaused whether it would wait.
    struct State: Encodable { var answer: Bool? = nil, pause: Pause? = nil }

    struct Failure: Codable { var error: RecordedError? = nil, isCancelled = false, isUnknown = false, timeout: Int = 60 }
    struct Request: Codable { var job: RequestJob, reply: ClaudeUsage? = nil, error: RecordedError? = nil, isCancelled = false, failsAfter = false }
    struct Count: Encodable { var requests, failures: Int, usage: ClaudeUsage }
    struct Tally: Encodable { var jobs: [String: Count], total: Count }

    struct Info: Codable {
        var status: String? = nil, resetsAt: Double? = nil, rateLimitType: String? = nil, overageStatus: String? = nil, overageResetsAt: Double? = nil
        var isUsingOverage: Bool? = nil, overageInUse: Bool? = nil, errorCode: String? = nil
        var real: RateLimitInfo {
            .init(status: status, resetsAt: resetsAt, rateLimitType: rateLimitType, overageStatus: overageStatus, overageResetsAt: overageResetsAt, isUsingOverage: isUsingOverage, overageInUse: overageInUse, errorCode: errorCode)
        }
    }
    struct Said: Codable { var text: String, status: Int? = nil, info: Info? = nil }
    struct Phrase: Encodable { var phrase: String, model: String? = nil }
    struct Sentence: Codable { var limit: RecordedError.Limit, name: String }
    struct Reason: Codable { var text: String, status: Int? = nil, otherwise = "other" }
    struct Shown: Codable { var error: RecordedError, provider: String }

    static func all() -> Recorded {
        var recorded = Recorded()
        recorded.on("models", ["claude", "codex", "agy", "copilot"]) { name in
            let provider = ClaudeCLI.Provider(rawValue: name)!
            return Offer(known: provider.knownModels.map(Model.init), isListed: provider.listsModels, lastResort: provider.lastResort)
        }
        recorded.on("family", ["claude-sonnet-5-6", "gemini-4-neon", "gemini-helium", "gpt-6.2-sol", "auto", "", "-", "4", "a--b", "gemini-4-neon-2x", "x-٤-y", "x-½-y", "Gemini-4-neon"]) { AssistantModel($0, "").family }
        recorded.on("newest", models) { AssistantModel.newest($0.map(\.real)).map(Model.init) }
        recorded.on("pick", ["gemini-4-neon", "gemini-3-neon", "gemini-neon", "gemini-4", "gemini", "", "4", "claude-opus-4-1"].flatMap { id in [models[1], models[2]].map { Pick(id: id, models: $0) } }) { AssistantModel.pick($0.id, from: $0.models.map(\.real)).map(Model.init) }
        recorded.on("model", ["claude", "codex", "agy", "copilot"].flatMap { provider in
            [nil, "claude-opus-4-1", "gemini-3-carbon", "gpt-7-luna", "sonnet", "gone-1"].flatMap { choice in [[], models[1], models[4]].map { Choice(provider: provider, choice: choice, offered: $0) } }
        }) { given in
            let chosen = ClaudeCLI.Provider(rawValue: given.provider)!.model(for: given.choice, in: given.offered.map(\.real))
            return Chosen(model: Model(chosen.model), isGone: chosen.isGone)
        }
        recorded.on("codexModels", [
            #"{"models":[{"slug":"gpt-6.2-sol","display_name":"GPT-6.2-Sol","visibility":"list","more":1},{"slug":"gpt-6-luna","visibility":"list"},{"slug":"hidden","display_name":"Hidden","visibility":"hide"},{"slug":"none"}]}"#,
            #"{"models":[{"slug":"a","visibility":"list"},{"display_name":"No slug","visibility":"list"}]}"#, #"{"models":[{"slug":"a","display_name":null,"visibility":"list"}]}"#, #"{"models":[]}"#, "{}", "", "[]", #"{"models":[{"slug":"a","visibility":"list"}]} more"#,
        ]) { ClaudeCLI.codexModels(in: $0).map(Model.init) }
        recorded.on("agyModels", [
            ["gemini-4-neon-low\tGemini Neon (Low)", "gemini-4-neon-medium\tGemini Neon (Medium)", "gemini-4-neon-high\tGemini Neon (High)", "gemini-4-carbon-low\tGemini Carbon (Low)", "gemini-4-carbon-high\tGemini Carbon (High)", "claude-opus-low\tOpus (Low)", "claude-opus-medium\tOpus", "claude-opus-high\tOpus"],
            ["gemini-x-high\tX (High)", "gemini-x-low\tX (Low) preview", "", "gemini-x-medium\t\tX", "Models:", "gemini-y-low\tY\tnew"], ["gemini-low\tG (Low)", "gemini-medium\tG", "gemini-high\tG"], [], ["gemini-a-low\t (Low)", "gemini-a-medium\ta", "gemini-a-high\ta"],
        ]) { ClaudeCLI.agyModels(in: $0).map(Model.init) }

        recorded.on("pauses", scripts()) { play($0) }
        recorded.on("outcome", failures) { await outcome(of: $0) }
        recorded.on("tally", tallies) { await count($0) }

        recorded.on("limitInWords", ["Usage limit reached", "RATE LIMIT", "rate-limit", "Quota exceeded\nmore", "RESOURCE_EXHAUSTED: usage", "429", "", " \n  second ", String(repeating: "long ", count: 50) + "quota", "a usage limit and a rate limit"]) { RecordedError.Limit(.inWords($0)) }
        recorded.on("limitPhrase", texts) { text in
            let (phrase, model) = UsageLimit.phrase(in: text)
            return Phrase(phrase: phrase.rawValue, model: model)
        }
        recorded.on("limit", said) { given in UsageLimit.error(in: given.text, status: given.status, info: given.info?.real).map(RecordedError.init) }
        recorded.on("refuses", infos) { $0.real.refuses }
        recorded.on("limitSentence", UsageLimit.Kind.allCases.flatMap { kind in
            [UsageLimit(kind: kind), .init(kind: kind, model: "Opus", message: " Weekly pace exceeded \nmore")].map { Sentence(limit: .init($0), name: "Claude") }
        }) { $0.limit.real.sentence(for: $0.name) }
        recorded.on("reason", reasons) { given in "\(ClaudeError.Reason(in: given.text, status: given.status, otherwise: ClaudeError.Reason.allCases.first { "\($0)" == given.otherwise }!))" }
        recorded.on("mayPass", errors) { $0.real.mayPass }
        // Without a time at which a limit ends: that is told from now.
        recorded.on("message", errors.filter { $0.reset == nil }.flatMap { error in ["claude", "codex", "agy", "copilot"].map { Shown(error: error, provider: $0) } }) { $0.error.real.message(for: ClaudeCLI.Provider(rawValue: $0.provider)!) }
        return recorded
    }

    // MARK: Models

    private static let models: [[Model]] = [
        [], [Model("gemini-4-neon", "Neon 4"), Model("gemini-3.9-neon", "Neon 3.9"), Model("gemini-helium", "Helium"), Model("gemini-4.10-carbon", "Carbon 4.10"), Model("gemini-4.9-carbon", "Carbon 4.9")],
        [Model("claude-opus-5-6", "Opus 5.6"), Model("claude-opus-5", "Opus 5"), Model("claude-opus-4-20250514", "Opus 4"), Model("gemini-3-neon", "Neon 3"), Model("gemini-neon-3", "Neon again")],
        [Model("a-1", "One"), Model("a-1", "Again"), Model("a-1.0", "Longer"), Model("b", "B"), Model("b-0", "B0"), Model("c-2x", "2x"), Model("c-1", "1")],
        [Model("sonnet", "Sonnet"), Model("auto", "Auto"), Model("other", "Other")], [Model("d-1..5", "Dots"), Model("d-1.4", "Lower"), Model("e-99999999999999999999", "Large"), Model("e-1", "1")],
    ]

    // MARK: Pauses

    private static let start = Date(timeIntervalSince1970: 1_000_000)

    static func play(_ events: [Event]) -> [State] {
        var pauses = RequestPauses(), tickets: [Int: RequestPauses.Ticket] = [:]
        func key(_ key: Key?) -> RequestPauses.Key { .init(model: key!.model, usesTools: key!.usesTools) }
        return events.enumerated().map { number, event in
            let now = start + event.at
            var state = State()
            switch event.what {
            case .begin:
                tickets[number] = pauses.begin(key(event.key), job: event.job!, isByHand: event.isByHand ?? false, now: now)
                state.answer = tickets[number] != nil
            case .end:
                if let ticket = tickets[event.ticket!] {
                    pauses.end(ticket, event.error.map { .failed($0.real) } ?? (event.outcome == "worked" ? .worked : .unknown), now: now)
                }
            case .isPaused: state.answer = pauses.isPaused(key(event.key), now: now)
            case .startOver: pauses.startOver()
            }
            state.pause = pauses.pause.map { Pause(error: .init($0.error), until: $0.until.timeIntervalSince(start), job: $0.job, isOnlyLookups: $0.isOnlyLookups, isLimit: $0.isLimit) }
            return state
        }
    }

    nonisolated private static let opus = Key(model: "claude-opus-5-6", usesTools: false), haiku = Key(model: "haiku", usesTools: false), mail = Key(model: "claude-opus-5-6", usesTools: true)

    /// Whole requests one after the other, as `ask` in PauseTests.
    private struct Script {
        var events: [Event] = []
        mutating func ask(_ key: Key, _ error: ClaudeError? = nil, at: Double, job: RequestJob = .answer, isByHand: Bool = false, outcome: String = "worked") {
            events.append(Event(what: .begin, at: at, key: key, job: job, isByHand: isByHand ? true : nil))
            events.append(Event(what: .end, at: at, ticket: events.count - 1, outcome: error == nil ? outcome : nil, error: error.map(RecordedError.init)))
        }
        mutating func look(at: Double) { events += [opus, haiku, mail].map { Event(what: .isPaused, at: at, key: $0) } }
    }

    private static func scripts() -> [[Event]] {
        let overloaded = ClaudeError.failed("Overloaded", .overloaded)
        func script(_ write: (inout Script) -> Void) -> [Event] {
            var script = Script()
            write(&script)
            return script.events
        }
        func failing(_ script: inout Script, _ key: Key, _ error: ClaudeError = .timedOut, job: RequestJob = .answer) { for time in 0..<3 { script.ask(key, error, at: Double(time), job: job) } }
        var scripts = [
            script { $0.ask(opus, .timedOut, at: 0); $0.ask(opus, .timedOut, at: 1); $0.ask(opus, at: 2); $0.ask(opus, .timedOut, at: 3); $0.ask(opus, at: 4, outcome: "unknown"); $0.ask(opus, overloaded, at: 5); $0.ask(opus, .timedOut, at: 6); $0.look(at: 35); $0.look(at: 36) },
            script { script in
                failing(&script, opus)
                for time in [31, 32, 91, 92, 212, 512, 811, 812.5, 1112.5] { script.ask(opus, .timedOut, at: time) }
                script.ask(opus, at: 1500); script.look(at: 1501)
            },
            script { failing(&$0, opus); $0.ask(haiku, at: 40, job: .lookupChoice); $0.look(at: 41); $0.ask(opus, .timedOut, at: 42); $0.look(at: 43) },
            script { script in script.ask(opus, at: 0); for time in 1...3 { script.ask(haiku, .timedOut, at: Double(time)) }; script.look(at: 20); script.ask(haiku, .timedOut, at: 33); script.ask(opus, at: 33); script.look(at: 34) },
            script { failing(&$0, opus); $0.ask(opus, .timedOut, at: 32); $0.ask(haiku, .timedOut, at: 32); $0.look(at: 91); $0.look(at: 92) },
            script { failing(&$0, mail, job: .lookup); $0.look(at: 5) }, script { failing(&$0, haiku, overloaded, job: .translation); $0.look(at: 3); failing(&$0, opus); $0.look(at: 4) },
            script { failing(&$0, opus); $0.ask(opus, .timedOut, at: 5, isByHand: true); $0.ask(opus, at: 6, isByHand: true); $0.look(at: 7) }, script { failing(&$0, opus); $0.events.append(Event(what: .startOver, at: 4)); $0.look(at: 4) },
            script { $0.events.append(Event(what: .begin, at: 0, key: haiku, job: .translation)); $0.ask(opus, .usageLimit(resetsAt: start + 7200, .init(kind: .fiveHour)), at: 1); $0.events.append(Event(what: .end, at: 2, ticket: 0, outcome: "worked")); $0.look(at: 7204); $0.look(at: 7205); $0.ask(haiku, at: 7206); $0.look(at: 7207) },
            script { script in for time in [0.0, 59, 60, 360, 1260, 3060, 4860] { script.ask(opus, .usageLimit(resetsAt: start - 5), at: time) } }, script { $0.ask(opus, .usageLimit(resetsAt: nil), at: 0); $0.ask(opus, .timedOut, at: 61); $0.look(at: 90); $0.ask(haiku, .timedOut, at: 91); $0.ask(mail, at: 200); $0.look(at: 200) },
            script { $0.ask(opus, .usageLimit(resetsAt: start + 7200, .init(kind: .model, model: "Opus")), at: 0); $0.look(at: 1); $0.events.append(Event(what: .isPaused, at: 1, key: Key(model: "my-OPUS", usesTools: false))); failing(&$0, haiku); $0.look(at: 4) },
            // Whoever tries lets no one else through.
            script { failing(&$0, opus); $0.events.append(Event(what: .begin, at: 40, key: opus, job: .answer)); $0.look(at: 41); $0.ask(opus, at: 42); $0.ask(haiku, at: 42); $0.events.append(Event(what: .end, at: 43, ticket: 6, outcome: "unknown")); $0.look(at: 44) },
        ]
        for reason in ClaudeError.Reason.allCases { scripts.append(script { failing(&$0, haiku, .failed("x", reason)); $0.look(at: 3) }) }
        for seed in 1...40 {
            var random = Recorded.Seeded(state: UInt64(seed)), events: [Event] = [], open: [Int] = [], time = 0.0
            for _ in 0..<40 {
                time += random.pick([0, 0, 1, 1, 2, 5, 31, 65, 130, 310])
                if !open.isEmpty, !random.hits(3) {
                    let ticket = open.remove(at: Int.random(in: 0..<open.count, using: &random))
                    var end = Event(what: .end, at: time, ticket: ticket)
                    switch Int.random(in: 0..<12, using: &random) {
                    case 0..<3: end.outcome = "worked"
                    case 3: end.outcome = "unknown"
                    case 4: end.error = .init(.usageLimit(resetsAt: random.hits(2) ? nil : start + time + 100, random.pick([nil, .init(kind: .model, model: "Opus"), .init(kind: .weekly)])))
                    case 5...6: end.error = .init(overloaded)
                    default: end.error = .init(.timedOut)
                    }
                    events.append(end)
                } else if random.hits(40) {
                    events.append(Event(what: .startOver, at: time))
                } else {
                    events.append(Event(what: .begin, at: time, key: random.pick([opus, opus, haiku, mail]), job: random.pick([.answer, .notes, .hints, .lookup, .lookupChoice, .translation]), isByHand: random.hits(8) ? true : nil))
                    // One that must wait has no end.
                    if play(events).last?.answer == true { open.append(events.count - 1) }
                }
            }
            scripts.append(events)
        }
        return scripts
    }

    /// What a failure counts as, seen from outside: after two others, a third pauses. If this one didn't, one more tells whether the
    /// count began anew.
    private static func outcome(of failure: Failure) async -> String {
        let assistant = PausingAssistant(RecordedAssistant { request in
            guard request.job == .other else { throw ClaudeError.failed("known") }
            if failure.isCancelled { throw CancellationError() }
            if failure.isUnknown { throw URLError(.timedOut) }
            throw failure.error!.real
        })
        func ask(_ job: RequestJob) async {
            do { for try await _ in assistant.stream(AssistantRequest(instructions: "", prompt: "", timeout: .seconds(failure.timeout), job: job)) {} } catch {}
        }
        await ask(.answer)
        await ask(.answer)
        await ask(.other)
        if let pause = assistant.pause { return pause.isLimit ? "limit" : "failed" }
        await ask(.answer)
        return assistant.pause == nil ? "worked" : "unknown"
    }

    private static let failures: [Failure] = errors.map { Failure(error: $0) } + [Failure(isCancelled: true), Failure(isUnknown: true)] + [5, 9, 10].map { Failure(error: .init(.timedOut), timeout: $0) } + [Failure(error: .init(.failed("x", .noConnection)), timeout: 5)]

    // MARK: Tally

    private static func count(_ requests: [Request]) async -> Tally {
        let counter = RequestCounter()
        for request in requests {
            struct Fake: Assistant {
                var request: Request
                func stream(_: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
                    AsyncThrowingStream { continuation in
                        continuation.yield(.text("a"))
                        if let reply = request.reply {
                            continuation.yield(.reply(AssistantReply(text: "", usage: reply)))
                            if !request.failsAfter { return continuation.finish() }
                        }
                        continuation.finish(throwing: request.isCancelled ? CancellationError() as any Error : request.error?.real)
                    }
                }
                func account() async throws -> ClaudeAccount { ClaudeAccount(isLoggedIn: true, email: nil, organization: nil, plan: nil) }
                func prepare(_: AssistantRequest) {}
                func stopWaiting() {}
                var canLookUp: Bool { false }
                func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { .init() }
            }
            do { for try await _ in CountingAssistant(Fake(request: request), in: counter).stream(AssistantRequest(instructions: "", prompt: "", job: request.job)) {} } catch {}
        }
        func count(_ count: RequestTally.Count) -> Count { Count(requests: count.requests, failures: count.failures, usage: count.usage) }
        let tally = counter.tally
        return Tally(jobs: Dictionary(uniqueKeysWithValues: tally.jobs.map { ($0.key.rawValue, count($0.value)) }), total: count(tally.total))
    }

    private static let tallies: [[Request]] = [
        [], RequestJob.allCases.map { Request(job: $0, reply: ClaudeUsage(calls: 1, inputTokens: 100, outputTokens: 10, listPriceUSD: 0.25)) }, [Request(job: .answer, error: .init(.timedOut)), Request(job: .answer, isCancelled: true), Request(job: .answer), Request(job: .answer, reply: ClaudeUsage(calls: 2, inputTokens: 5, outputTokens: 1, listPriceUSD: 0.5))],
        [Request(job: .lookup, reply: ClaudeUsage(calls: 1, inputTokens: 7), error: .init(.timedOut), failsAfter: true), Request(job: .notes, error: .init(.usageLimit(resetsAt: nil)))],
    ]

    // MARK: Limits and failures

    private static let texts = [
        "You've hit your session limit · resets 3:45pm", "You've hit your weekly limit · resets Mon 12:00am", "You've hit your Opus limit · resets 3:45pm", "you've hit your sonnet limit", "HAIKU LIMIT", "fable limits", "gigaopus limit", "opus  limit", "You've hit your monthly spend limit · your session limit resets 3:45pm", "You've hit your individual usage limit", "monthly usage limit",
        "You've hit your team's shared budget · ask your admin to raise it", "the group's budget", "Credit balance is too low", "Your organization is out of usage credits for Claude Code", "You've hit your limit", "Usage limit reached", "API Error: Server is temporarily limiting requests (not your usage limit)", "API Error: Request rejected (429) · this may be a temporary capacity issue",
        "API Error: Usage credits required for 1M context · run /usage-credits to turn them on", "spend limit unavailable", "It requires usage credits", "API Error", "", "Unable to connect to API. Check your internet connection", "Weekly pace exceeded\nmore",
    ]
    private static let infos: [Info] = [
        Info(), Info(status: "allowed"), Info(status: "allowed_warning", rateLimitType: "five_hour"), Info(status: "rejected"), Info(status: "rejected", isUsingOverage: true), Info(status: "rejected", overageStatus: "allowed"), Info(status: "rejected", overageStatus: "allowed_warning"), Info(status: "rejected", overageInUse: true), Info(status: "rejected", isUsingOverage: false, overageInUse: false), Info(status: "Rejected"),
    ] + ["five_hour", "seven_day", "seven_day_opus", "seven_day_sonnet", "seven_day_overage_included", "overage", "seven_day_new"].map { Info(status: "rejected", resetsAt: 1_000_500, rateLimitType: $0, overageStatus: "rejected") }
        + [Info(status: "rejected", resetsAt: 1_000_500.25, rateLimitType: "overage", overageResetsAt: 2_000_000), Info(status: "rejected", errorCode: "credits_required"), Info(status: "rejected", rateLimitType: "five_hour", errorCode: "credits_required")]
    private static let said: [Said] = texts.map { Said(text: $0) } + texts.prefix(5).map { Said(text: $0, status: 429, info: infos[10]) } + infos.flatMap { info in [429, nil].map { Said(text: "API Error", status: $0, info: info) } }
        + ["Unable to connect", "Request timed out", "TIMEOUT", "no internet", "the network", "can't reach it", "socket hang up", "it stalled", "ECONNRESET", "it went to sleep", "Internal server error"].flatMap { text in [429, 500, nil].map { Said(text: text, status: $0, info: infos[10]) } }

    private static let errors: [RecordedError] = ([.notInstalled, .notLoggedIn, .timedOut, .unavailable("No help here."), .usageLimit(resetsAt: nil), .usageLimit(resetsAt: nil, .init(kind: .model, model: "Opus")), .usageLimit(resetsAt: nil, .init(kind: .other, message: "Pace exceeded")),
        .usageLimit(resetsAt: Date(timeIntervalSince1970: 1_000_000)), .wrongFormat] + ClaudeError.Reason.allCases.map { .failed("it said so.", $0) }).map(RecordedError.init)

    private static let reasons: [Reason] = [
        "Overloaded", "API Error: 529 {\"type\":\"overloaded_error\"}", "Prompt is too long", "There's an issue with the selected model (x)", "The model gpt-9 is not available", "is not available", "Connection error.", "Unable to connect", "No connection", "TypeError: fetch failed", "Network error", "ENOTFOUND", "ECONNREFUSED", "ECONNRESET", "ETIMEDOUT", "error sending request for url",
        "API Error: 500 Internal", "api error: 503", "API Error: 400 bad", "API Error: 404", "API Error: 301", "status 500", "Something else", "", "overloaded, connection error",
    ].map { Reason(text: $0) } + [400, 401, 404, 429, 499, 500, 503, 529, 599, 600, 200].map { Reason(text: "It failed", status: $0) } + [Reason(text: "It failed", otherwise: "noAnswer"), Reason(text: "API Error: 500", status: 404), Reason(text: "API Error: 404", status: 500), Reason(text: "connection error", status: 500)]
}
