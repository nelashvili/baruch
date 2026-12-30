import BaruchBlood
import Foundation
import Synchronization
import Testing
@testable import BaruchNotes

/// What is started before anything is asked, with programs that are only shell scripts.
@MainActor @Suite(.enabled(if: usesBlood))
struct ReadyProgramsTests {
    private func request(_ instructions: String = "Answer", _ prompt: String = "PRIVATE", job: RequestJob = .answer) -> AssistantRequest {
        AssistantRequest(instructions: instructions, prompt: prompt, isSmall: job == .translation || job == .lookupChoice, job: job)
    }
    private func pid(_ fake: FakeClaude, _ run: Int) -> pid_t? { pid_t(fake.saved("pid", run: run).trimmingCharacters(in: .whitespacesAndNewlines)) }
    private func isRunning(_ fake: FakeClaude, _ run: Int) -> Bool { pid(fake, run).map { kill($0, 0) == 0 } ?? false }
    /// Started, and with all of its command line written down.
    private func started(_ fake: FakeClaude, _ count: Int) async -> Bool { await eventually { fake.runs == count && !fake.saved("directory", run: count).isEmpty } }
    /// Those that wait, by the number of their run.
    private func waiting(_ fake: FakeClaude) -> [Int] { (1...max(fake.runs, 1)).filter { isRunning(fake, $0) && fake.saved("input", run: $0).isEmpty } }

    /// Replies once the test says so.
    private static let held = "while [ ! -e \"$folder/go\" ]; do sleep 0.02; done\n" + FakeClaude.result("Hi")

    @Test func theNextOneStartsWhileTheFirstIsStillAnswering() async throws {
        let fake = try FakeClaude(Self.held, keepsReady: true)
        fake.cli.prepare(request())
        fake.cli.prepare(request())  // One is enough.
        #expect(await started(fake, 1))
        #expect(await eventually { fake.cli.ready?.count == 1 })
        let first = Task { try await fake.cli.run(request("Answer", "PRIVATE 1")) }
        #expect(await started(fake, 2))
        #expect(await eventually { fake.saved("input").contains("PRIVATE 1") })
        // So a question that goes on finds one, before there was any reply.
        let second = Task { try await fake.cli.run(request("Answer", "PRIVATE 2")) }
        #expect(await started(fake, 3))
        #expect(await eventually { fake.saved("input", run: 2).contains("PRIVATE 2") } && !fake.saved("input", run: 2).contains("PRIVATE 1"))
        FileManager.default.createFile(atPath: fake.folder.appending(path: "go").path, contents: nil)
        #expect(try await first.value.text == "Hi")
        #expect(try await second.value.text == "Hi")
        #expect(waiting(fake) == [3])
        fake.cli.stopWaiting()
        #expect(await eventually { !isRunning(fake, 3) })
        // From then on none is started but for a request itself.
        fake.cli.prepare(request())
        #expect(try await fake.cli.run(request()).text == "Hi")
        #expect(fake.runs == 4 && fake.cli.ready?.count == 0)
    }

    @Test func fourWaitAtMostAndNothingIsSentToThem() async throws {
        let fake = try FakeClaude(FakeClaude.result("Hi"), keepsReady: true)
        fake.cli.prepare(request("Hints", job: .hints))
        fake.cli.prepare(request("To Hebrew", job: .translation))
        fake.cli.prepare(request("To English", job: .translation))
        fake.cli.prepare(request("Answer"))
        #expect(await started(fake, 4))
        fake.cli.prepareOnce(request("Choose", job: .lookupChoice))  // It matters more than a translation the other way.
        #expect(await started(fake, 5))
        #expect(await eventually { waiting(fake).count == 4 })
        let waits = waiting(fake).map { fake.saved("arguments", run: $0) }
        #expect(Set(waits.compactMap { all in ["Answer", "Hints", "To Hebrew", "To English", "Choose"].first { all.contains("\n\($0)\n") } }) == ["Answer", "Hints", "To Hebrew", "Choose"])
        #expect(waits.allSatisfy { !$0.contains("PRIVATE") })
        // Each serves only its own kind, and the kinds that nothing is kept for start their own.
        #expect(try await fake.cli.run(request("Choose", "PRIVATE", job: .lookupChoice)).text == "Hi")
        #expect(fake.saved("input", run: 5).contains("PRIVATE"))
        let before = fake.runs
        _ = try await fake.cli.run(request("Answer", "PRIVATE", job: .notes))
        #expect(await eventually { fake.runs > before && !fake.saved("input", run: 1).contains("PRIVATE") })
        fake.cli.stopWaiting()
        #expect(await eventually { waiting(fake).isEmpty })
        #expect((1...fake.runs).count { fake.saved("input", run: $0).contains("PRIVATE") } == 2)
    }

    @Test func anotherLanguageStopsTheOldOnes() async throws {
        let fake = try FakeClaude(FakeClaude.result("- One\\n- Two"), keepsReady: true)
        let call = CallNotes(assistant: fake.cli, configuration: .init(language: .english, keepsClaudeReady: true))
        call.start()
        #expect(await started(fake, 1))
        call.assistant.prepareToTranslate(from: .english, to: .hebrew)
        #expect(await started(fake, 2))
        call.spokenLanguage = .hebrew
        #expect(await started(fake, 3))
        #expect(await eventually { waiting(fake) == [3] })
        #expect(fake.saved("arguments", run: 3).contains(Prompts.answerInstructions(.hebrew, microphoneOnly: false)))
        call.answersAutomatically = false
        #expect(await eventually { waiting(fake).isEmpty })
        call.answersAutomatically = true
        #expect(await started(fake, 4))
        call.cancel()
    }

    @Test func theEndOfTheCallStopsThemAll() async throws {
        let fake = try FakeClaude(FakeClaude.result(#"- One\n- Two"#), keepsReady: true)
        let call = CallNotes(assistant: fake.cli, configuration: .init(language: .english, keepsClaudeReady: true))
        call.start()
        #expect(await started(fake, 1))
        call.answerNow("How would you design it?")
        #expect(await eventually { call.isFollowingHints && waiting(fake).count == 2 })  // One for the next answer and one for the hints.
        call.cancel()
        #expect(await eventually { waiting(fake).isEmpty && fake.cli.ready?.count == 0 })
        #expect((1...fake.runs).allSatisfy { !isRunning(fake, $0) })
    }

    @Test func oneThatStopsByItselfIsStartedAgainOnlyAfterFiveSeconds() async throws {
        let fake = try FakeClaude(FakeClaude.result("Hi"), keepsReady: true)
        fake.cli.prepare(request())
        #expect(await started(fake, 1))
        #expect(await eventually { fake.cli.ready?.count == 1 })
        let stopped = Date()
        kill(try #require(pid(fake, 1)), SIGKILL)
        #expect(await eventually { !isRunning(fake, 1) })
        fake.cli.prepare(request())  // Asking again doesn't make it sooner.
        #expect(await started(fake, 2))
        let began = try FileManager.default.attributesOfItem(atPath: fake.folder.appending(path: "run2/pid").path)[.creationDate] as? Date
        #expect(try #require(began).timeIntervalSince(stopped) >= 4.9)
        #expect(try await fake.cli.run(request()).text == "Hi")
        fake.cli.stopWaiting()
    }

    @Test func nothingIsStartedDuringAPause() async throws {
        let ai = HeldAssistant()
        let assistant = PausingAssistant(ai)
        func hitsTheLimit(_ number: Int, until: Date) async throws {
            let run = Task { try? await assistant.run(request()) }
            try await ai.next(.answer, number).fail(ClaudeError.usageLimit(resetsAt: until))
            _ = await run.value
        }
        try await hitsTheLimit(1, until: Date() + 3600)
        #expect(ai.left.withLock { $0 } == RequestJob.live)
        assistant.startOver()
        #expect(ai.left.withLock { $0 } == [])

        let fake = try FakeClaude(FakeClaude.result("Hi"), keepsReady: true)
        fake.cli.prepare(request())
        #expect(await started(fake, 1))
        #expect(await eventually { fake.cli.ready?.count == 1 })
        fake.cli.leaveAlone(RequestJob.live)
        #expect(try await fake.cli.run(request()).text == "Hi")
        #expect(fake.runs == 1 && fake.cli.ready?.count == 0)
        fake.cli.leaveAlone([])
        #expect(await started(fake, 2))
        fake.cli.stopWaiting()
    }

    @Test func aPauseThatIsOverStartsThemAgain() async throws {
        let ai = HeldAssistant()
        let assistant = PausingAssistant(ai)
        let run = Task { try? await assistant.run(request()) }
        try await ai.next(.answer, 1).fail(ClaudeError.usageLimit(resetsAt: Date() + 1))
        _ = await run.value
        #expect(assistant.pause != nil)
        #expect(await eventually { !assistant.isPaused(.answer) && ai.left.withLock { $0 }.isEmpty })
    }

    @Test func aModelThatIsMissingIsNoLongerWaitedWith() async throws {
        let fake = try FakeClaude(FakeClaude.result("Hi"), keepsReady: true)
        fake.cli.prepare(request())
        fake.cli.prepare(request("To Hebrew", job: .translation))
        #expect(await started(fake, 2))
        #expect(await eventually { waiting(fake).count == 2 })
        fake.cli.noLongerReady(with: fake.cli.model(for: request())!)
        #expect(await eventually { waiting(fake).count == 1 })
        #expect(fake.saved("arguments", run: try #require(waiting(fake).first)).contains("To Hebrew"))
        fake.cli.stopWaiting()
    }

    @Test(arguments: [ClaudeCLI.Provider.codex, .agy]) func othersKeepNone(provider: ClaudeCLI.Provider) async throws {
        let fake = try FakeClaude("exit 1", provider: provider, keepsReady: true)
        fake.cli.prepare(request())
        fake.cli.prepareOnce(request("Choose", job: .lookupChoice))
        #expect(fake.cli.ready == nil && fake.cli.readyCopilot == nil && fake.runs == 0)
    }

    @Test func copilotKeepsOneForAll() async throws {
        let fake = try FakeCopilot(FakeCopilot.answer("Hi"), keepsReady: true)
        for job in [RequestJob.hints, .answer, .translation] { fake.cli.prepare(request(job.rawValue, job: job)) }
        #expect(await eventually { fake.pid(run: fake.runs) != nil && fake.cli.readyCopilot?.count == 1 })
        let first = fake.runs
        #expect(try await fake.cli.run(request("Hints", job: .hints)).text == "Hi")
        #expect(await eventually { (1...fake.runs).contains { fake.saved("input", run: $0).contains("PRIVATE") } })
        #expect(await eventually { fake.runs == first + 1 && fake.pid(run: first + 1) != nil })
        // A lookup or an update of the notes leaves it for the next answer.
        _ = try await fake.cli.run(request("Notes", job: .notes))
        #expect(fake.runs == first + 2 && fake.saved("input", run: first + 1).isEmpty)
        let roots = (1...fake.runs).map(fake.root), pids = (1...fake.runs).compactMap(fake.pid)
        fake.cli.stopWaiting()
        #expect(await eventually { pids.allSatisfy { kill($0, 0) != 0 } && !roots.contains { FileManager.default.fileExists(atPath: $0) } })
    }

    // MARK: When the core fails

    private final class Failing: BloodReady {
        let after: Int
        private var count = 0
        init(after: Int) throws { self.after = after; try super.init(most: 4) }

        /// A real trap: a failure at the end of time, whose wait is beyond it.
        override func step(_ event: BloodReady.Event, at now: Int64) throws -> (actions: [Action], wakeAt: Int64?) {
            count += 1
            if count > after { for id in 1...20 { _ = try super.step(.failed(UInt64(id)), at: .max) } }
            return try super.step(event, at: now)
        }
    }

    @Test func afterATrapAllGoesOnAsBefore() async throws {
        var fake: FakeClaude? = try FakeClaude(FakeClaude.result("Hi"))
        var cli = try #require(fake?.cli)
        cli.ready = ReadyPrograms(most: 4) { _ in try Failing(after: 4) }
        cli.prepare(request())
        cli.prepare(request("Hints", job: .hints))
        #expect(await started(fake!, 2))
        #expect(await eventually { waiting(fake!).count == 2 })
        // The fifth event. Those that waited end, and the request starts its own.
        #expect(try await cli.run(request("Answer", "PRIVATE 1")).text == "Hi")
        #expect(cli.ready?.isWorking == false)
        #expect(await eventually { !isRunning(fake!, 1) && !isRunning(fake!, 2) })
        #expect(fake!.runs == 3 && fake!.saved("input", run: 1).isEmpty && fake!.saved("input", run: 2).isEmpty)
        // One waits again, in the old way.
        cli.prepare(request())
        #expect(await started(fake!, 4))
        #expect(try await cli.run(request("Answer", "PRIVATE 2")).text == "Hi")
        #expect(fake!.runs == 4)
        cli.stopWaiting()
        fake = nil
    }

    // MARK: What it is for

    /// Asks the same as `cli`, and keeps what was asked when.
    private struct Timed: Assistant {
        let cli: ClaudeCLI
        let asked: Mutexed
        final class Mutexed: Sendable { let all = Mutex<[(prompt: String, at: Date)]>([]) }
        func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
            asked.all.withLock { $0.append((request.prompt, Date())) }
            return cli.stream(request)
        }
        func account() async throws -> ClaudeAccount { throw ClaudeError.notInstalled }
        func prepare(_ request: AssistantRequest) { cli.prepare(request) }
        func prepareOnce(_ request: AssistantRequest) { cli.prepareOnce(request) }
        func letGo(of job: RequestJob) { cli.letGo(of: job) }
        func leaveAlone(_ jobs: Set<RequestJob>) { cli.leaveAlone(jobs) }
        func stopWaiting() { cli.stopWaiting() }
        var lookups: Set<LookupKind> { [.web] }
        var canLookUp: Bool { false }
        func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { throw ClaudeError.notInstalled }
        func modelName(for request: AssistantRequest) -> String? { cli.modelName(for: request) }
    }

    /// A question that goes on twice, a lookup and hints: how many requests had to wait for a program to start.
    private func coldStarts(keepsReady: Bool) async throws -> (cold: Int, of: Int) {
        // Slow enough that the question goes on while it is being answered.
        let reply = """
            sleep 0.4
            if grep -q '<just_said>' "$folder/run$n/input"; then
            \(FakeClaude.result(#"{\"kind\":\"none\",\"query\":\"\"}"#))
            else
            \(FakeClaude.result(#"- Ask how many\n- Cache it"#))
            fi
            """
        let fake = try FakeClaude(reply, keepsReady: keepsReady), asked = Timed.Mutexed()
        var configuration = CallNotes.Configuration(language: .english, keepsClaudeReady: true)
        configuration.lookups = [.web]
        configuration.hintInterval = .milliseconds(1)
        let call = CallNotes(assistant: Timed(cli: fake.cli, asked: asked), configuration: configuration)
        call.start()
        func rest() async throws { try await Task.sleep(for: .milliseconds(300)) }
        try await rest()
        var time = 0.0
        func say(_ speaker: TranscriptLine.Speaker, _ text: String) {
            time += 1
            call.add(.init(speaker: speaker, time: Date(timeIntervalSince1970: time), text: text))
        }
        say(.them, "How would you design a link shortener?")
        try await rest()
        say(.them, "And how many users could it have?")
        try await rest()
        say(.them, "What would it cost to run?")
        #expect(await eventually { call.answers.first?.state == .done && call.isFollowingHints && !call.lookups.isBusy })
        try await rest()
        say(.me, "I would first ask how many people use it every day.")
        #expect(await eventually { asked.all.withLock { $0.count } >= 5 && !call.isUpdatingHints })
        call.cancel()
        try await rest()
        let requests = asked.all.withLock { $0 }
        var cold = 0, served = 0
        for run in 1...fake.runs {
            // One that was called off before it got its input isn't counted.
            guard let line = try? JSONSerialization.jsonObject(with: Data(fake.saved("input", run: run).utf8)) as? [String: Any],
                  let content = (line["message"] as? [String: Any])?["content"] as? [[String: Any]], let text = content.first?["text"] as? String,
                  let at = requests.first(where: { $0.prompt == text })?.at,
                  let began = try? FileManager.default.attributesOfItem(atPath: fake.folder.appending(path: "run\(run)/pid").path)[.creationDate] as? Date else { continue }
            served += 1
            if began > at { cold += 1 }
        }
        return (cold, served)
    }

    @Test func fewerRequestsWaitForAProgramToStart() async throws {
        let before = try await coldStarts(keepsReady: false), after = try await coldStarts(keepsReady: true)
        print("Cold starts: \(before.cold) of \(before.of) before, \(after.cold) of \(after.of) now")
        #expect(after.cold < before.cold)
    }
}
