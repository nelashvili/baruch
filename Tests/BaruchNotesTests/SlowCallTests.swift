import Foundation
import Testing
@testable import BaruchNotes

/// Gives every request far less time, so an hour of waiting for a slow `claude` passes in seconds.
private struct Hurried: Assistant {
    let base: ClaudeCLI
    func account() async throws -> ClaudeAccount { try await base.account() }
    func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
        var request = request
        request.timeout = .milliseconds(200)
        return base.stream(request)
    }
    func prepare(_ request: AssistantRequest) {}
    func stopWaiting() {}
    var lookups: Set<LookupKind> { base.lookups }
    var canLookUp: Bool { true }
    func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { .init() }
}

/// A real call of over an hour had more than 20 answers and 20 lookups fail, mostly because they took too long.
@MainActor
struct SlowCallTests {
    /// Far enough apart that each question is one of its own.
    private func question(_ number: Int) -> TranscriptLine {
        .init(speaker: .them, time: Date() + Double(number) * 60, text: "What did we agree with Dana on pricing for phase \(number)?")
    }

    /// Before there was a pause this sent 47 requests, and no failed lookup counted.
    @Test func aSlowClaudeIsLeftAloneAfterAWhile() async throws {
        let fake = try FakeClaude("exec sleep 60")
        var configuration = CallNotes.Configuration(language: .english, userName: "Noa", interval: .seconds(1))
        configuration.lookups = [.accounts, .web]
        let call = CallNotes(assistant: Hurried(base: fake.cli), configuration: configuration)
        (call.lookups.settling, call.lookups.matterInterval) = (.milliseconds(10), 0.3)
        call.start()
        for number in 0..<25 {
            call.add(question(number))
            try await Task.sleep(for: .milliseconds(200))
        }
        #expect(call.pause?.error == .timedOut && call.pause?.isOnlyLookups == false)
        #expect(fake.runs <= 12)  // Three of each kind of model at most, and what was on its way.
        #expect(call.lookups.automaticCount > 0)
        let before = fake.runs
        call.answerNow("What next?")
        #expect(await eventually { fake.runs == before + 1 })
        #expect(await eventually { if case .failed = call.answers.last?.state { true } else { false } })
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
