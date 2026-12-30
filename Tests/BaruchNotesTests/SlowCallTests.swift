import Foundation
import Testing
@testable import BaruchNotes

/// A real call of over an hour had more than 20 answers and 20 lookups fail, mostly because they took too long.
@MainActor
struct SlowCallTests {
    /// Far enough apart that each question is one of its own.
    private func question(_ number: Int) -> TranscriptLine {
        .init(speaker: .them, time: Date() + Double(number) * 60, text: "What did we agree with Dana on pricing for phase \(number)?")
    }

    /// Before there was a pause this sent 47 requests, and no failed lookup counted.
    @Test func aSlowClaudeIsLeftAloneAfterAWhile() async throws {
        let ai = HeldAssistant([.accounts, .web])
        var configuration = CallNotes.Configuration(language: .english, userName: "Noa")
        configuration.lookups = [.accounts, .web]
        let call = CallNotes(assistant: ai, configuration: configuration)
        (call.lookups.settling, call.lookups.matterInterval) = (.milliseconds(1), 0)
        /// An hour passes in no time: whatever is asked takes too long.
        func everythingTimesOut() async {
            #expect(await eventually {
                for one in ai.asked() where one.isOpen { one.fail(ClaudeError.timedOut) }
                return !call.lookups.isBusy && !call.lookups.isFollowing && !call.isUpdatingNotes && call.answers.allSatisfy { $0.state != .writing }
                    && !ai.asked().contains(where: \.isOpen) && !call.isAnswering
            })
        }
        for number in 0..<25 {
            call.add(question(number))
            let update = number % 5 == 4 ? Task { await call.updateNotes(byItself: true) } : nil
            await Task.yield()
            await everythingTimesOut()
            await update?.value
        }
        #expect(await eventually { call.pause?.error == .timedOut && call.pause?.isOnlyLookups == false })
        #expect(ai.asked().count <= 6)  // Three of each kind of model.
        #expect(call.lookups.automaticCount > 0)
        let before = ai.asked().count
        call.answerNow("What next?")
        try await ai.next(.answer, ai.asked(.answer).count + (ai.open(.answer) == nil ? 1 : 0)).fail(ClaudeError.timedOut)
        #expect(ai.asked().count == before + 1)
        #expect(await eventually { call.answers.last?.state == .failed(.timedOut) })
        call.cancel()
    }

    @Test func atALimitTheLinesWaitAndTheNotesCatchUp() async throws {
        let limit = FakeClaude.say(#"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","rateLimitType":"five_hour","resetsAt":\#(Int(Date().timeIntervalSince1970) + 3600)}}"#)
        let fake = try FakeClaude("""
            if [ ! -e "$folder/open" ]; then
            \(limit)
            \(FakeClaude.failure("You've hit your session limit · resets 3pm"))
            fi
            \(FakeClaude.result(json: #"{"summary":"S","decisions":[],"followUps":[]}"#))
            """)
        let call = CallNotes(assistant: fake.cli, configuration: .init(language: .english))
        call.add(question(0))
        #expect(await eventually { call.pause?.limit?.kind == .fiveHour && call.answers.count == 1 })
        let before = fake.runs
        call.add(question(1))
        await call.updateNotes(byItself: true)
        #expect(fake.runs == before && call.answers.count == 1 && call.notesError == nil)

        // Credits were bought, say: what the user asks for finds out.
        FileManager.default.createFile(atPath: fake.folder.appending(path: "open").path, contents: nil)
        await call.updateNotes()
        #expect(call.notes.summary == "S" && fake.saved("input", run: before + 1).contains("phase 0") && fake.saved("input", run: before + 1).contains("phase 1"))
        #expect(await eventually { call.pause == nil })
        call.cancel()
    }

    @Test func onlyAFailedChoiceUsesUpALookup() async throws {
        let nothing = FakeLookups(decisions: [FakeLookups.decide("none")]), failing = FakeLookups(decisions: ["not JSON"])
        for (fake, counted) in [(nothing, 0), (failing, 1)] {
            var configuration = CallNotes.Configuration(language: .english)
            configuration.lookups = [.accounts]
            let call = CallNotes(assistant: fake, configuration: configuration)
            (call.lookups.settling, call.lookups.matterWords) = (.milliseconds(1), .max)
            call.add(question(0))
            #expect(await eventually { !call.lookups.isBusy && fake.runs(.decision).count == 1 })
            #expect(call.lookups.automaticCount == counted && call.pause == nil)  // It answered, so the connection is fine.
            call.cancel()
        }
    }
}
