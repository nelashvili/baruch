import Foundation
import Synchronization
import Testing
@testable import BaruchNotes

/// When the AI is left alone, without waiting for any of it.
struct PauseTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private let opus = RequestPauses.Key(model: "claude-opus-5-6"), haiku = RequestPauses.Key(model: "haiku"), mail = RequestPauses.Key(model: "claude-opus-5-6", usesTools: true)

    /// Whether it was let through.
    @discardableResult
    private func ask(_ pauses: inout RequestPauses, _ key: RequestPauses.Key, _ outcome: RequestPauses.Outcome, at second: TimeInterval, job: RequestJob = .answer, isByHand: Bool = false) -> Bool {
        guard let ticket = pauses.begin(key, job: job, isByHand: isByHand, now: start + second) else { return false }
        pauses.end(ticket, outcome, now: start + second)
        return true
    }
    private func failing(_ key: RequestPauses.Key, job: RequestJob = .answer) -> RequestPauses {
        var pauses = RequestPauses()
        for second in 0..<3 { ask(&pauses, key, .failed(.timedOut), at: Double(second), job: job) }
        return pauses
    }

    @Test func threeInARowPauseEverything() {
        var pauses = RequestPauses()
        ask(&pauses, opus, .failed(.timedOut), at: 0)
        ask(&pauses, opus, .failed(.timedOut), at: 1)
        ask(&pauses, opus, .worked, at: 2)
        ask(&pauses, opus, .failed(.timedOut), at: 3)
        ask(&pauses, opus, .unknown, at: 4)  // Cancelled: neither.
        ask(&pauses, opus, .failed(.failed("Overloaded")), at: 5)
        #expect(pauses.pause == nil)
        ask(&pauses, opus, .failed(.timedOut), at: 6)
        #expect(pauses.pause?.error == .timedOut && pauses.pause?.until == start + 36)
        #expect(pauses.isPaused(opus, now: start + 35) && pauses.isPaused(haiku, now: start + 35) && pauses.isPaused(mail, now: start + 35))
    }

    @Test func itTriesWithOneRequestLessAndLessOften() throws {
        var pauses = failing(opus), now = 2.0
        for wait in [30.0, 60, 120, 300, 300] {
            #expect(!ask(&pauses, opus, .worked, at: now + wait - 1))
            now += wait
            let oneTicket = pauses.begin(opus, job: .answer, isByHand: false, now: start + now)
            let one = try #require(oneTicket)
            #expect(pauses.begin(opus, job: .notes, isByHand: false, now: start + now) == nil)
            pauses.end(one, .failed(.timedOut), now: start + now)
        }
        now += 300
        let givenTicket = pauses.begin(opus, job: .answer, isByHand: false, now: start + now)
        let given = try #require(givenTicket)
        pauses.end(given, .unknown, now: start + now)  // The next one tries instead.
        #expect(pauses.pause != nil)
        #expect(ask(&pauses, opus, .worked, at: now))
        #expect(pauses.pause == nil)
        #expect(ask(&pauses, haiku, .worked, at: now))
    }

    @Test func aModelThatWorksGoesOn() {
        var pauses = failing(opus)
        ask(&pauses, haiku, .worked, at: 40, job: .lookupChoice)
        #expect(!pauses.isPaused(haiku, now: start + 41) && pauses.pause?.isOnlyLookups == false)
        ask(&pauses, opus, .failed(.timedOut), at: 42)
        #expect(pauses.isPaused(opus, now: start + 43) && !pauses.isPaused(haiku, now: start + 43))
    }

    /// The small model asks all the time, and always first.
    @Test func aModelThatKeepsFailingDoesNotStopTheOthers() {
        var pauses = RequestPauses()
        ask(&pauses, opus, .worked, at: 0)
        for time in 1...3 { ask(&pauses, haiku, .failed(.timedOut), at: Double(time)) }
        #expect(!ask(&pauses, opus, .worked, at: 20))  // It may be the connection.
        ask(&pauses, haiku, .failed(.timedOut), at: 33)
        #expect(ask(&pauses, opus, .worked, at: 33))
        for time in 34...900 {
            ask(&pauses, haiku, .failed(.timedOut), at: Double(time))
            #expect(!pauses.isPaused(opus, now: start + Double(time)))
        }
    }

    @Test func anotherThatFailsTooWaitsAsLong() {
        var pauses = failing(opus)
        ask(&pauses, opus, .failed(.timedOut), at: 32)
        #expect(ask(&pauses, haiku, .failed(.timedOut), at: 32))
        #expect(pauses.pause?.until == start + 92)  // Not twice as long for two that fail at once.
        #expect(pauses.isPaused(haiku, now: start + 91) && !pauses.isPaused(haiku, now: start + 92))
    }

    @Test(arguments: [ClaudeError.Reason.overloaded, .noModel, .requestRefused, .tooLong]) func whatConcernsOneModelPausesOnlyThat(reason: ClaudeError.Reason) {
        var pauses = RequestPauses()
        for time in 0...2 { ask(&pauses, haiku, .failed(.failed("x", reason)), at: Double(time)) }
        #expect(pauses.isPaused(haiku, now: start + 3) && !pauses.isPaused(opus, now: start + 3))
    }

    /// Whatever the small model was asked when it failed, answers go on.
    @Test(arguments: [RequestJob.translation, .lookupChoice]) func troubleOfTheSmallModelPausesOnlyLookups(job: RequestJob) {
        var pauses = RequestPauses()
        for time in 0...2 { ask(&pauses, haiku, .failed(.failed("x", .overloaded)), at: Double(time), job: job) }
        #expect(!pauses.isPaused(opus, now: start + 3) && pauses.pause?.isOnlyLookups == true)
    }

    @Test func aSlowMailboxPausesOnlyLookups() {
        let pauses = failing(mail, job: .lookup)
        #expect(pauses.pause?.isOnlyLookups == true)
        #expect(pauses.isPaused(mail, now: start + 5) && !pauses.isPaused(opus, now: start + 5))
    }

    @Test func whatTheUserAsksForIsTriedAndEndsIt() {
        var pauses = failing(opus)
        #expect(ask(&pauses, opus, .failed(.timedOut), at: 5, isByHand: true))
        #expect(pauses.pause?.until == start + 32)  // No worse for it.
        #expect(ask(&pauses, opus, .worked, at: 6, isByHand: true))
        #expect(pauses.pause == nil)
    }

    @Test func aLimitPausesAtOnceUntilItResets() throws {
        var pauses = RequestPauses()
        let oldTicket = pauses.begin(haiku, job: .translation, isByHand: false, now: start)
        let old = try #require(oldTicket)
        ask(&pauses, opus, .failed(.usageLimit(resetsAt: start + 7200, .init(kind: .fiveHour))), at: 1)
        pauses.end(old, .worked, now: start + 2)
        #expect(pauses.pause?.isLimit == true && pauses.pause?.until == start + 7205)
        #expect(pauses.isPaused(haiku, now: start + 7000))
        #expect(ask(&pauses, haiku, .worked, at: 7206))
        #expect(pauses.pause == nil)
    }

    @Test func aLimitWithoutAResetIsTriedNowAndThen() {
        var pauses = RequestPauses(), now = 0.0
        let limit = RequestPauses.Outcome.failed(.usageLimit(resetsAt: start - 5))  // Long gone, so it says nothing.
        ask(&pauses, opus, limit, at: now)
        for wait in [60.0, 300, 900, 1800, 1800] {
            #expect(!ask(&pauses, opus, limit, at: now + wait - 1))
            now += wait
            #expect(ask(&pauses, opus, limit, at: now))
        }
    }

    @Test func aLimitOfOneModelLeavesTheOthers() {
        var pauses = RequestPauses()
        ask(&pauses, opus, .failed(.usageLimit(resetsAt: start + 7200, .init(kind: .model, model: "Opus"))), at: 0)
        #expect(pauses.isPaused(opus, now: start + 1) && pauses.isPaused(mail, now: start + 1) && !pauses.isPaused(haiku, now: start + 1))
        #expect(!pauses.isPaused(.init(model: "sonnet"), now: start + 1))
    }

    // MARK: Which limit

    private func read(_ text: String, status: Int? = 429, _ info: RateLimitInfo? = nil) -> UsageLimit? {
        guard case .usageLimit(_, let limit)? = UsageLimit.error(in: text, status: status, info: info) else { return nil }
        return limit
    }

    /// The messages in Claude Code's own error reference.
    @Test(arguments: [
        ("You've hit your session limit · resets 3:45pm", UsageLimit.Kind.fiveHour, UsageLimit.Phrase.sessionLimit),
        ("You've hit your weekly limit · resets Mon 12:00am", .weekly, .weeklyLimit),
        ("You've hit your Opus limit · resets 3:45pm", .model, .modelLimit),
        ("You've hit your monthly spend limit · your session limit resets 3:45pm", .spending, .spendLimit),
        ("You've hit your individual usage limit", .spending, .spendLimit),
        ("You've hit your team's shared budget · ask your admin to raise it", .spending, .budget),
        ("Credit balance is too low", .spending, .creditBalance),
        ("Your organization is out of usage credits for Claude Code", .spending, .usageCredits),
        ("You've hit your limit", .unknown, .hitLimit),
    ]) func knowsTheWordsOfALimit(text: String, kind: UsageLimit.Kind, phrase: UsageLimit.Phrase) throws {
        let limit = try #require(read(text))
        #expect(limit.kind == kind && limit.phrase == phrase && limit.message == text && !limit.isFlagged)
        #expect(limit.model == (kind == .model ? "Opus" : nil))
    }

    @Test(arguments: ["API Error: Server is temporarily limiting requests (not your usage limit)", "API Error: Request rejected (429) · this may be a temporary capacity issue",
                      "API Error: Usage credits required for 1M context · run /usage-credits to turn them on", "spend limit unavailable"])
    func whatOnlySoundsLikeALimitIsNone(text: String) { #expect(read(text) == nil) }

    @Test func theFlagCountsOnlyWhenRequestsAreRefused() {
        let refused = RateLimitInfo(status: "rejected", resetsAt: 5, rateLimitType: "five_hour", overageStatus: "rejected")
        #expect(read("API Error", refused)?.kind == .fiveHour && read("API Error", status: nil, refused)?.isFlagged == true)
        // The connection failed, whatever the flag of an earlier request said.
        #expect(read("Unable to connect to API. Check your internet connection", status: nil, refused) == nil && read("Internal server error", status: 500, refused) == nil)
        for paid in [RateLimitInfo(status: "rejected", isUsingOverage: true), .init(status: "rejected", overageStatus: "allowed"), .init(status: "rejected", overageInUse: true), .init(status: "allowed_warning")] {
            #expect(read("API Error", paid) == nil)
        }
    }

    @Test func aKindWithoutAnyKnownWordsComesFromTheType() {
        func kind(_ type: String?, code: String? = nil) -> UsageLimit? { read("API Error", .init(status: "rejected", rateLimitType: type, errorCode: code)) }
        #expect(kind("seven_day")?.kind == .weekly && kind("overage")?.kind == .spending && kind("seven_day_new_model")?.kind == .other)
        #expect(kind("seven_day_sonnet")?.model == "Sonnet" && kind(nil)?.kind == .unknown && kind(nil, code: "credits_required")?.kind == .spending)
    }

    @Test func anUnknownLimitIsShownInItsOwnWords() {
        let error = ClaudeError.usageLimit(resetsAt: nil, .init(message: "Weekly pace exceeded\nmore"))
        #expect(error.message(for: .claude).contains("Weekly pace exceeded") && !error.message(for: .claude).contains("more"))
        #expect(ClaudeError.usageLimit(resetsAt: Date() + 7200, .init(kind: .weekly)).message(for: .claude).hasPrefix("Your Claude weekly limit is reached. It resets"))
    }
}

/// What stands around the counting.
@MainActor
struct PausingAssistantTests {
    private func ask(_ assistant: PausingAssistant, _ job: RequestJob = .answer, isByHand: Bool = false) -> Task<(any Error)?, Never> {
        Task.detached {
            var request = AssistantRequest(instructions: "", prompt: "", job: job)
            request.isByHand = isByHand
            do {
                _ = try await assistant.run(request)
                return nil
            } catch { return error }
        }
    }

    /// Hundreds that end at once, from as many threads as there are: each has to be counted, and once.
    @Test func requestsThatEndTogetherAreAllCounted() async throws {
        for _ in 0..<20 {
            let ai = HeldAssistant(), changes = Mutex(0)
            let assistant = PausingAssistant(ai) { changes.withLock { $0 += 1 } }
            let runs = (0..<3).map { _ in ask(assistant) }
            #expect(await eventually { ai.asked().count == 3 })
            let asked = ai.asked()
            DispatchQueue.concurrentPerform(iterations: 3) { asked[$0].fail(ClaudeError.timedOut) }
            for run in runs { #expect(await run.value as? ClaudeError == .timedOut) }
            #expect(assistant.pause?.error == .timedOut && changes.withLock { $0 } == 1)  // Two of them would have been no reason.
        }
    }

    @Test func aChangeIsToldOnlyWhenThereIsOne() async throws {
        let ai = HeldAssistant(), changes = Mutex(0)
        let assistant = PausingAssistant(ai) { changes.withLock { $0 += 1 } }
        func finish(isByHand: Bool = false, _ end: (HeldAssistant.Asked) -> Void) async throws {
            let count = ai.asked().count, run = ask(assistant, isByHand: isByHand)
            end(try await ai.next(.answer, count + 1))
            _ = await run.value
        }
        try await finish { $0.reply("Yes") }
        for _ in 0..<2 { try await finish { $0.fail(ClaudeError.timedOut) } }
        try await finish { $0.fail(CancellationError()) }
        #expect(assistant.pause == nil && changes.withLock { $0 } == 0)
        try await finish { $0.fail(ClaudeError.timedOut) }
        #expect(assistant.pause != nil && changes.withLock { $0 } == 1)
        #expect(await ask(assistant).value is AssistantPaused && ai.asked().count == 5)  // It wasn't sent, and changes nothing.
        try await finish(isByHand: true) { $0.fail(ClaudeError.timedOut) }
        #expect(changes.withLock { $0 } == 1)
        try await finish(isByHand: true) { $0.reply("Yes") }
        #expect(assistant.pause == nil && changes.withLock { $0 } == 2)
    }

    /// Whoever waits for a reply stops listening right then, so the end has to be noted before.
    @Test func theEndIsNotedBeforeTheReplyIsPassedOn() async throws {
        let ai = HeldAssistant()
        let assistant = PausingAssistant(ai)
        for _ in 0..<3 {
            let count = ai.asked().count, run = ask(assistant)
            try await ai.next(.answer, count + 1).fail(ClaudeError.timedOut)
            _ = await run.value
        }
        #expect(assistant.pause != nil)
        var request = AssistantRequest(instructions: "", prompt: "", job: .answer)
        request.isByHand = true
        let parts = assistant.stream(request)
        try await ai.next(.answer, 4).reply("Yes")
        for try await part in parts { if case .reply = part { #expect(assistant.pause == nil) } }
    }

    @Test func endingTheStreamCancelsTheRequestBelow() async throws {
        let ai = HeldAssistant()
        let assistant = PausingAssistant(ai)
        let run = ask(assistant)
        let asked = try await ai.next(.answer)
        run.cancel()
        #expect(await eventually { asked.wasCancelled })
        #expect(await run.value is CancellationError && assistant.pause == nil)
    }
}
