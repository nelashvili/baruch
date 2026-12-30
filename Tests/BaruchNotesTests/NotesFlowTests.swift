import Testing
@testable import BaruchNotes

/// The rules at their edges, with a clock that is only a number.
struct NotesFlowTests {
    private func asks(_ actions: [NotesFlow.Action]) -> [Int] { actions.compactMap { if case .askAnswer(_, let answer, _, _, _) = $0 { answer } else { nil } } }

    @Test(arguments: [(14.999, true), (15.0, false)]) func aQuestionGoesOnFor15Seconds(after: Double, isSame: Bool) {
        var call = FlowScript("")
        let first = asks(call.say(.them, pieces: 40, asks: true))
        call.wait(after)
        let second = asks(call.say(.them, asks: true))
        #expect(first.count == 1 && second.count == 1 && (first == second) == isSame)
    }

    @Test(arguments: [(5.999, true), (6.0, false)]) func aLineBelongsToTheOneBeforeWhileThatCouldStillBeSaid(after: Double, isSame: Bool) {
        var call = FlowScript("")
        let first = asks(call.say(.them, pieces: 8, asks: true))
        call.wait(after)
        #expect((asks(call.say(.them, asks: true)) == first) == isSame)
    }

    @Test(arguments: [(2.999, true), (3.0, false)]) func otherTalkAsksAgainOnlyFor3Seconds(after: Double, isAskedAgain: Bool) {
        var call = FlowScript("")
        let first = asks(call.say(.them, pieces: 1, asks: true))
        call.wait(after)
        #expect(asks(call.say(.them)) == (isAskedAgain ? first : []))
        // On screen it is left alone.
        call.wait(-after + 1)
        call.write("Yes, in May.")
        #expect(asks(call.say(.them)).isEmpty)
    }

    @Test(arguments: [(20.0, 1), (20.001, 0)]) func aLateQuestionGetsNoAnswerButIsInTheNotes(ago: Double, answers: Int) {
        var call = FlowScript("")
        #expect(asks(call.say(.them, asks: true, ago: ago)).count == answers)
        #expect(call.tell(.update(byItself: false)).contains { if case .askNotes(_, _, _, [.init(from: 0, count: 1)], _, _) = $0 { true } else { false } })
    }

    @Test func hintsWaitForTheTimeAndForWords() {
        var call = FlowScript("")
        _ = call.ask()
        call.reply("- One\n- Two")
        call.wait(6.999)
        #expect(!call.say(.user, pieces: 5).contains { if case .askHints = $0 { true } else { false } } && call.flow.hints == .followed)
        call.say(.user, pieces: 1)
        #expect(call.flow.hints == .updating && call.request(.hints) == nil && call.flow.wakeAt == 7_000)
        call.wait(0.001)
        call.tell(.tick)
        #expect(call.request(.hints) != nil)
    }

    @Test func aReplyThatCouldBeASkipIsNotShownYet() {
        #expect(["", "[", "[skip", "[skip]", "[skip] Not for you", "So: [skip]", "Yes", "- Yes", "- "].allSatisfy { !NotesFlow.mayShow($0) })
        #expect(["Yes, in", "[skipping] that", "- Yes. No", "כן, במאי"].allSatisfy { NotesFlow.mayShow($0) })
    }

    @Test func finalNotesAreTriedOnceMoreAndAreNeverTwoAtATime() {
        var call = FlowScript("")
        call.say(.them)
        call.tell(.finish(retryAfter: 5_000))
        #expect(call.tell(.finish(retryAfter: 5_000)).isEmpty)
        #expect(call.fail(.final).isEmpty && call.flow.wakeAt == 5_000)
        call.wait(5)
        call.tell(.tick)
        #expect(call.fail(.final).contains { if case .finalFailed = $0 { true } else { false } } && call.flow.wakeAt == nil)
        call.tell(.finish(retryAfter: 5_000))
        let request = call.request(.final)
        #expect(call.finalCome() == [.finalDone(request: request!)])
        #expect(call.tell(.finalCame(request: request!)).isEmpty)  // The same once more changes nothing.
    }

    @Test func aReplyToAnOlderTryIsDropped() {
        var call = FlowScript("")
        call.say(.them, pieces: 1, asks: true)
        let old = call.request(.answer)!
        call.wait(1)
        call.say(.them, asks: true)
        #expect(call.request(.answer) != old)
        #expect(call.tell(.replied(request: old, text: "Late words")).isEmpty && call.tell(.failed(request: old, .lasting)).isEmpty && call.tell(.wrote(request: old, text: "Late words")).isEmpty)
    }

    /// Whatever comes in whatever order: nothing runs twice, nothing is told of what was called off, and the numbers fit what is there.
    @Test func whateverHappensItStaysInOrder() {
        for seed in 0..<400 as Range<UInt64> {
            var random = Recorded.Seeded(state: seed)
            let script = FlowScript.random(&random, steps: 120)
            var asked: [Int: FlowScript.Kind] = [:], onScreen: Set<Int> = [], lines = 0, isOver = false
            for (step, came) in zip(script.steps, script.played()) {
                if case .heard = step.event, !isOver { lines += 1 }
                func fits(_ span: NotesFlow.Span) -> Bool { span.from >= 0 && span.count >= 0 && span.from + span.count <= lines }
                func begin(_ request: Int, _ kind: FlowScript.Kind) {
                    #expect(asked[request] == nil && (kind == .answer || !asked.values.contains(kind)), "seed \(seed)")
                    #expect(!isOver || kind == .final, "seed \(seed)")
                    asked[request] = kind
                }
                switch step.event {
                case .replied(let request, _), .notesCame(let request, _), .finalCame(let request), .failed(let request, _): asked[request] = nil
                default: break
                }
                for action in came.actions {
                    switch action {
                    case .askNotes(let request, _, let context, let new, _, let seconds):
                        begin(request, .notes)
                        #expect(fits(context) && !new.isEmpty && new.allSatisfy(fits) && (60...180).contains(seconds), "seed \(seed)")
                    case .askAnswer(let request, _, _, _, let recent):
                        begin(request, .answer)
                        #expect(fits(recent), "seed \(seed)")
                    case .askHints(let request, let answer, let recent):
                        begin(request, .hints)
                        #expect(fits(recent) && onScreen.contains(answer), "seed \(seed)")
                    case .askFinal(let request, _): begin(request, .final)
                    case .cancel(let request): #expect(asked.removeValue(forKey: request) != nil, "seed \(seed)")
                    case .add(let answer, _): onScreen.insert(answer)
                    case .show(let shown): onScreen.insert(shown.answer)
                    case .remove(let answer): #expect(onScreen.remove(answer) != nil, "seed \(seed)")
                    case .stepBack(let answer), .setHints(let answer, _), .current(let answer?): #expect(onScreen.contains(answer), "seed \(seed)")
                    case .over: isOver = true
                    default: break
                    }
                }
            }
        }
    }
}
