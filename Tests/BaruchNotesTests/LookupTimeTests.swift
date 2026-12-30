import Foundation
import Testing
@testable import BaruchNotes

/// How long lookups may take, with the time and the AI in the test's hands.
@MainActor
struct LookupTimeTests {
    private let time = TestClock(), ai = WaitingLookups()

    private func call() -> CallNotes {
        var configuration = CallNotes.Configuration(language: .english, userName: "Noa", answersAutomatically: false)
        configuration.lookups = [.accounts, .web]
        let call = CallNotes(assistant: ai, configuration: configuration)
        call.lookups.clock = time.clock
        call.lookups.matterWords = .max
        return call
    }
    private func say(_ call: CallNotes, _ text: String) { call.add(.init(speaker: .them, time: Date(), text: text)) }
    /// Past the second in which the talk may go on.
    private func settle() async {
        #expect(await eventually { time.next != nil })
        time.advance(by: .seconds(1))
    }

    @Test(arguments: [(19.9, true), (20, false)]) func aLineThatWaitedTooLongIsNotLookedUp(seconds: Double, isLookedUp: Bool) async throws {
        let call = call()
        say(call, "What did we agree on the price?")
        await settle()
        let first = try await ai.next(.choice)
        say(call, "And when does it end?")
        time.advance(by: .seconds(seconds))
        first.reply(FakeLookups.decide("none"))
        #expect(await eventually { first.isOpen == false && call.lookups.isBusy == isLookedUp })
        if isLookedUp { await settle(); _ = try await ai.next(.choice, 2) }
        // The next line has its own turn, and only what was said since the last choice.
        if !isLookedUp {
            say(call, "What does a seat cost?")
            await settle()
            let prompt = try await ai.next(.choice, 2).prompt
            #expect(prompt.components(separatedBy: "<just_said>").last?.contains("when does it end") == false)
        }
        call.cancel()
    }

    @Test(arguments: [(25, 0, 10), (25, 9, 10), (20, 12, 8)]) func theListOfToolsHasTenSecondsAtMost(limit: Int, before: Int, left: Int) async throws {
        let call = call()
        call.lookups.limit = .seconds(limit)
        call.lookups.lookUpNow()
        let choice = try await ai.next(.choice)
        #expect(choice.timeout == .seconds(10))
        time.advance(by: .seconds(before))
        choice.reply(FakeLookups.decide("accounts", "the price"))
        let list = try await ai.next(.list)
        #expect(list.timeout == .seconds(left))
        time.advance(by: .seconds(2))
        list.reply()
        #expect(try await ai.next(.accounts).timeout == .seconds(limit - before - 2))
        call.cancel()
    }

    @Test(arguments: [(75, 3, 25), (40, 25, 15)]) func theListForATopicHasTwentyFiveSecondsAtMost(limit: Int, before: Int, left: Int) async throws {
        let call = call()
        call.lookups.matterLimit = .seconds(limit)
        (call.lookups.matterWords, call.lookups.matterInterval) = (5, 0)
        say(call, "The drawings of the house are nearly finished.")
        let check = try await ai.next(.check)
        #expect(check.timeout == .seconds(25))
        time.advance(by: .seconds(before))
        check.reply(#"{"summary":"S","query":"Joe, drawings"}"#)
        let list = try await ai.next(.list)
        #expect(list.timeout == .seconds(left))
        time.advance(by: .seconds(5))
        list.reply()
        #expect(try await ai.next(.sideAgent).timeout == .seconds(limit - before - 5))
        call.cancel()
    }

    /// An assistant ends its requests itself. One that doesn't would keep every later lookup waiting.
    @Test func aRequestThatNeverEndsIsGivenUp() async throws {
        let call = call()
        call.lookups.lookUpNow()
        let choice = try await ai.next(.choice)
        time.advance(by: .milliseconds(14_999))
        #expect(await eventually { time.next == .seconds(15) })
        #expect(call.lookups.isLooking)
        time.advance(by: .milliseconds(1))
        #expect(await eventually { !call.lookups.isBusy })
        #expect(call.lookups.shown.map(\.state) == [.failed(.timedOut)])
        // Too late: it changes nothing any more.
        choice.reply(FakeLookups.decide("accounts", "the price"))
        call.lookups.lookUpNow()
        _ = try await ai.next(.choice, 2)
        #expect(ai.asked(.list).isEmpty)
        call.cancel()
    }

    @Test(arguments: [WaitingLookups.Kind.choice, .list, .accounts]) func askingForOneEndsTheOneThatRunsByItself(at stage: WaitingLookups.Kind) async throws {
        let call = call()
        say(call, "What did we agree on the price?")
        await settle()
        for kind in [WaitingLookups.Kind.choice, .list, .accounts] {
            let asked = try await ai.next(kind)
            if kind == stage { break }
            asked.reply(FakeLookups.decide("accounts", "the price"))
        }
        let first = ai.asked(stage)[0]
        call.lookups.lookUpNow()
        #expect(await eventually { first.wasCancelled })
        let second = try await ai.next(.choice, 2)
        // What comes for the first all the same is nobody's any more.
        first.reply(stage == .choice ? FakeLookups.decide("web", "wrong") : "- wrong [Mail]")
        second.reply(FakeLookups.decide("web", "right"))
        #expect(try await ai.next(.web).prompt.contains("right"))
        ai.asked(.web)[0].reply("- 42 dollars [example.com]")
        #expect(await eventually { call.lookups.shown.map(\.state) == [.found] })
        #expect(ai.asked(.web).count == 1 && call.lookups.shown[0].query == "right" && call.lookups.shown[0].isRequested)
        call.cancel()
    }
}
