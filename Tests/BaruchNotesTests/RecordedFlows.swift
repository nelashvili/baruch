import Foundation
import Testing
@testable import BaruchNotes

/// Whole calls as `NotesFlow` hears of them, and what comes of each event, in core/fixtures/notes-flow.jsonl.
@MainActor
struct RecordedFlows {
    @Test func recordedFlowsStillHold() async {
        await #expect(processExitsWith: .success) { @MainActor in try await RecordedFlows.all().check("notes-flow.jsonl", atLeast: 50, isAllPorted: true) }
    }

    static func all() -> Recorded {
        var recorded = Recorded()
        recorded.on("notesFlow", calls + (0..<40 as Range<UInt64>).map { seed in
            var random = Recorded.Seeded(state: seed)
            return FlowScript.random(&random, steps: 60)
        }) { $0.played() }
        return recorded
    }

    private static func call(_ name: String, _ settings: NotesFlow.Settings = .standard, _ happens: (inout FlowScript) -> Void) -> FlowScript {
        var call = FlowScript(name, settings)
        call.tell(.start)
        happens(&call)
        return call
    }

    private static var calls: [FlowScript] {
        [
            call("an answer in pieces, and the talk goes on") {
                $0.say(.them, pieces: 6, asks: true)
                $0.wait(1.2)
                for piece in ["[", "In", " May,", " after", " the beta."] { $0.write(piece); $0.wait(0.1) }
                $0.reply("In May, after the beta.")
                $0.wait(3)
                $0.say(.user, pieces: 7)
                $0.wait(4)
                $0.say(.them, pieces: 2)
                $0.say(.them, pieces: 9)
            },
            call("a question that is none") {
                $0.say(.them, asks: true)
                for piece in ["[sk", "ip]"] { $0.write(piece) }
                $0.reply("[skip]")
                $0.wait(2)
                $0.say(.them)
                $0.say(.them, asks: true, isWhole: false)
                $0.reply("Not for Noa. [skip]")
                $0.wait(1)
                $0.say(.them, isWhole: false)
                $0.reply("")
            },
            call("a question that goes on starts its answer again") {
                $0.say(.them, pieces: 4, asks: true)
                let first = $0.request(.answer)
                $0.write("Six years")
                $0.wait(1)
                $0.say(.them, pieces: 5, asks: true)
                $0.write(" of it", to: first)
                $0.reply("Six years of it", to: first)
                $0.reply("Six years.")
                $0.wait(2)
                // An answer on screen stays until the new one is whole.
                $0.say(.them, pieces: 6, asks: true)
                $0.write("Six years, now in insurance.")
                $0.fail(.answer)
                $0.wait(1)
                $0.say(.them, pieces: 3, asks: true)
                $0.reply("[skip]")
                $0.wait(20)
                $0.say(.them, asks: true)
                $0.fail(.answer, .lasting)
            },
            call("the user speaks while the answer is hidden") {
                $0.say(.them, asks: true)
                $0.wait(1)
                $0.say(.user, pieces: 2)
                $0.say(.user)
                $0.wait(1)
                $0.say(.them)
                $0.reply("Yes, it does.")
                $0.say(.them, asks: true)
            },
            call("two questions at a time, and two asked by hand") {
                $0.say(.them, asks: true)
                $0.wait(16)
                $0.say(.them, asks: true)
                let first = $0.open.first?.request
                $0.write("The second one.")
                $0.reply("The first one.", to: first)
                _ = $0.ask()
                $0.say(.them, asks: true)
                _ = $0.ask(false)
                $0.write("Say this")
                $0.fail(.answer, .paused)
                $0.reply("And this.")
            },
            call("others in the room and lines that may be the user's") {
                for voice in [NotesFlow.Voice.room, .unsure, .them] { $0.say(voice, asks: true); $0.wait(1) }
                $0.say(.them, asks: true, ago: 21)
                $0.say(.them, asks: true, ago: 5)
                $0.reply("In May, yes.")
                $0.say(.room)
                $0.say(.unsure)
                $0.say(.them)
            },
            call("notes every minute, and little talk waits") {
                $0.say(.them, pieces: 30)
                $0.say(.user, pieces: 20)
                $0.rest(60)
                $0.wait(4)
                $0.notesCome()
                $0.say(.them, pieces: 5)
                $0.rest(130)
                $0.notesCome()
                $0.rest(180)
                $0.say(.user, pieces: 45)
                $0.rest(61)
                $0.say(.them, pieces: 45)
                $0.rest(61)
                $0.notesCome(memory: nil)
                $0.rest(61)
                $0.notesCome(memory: false)
                $0.rest(600)
            },
            call("renames and slides while the notes are written") {
                $0.show(new: true)
                $0.say(.them)
                $0.rename()
                $0.tell(.update(byItself: false))
                $0.rename()
                $0.rename()
                $0.notesCome()
                $0.say(.them)
                $0.tell(.update(byItself: false))
                $0.show(new: true)
                $0.notesCome()
                $0.say(.them)
                $0.tell(.update(byItself: false))
                $0.show(new: true)
                $0.tell(.slide(2))
                $0.fail(.notes, .lasting)
                $0.show(new: false)
                $0.tell(.update(byItself: false))
                $0.tell(.update(byItself: false))
                $0.notesCome()
            },
            call("what piled up goes in pieces") {
                for _ in 0..<9 { $0.say(.them, characters: 4_000); $0.wait(5) }
                $0.say(.them, characters: 30_000)
                $0.say(.them, ago: 12)
                $0.tell(.update(byItself: true))
                $0.notesCome()
                $0.say(.them, ago: 30)
                $0.notesCome()
                $0.fail(.notes)
                _ = $0.ask()
                $0.rest(60)
                for _ in 0..<5 { $0.notesCome() }
                _ = $0.ask()
            },
            call("a pause while catching up, and a limit") {
                for _ in 0..<8 { $0.say(.them, characters: 4_000); $0.wait(5) }
                $0.tell(.update(byItself: true))
                $0.now.notesPaused = true
                $0.notesCome()
                $0.now.answersPaused = true
                $0.say(.them, asks: true)
                _ = $0.ask()
                $0.reply("- One\n- Two")
                $0.now.hintsPaused = true
                $0.say(.user)
                $0.rest(130)
                $0.now.notesPaused = false
                $0.now.answersPaused = false
                $0.now.hintsPaused = false
                $0.say(.user)
                $0.rest(61)
                $0.fail(.hints, .paused)
                $0.fail(.notes, .paused)
                $0.rest(61)
                $0.notesCome()
            },
            call("hints follow the talk, with a side question") {
                $0.say(.them, asks: true)
                $0.write("- Ask: how many users?")
                $0.reply("- Ask: how many users?\n- Store links in Postgres")
                $0.say(.user, pieces: 2)
                $0.wait(3)
                $0.say(.user)
                $0.rest(8)
                $0.say(.user)
                $0.reply("+ Ask: how many users?\n- Cache hot links", .hints)
                $0.rest(8)
                $0.reply("Not hints at all", .hints)
                $0.wait(30)
                $0.say(.them, asks: true)
                $0.reply("Both count.")
                $0.rest(8)
                $0.reply("- Cache hot links", .hints)
                $0.wait(8)
                $0.say(.user)
                $0.reply("- Cache hot links", .hints)
                $0.say(.them)
                $0.rest(8)
                $0.reply("[done] It is over", .hints)
                $0.say(.user)
            },
            call("hints that keep failing") {
                _ = $0.ask()
                $0.reply("- One\n- Two")
                for problem in [NotesFlow.Problem.mayPass, .paused, .lasting, .mayPass] { $0.say(.user); $0.rest(8); $0.fail(.hints, problem) }
                $0.say(.user)
                $0.rest(8)
            },
            call("a question that goes on ends its hints") {
                $0.say(.them, pieces: 9, asks: true)
                $0.reply("- One\n- Two")
                $0.wait(1)
                $0.say(.user, pieces: 2)
                $0.rest(7)
                $0.say(.them, asks: true)
                $0.reply("- Three\n- Four")
                $0.say(.them, pieces: 7)
                $0.rest(7)
                $0.wait(1)
                $0.say(.them, asks: true)
            },
            call("quiet and back") {
                $0.say(.them, pieces: 50, asks: true)
                $0.write("Yes, it does.")
                $0.wait(16)
                $0.say(.them, pieces: 50, asks: true)
                $0.rest(45)
                $0.tell(.quiet(true))
                $0.tell(.quiet(true))
                $0.reply("- Yes, it does.\n- More", to: $0.open.first?.request)
                $0.rest(200)
                $0.tell(.update(byItself: true))
                $0.tell(.update(byItself: false))
                $0.tell(.quiet(false))
                $0.notesCome()
                $0.tell(.quiet(true))
                _ = $0.ask()
                $0.reply("- One\n- Two")
                $0.tell(.quiet(false))
                $0.say(.them, pieces: 9)
                $0.rest(8)
            },
            call("other settings during the call", .init(interval: 120_000, hintInterval: 7_000, answersWithin: nil, isAutomatic: false, keepsReady: true)) {
                $0.say(.them, asks: true, ago: 500)
                $0.tell(.automatic(true))
                $0.say(.them, asks: true, ago: 500)
                $0.tell(.otherLanguage)
                $0.tell(.interval(5_000))
                $0.rest(6)
                $0.tell(.interval(60_000))
                $0.notesCome()
                $0.tell(.automatic(false))
                $0.reply("- One\n- Two")
                $0.tell(.otherLanguage)
            },
            call("the final notes at the first try") {
                $0.say(.them, characters: 30_000)
                $0.tell(.finish(retryAfter: 5_000))
                $0.finalCome()
                $0.tell(.finish(retryAfter: 5_000))
                $0.fail(.final, .lasting)
                $0.say(.them)
                $0.tell(.start)
            },
            call("the final notes at the second try, and not at all") {
                $0.say(.them)
                $0.tell(.finish(retryAfter: 5_000))
                $0.fail(.final)
                $0.rest(6)
                $0.finalCome()
                $0.tell(.finish(retryAfter: 5_000))
                $0.fail(.final)
                $0.tell(.leaveFinal)
                $0.rest(6)
                $0.tell(.finish(retryAfter: 5_000))
                $0.tell(.leaveFinal)
                $0.tell(.finish(retryAfter: 5_000))
                $0.fail(.final)
                $0.rest(6)
                $0.fail(.final)
            },
            call("nothing was said") { $0.tell(.finish(retryAfter: 5_000)) },
            call("the end, with an answer, an update and hints on their way, and the final notes later") {
                $0.say(.them, pieces: 50, asks: true)
                $0.reply("- One\n- Two")
                $0.wait(20)
                $0.say(.them, asks: true)
                $0.write("Yes, it")
                $0.tell(.update(byItself: false))
                $0.say(.user)
                $0.rest(8)
                $0.tell(.ended)
                $0.notesCome()
                $0.reply("- Three", .hints)
                $0.reply("- Yes, it does.\n- More")
                $0.tell(.update(byItself: false))
                _ = $0.ask()
                $0.say(.them, asks: true)
                $0.rest(200)
                $0.tell(.finish(retryAfter: 5_000))
                $0.finalCome()
            },
        ] + [0, 1, 2, 3, 4, 5].map { stop in
            // The end of the call at any point of what goes on side by side.
            call("the end at point \(stop)") {
                let happens: [(inout FlowScript) -> Void] = [
                    { $0.say(.them, pieces: 50, asks: true) }, { $0.write("Yes, it") }, { $0.rest(60) }, { $0.reply("- One\n- Two"); $0.say(.user) }, { $0.rest(8) }, { $0.wait(20); $0.say(.them, asks: true) },
                ]
                for one in happens[...stop] { one(&$0) }
                $0.tell(stop % 2 == 0 ? .stop : .finish(retryAfter: 5_000))
                for request in 1...12 { $0.tell(.wrote(request: request, text: "Late words")) }
                $0.finalCome()
            }
        }
    }
}
