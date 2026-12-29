import Foundation
import Synchronization
import Testing
@testable import BaruchNotes

@MainActor
struct RequestTallyTests {
    /// Replies to "ok", fails on "fail", and otherwise waits until it is cancelled.
    private final class Fake: Assistant {
        let calls = Mutex<[String]>([])
        let ended = Mutex(0)
        var lookups: Set<LookupKind> { [.web] }
        var translatesLines: Bool { true }
        var canLookUp: Bool { true }
        func account() async throws -> ClaudeAccount { .init(isLoggedIn: true, email: "a@b.c", organization: nil, plan: nil) }
        func prepare(_ request: AssistantRequest) { calls.withLock { $0.append("prepare \(request.instructions)") } }
        func stopWaiting() { calls.withLock { $0.append("stop") } }
        func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { .init(mcpTools: ["mcp__mail__search"]) }
        func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
            AsyncThrowingStream { continuation in
                continuation.onTermination = { _ in self.ended.withLock { $0 += 1 } }
                switch request.prompt {
                case "ok":
                    continuation.yield(.text("Hel"))
                    continuation.yield(.reply(AssistantReply(text: "Hello", usage: ClaudeUsage(calls: 1, inputTokens: 100, outputTokens: 7, listPriceUSD: 0.5))))
                    continuation.finish()
                case "fail": continuation.finish(throwing: ClaudeError.timedOut)
                default: break
                }
            }
        }
    }

    private func request(_ prompt: String, _ job: RequestJob) -> AssistantRequest { .init(instructions: "", prompt: prompt, job: job) }

    @Test func countsEachJobApart() async throws {
        let counter = RequestCounter(), assistant = CountingAssistant(Fake(), in: counter)
        #expect(counter.tally.jobs.isEmpty)
        for _ in 0..<2 { #expect(try await assistant.run(request("ok", .names)).text == "Hello") }
        _ = try await assistant.run(request("ok", .translation))
        await #expect(throws: ClaudeError.timedOut) { try await assistant.run(request("fail", .names)) }
        let tally = counter.tally
        #expect(tally[.names] == .init(requests: 3, failures: 1, usage: .init(calls: 2, inputTokens: 200, outputTokens: 14, listPriceUSD: 1)))
        #expect(tally[.translation].requests == 1 && tally[.answer] == .init() && tally.jobs.count == 2)
        #expect(tally.total == .init(requests: 4, failures: 1, usage: .init(calls: 3, inputTokens: 300, outputTokens: 21, listPriceUSD: 1.5)))
    }

    @Test func oneThatIsCancelledCountsAndReallyEnds() async throws {
        let fake = Fake(), counter = RequestCounter(), assistant = CountingAssistant(fake, in: counter)
        let run = Task { try await assistant.run(request("wait", .hints)) }
        #expect(await eventually { counter.tally[.hints].requests == 1 })
        run.cancel()
        _ = await run.result
        #expect(await eventually { fake.ended.withLock { $0 } == 1 })
        #expect(counter.tally[.hints] == .init(requests: 1))
    }

    @Test func passesOnTheRest() async throws {
        let fake = Fake(), assistant: any Assistant = CountingAssistant(fake, in: RequestCounter())
        var parts: [String] = []
        for try await part in assistant.stream(request("ok", .answer)) { if case .text(let text) = part { parts.append(text) } }
        #expect(parts == ["Hel"])
        assistant.prepare(.init(instructions: "Be brief", prompt: ""))
        assistant.stopWaiting()
        #expect(fake.calls.withLock { $0 } == ["prepare Be brief", "stop"])
        #expect(assistant.lookups == [.web] && assistant.translatesLines && assistant.canLookUp)
        #expect(try await assistant.lookUpTools(timeout: .seconds(1)).mcpTools == ["mcp__mail__search"])
        #expect(try await assistant.account().email == "a@b.c")
    }

    /// Also what nobody sees: the check of what the call is about, and the side agent that finds nothing.
    @Test func countsWhatACallLooksUpByItself() async throws {
        let counter = RequestCounter()
        let fake = FakeLookups(decisions: [#"{"summary":"A renewal.","query":"the renewal with Dana","cv":false,"web":""}"#], found: "NOTHING")
        var configuration = CallNotes.Configuration(language: .english, background: "", userName: "Noa", participants: [])
        configuration.lookups = [.accounts]
        configuration.answersAutomatically = false
        let call = CallNotes(assistant: CountingAssistant(fake, in: counter), configuration: configuration)
        call.lookups.matterWords = 3
        call.add(.init(speaker: .them, time: Date(), text: "Let us talk about renewing for a year."))
        #expect(await eventually { !call.lookups.isFollowing && counter.tally[.topic].usage.calls == 1 })
        #expect(counter.tally[.topicCheck].requests == 1 && counter.tally[.topic].requests == 1)
        #expect(call.lookups.shown.isEmpty)
        call.cancel()
    }

    @Test(arguments: [
        ("API Error: 529 {\"type\":\"overloaded_error\"}", nil, ClaudeError.Reason.overloaded), ("Busy", 529, .overloaded), ("Oops", 500, .serverError),
        ("API Error: 500 Internal server error", nil, .serverError), ("Unable to connect to API (ENOTFOUND)", nil, .noConnection),
        ("Prompt is too long", 400, .tooLong), ("Bad", 400, .requestRefused), ("There's an issue with the selected model (x).", 404, .noModel),
        ("Something else", nil, .noAnswer),
    ] as [(String, Int?, ClaudeError.Reason)])
    func tellsFailuresApart(text: String, status: Int?, expected: ClaudeError.Reason) {
        #expect(ClaudeError.Reason(in: text, status: status, otherwise: .noAnswer) == expected)
    }
}
