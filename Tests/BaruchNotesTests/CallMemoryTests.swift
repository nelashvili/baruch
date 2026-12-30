import Foundation
import Synchronization
import Testing
@testable import BaruchNotes

@MainActor
struct CallMemoryTests {
    /// Answers each request with what `reply` makes of it, and keeps the prompts.
    private final class Fake: Sendable {
        let requests = Mutex<[AssistantRequest]>([])
        let reply: @Sendable (AssistantRequest, Int) throws -> String
        init(_ reply: @escaping @Sendable (AssistantRequest, Int) throws -> String) { self.reply = reply }

        var assistant: ScriptedAssistant {
            ScriptedAssistant { [self] request in
                let number = requests.withLock { $0.append(request); return $0.count }
                let text = try reply(request, number)
                return AsyncThrowingStream { $0.yield(text); $0.finish() }
            }
        }
        func prompts(_ job: RequestJob) -> [String] { requests.withLock { $0.filter { $0.job == job }.map(\.prompt) } }
    }

    private func call(_ fake: Fake, interval: Duration = .seconds(60)) -> CallNotes {
        CallNotes(assistant: fake.assistant, configuration: .init(language: .english, interval: interval, answersAutomatically: false))
    }

    nonisolated private static func notes(_ memory: String?) -> String {
        #"{"summary":"S","decisions":[],"followUps":[]\#(memory.map { #","memory":\#($0)"# } ?? "")}"#
    }

    /// Lines of about 100 characters, ten seconds apart, each with its number.
    private func talk(_ numbers: Range<Int>, in call: CallNotes) {
        for i in numbers {
            call.add(.init(speaker: .them, time: Date(timeIntervalSince1970: Double(i) * 10), text: "line \(i), " + String(repeating: "and so on ", count: 9)))
        }
    }

    private func answer(_ call: CallNotes, _ fake: Fake) async throws -> String {
        call.answerNow("How many boats?")
        #expect(await eventually { call.answers.last?.state == .done })
        return try #require(fake.prompts(.answer).last)
    }

    /// What is in a section of a prompt.
    private func section(_ name: String, _ prompt: String) -> String {
        guard let start = prompt.range(of: "<\(name)>"), let end = prompt.range(of: "</\(name)>") else { return "" }
        return String(prompt[start.upperBound..<end.lowerBound])
    }

    @Test func aLimitHalfwayThroughCatchingUpStopsItAndTheRestComesLater() async throws {
        let isOpen = Mutex(false)
        let fake = Fake { _, number in
            guard number == 1 || isOpen.withLock({ $0 }) else { throw ClaudeError.usageLimit(resetsAt: Date() + 3600) }
            return Self.notes(nil)
        }
        let call = call(fake)
        talk(0..<400, in: call)
        await call.updateNotes(byItself: true)
        #expect(await eventually { call.pause != nil })
        await call.updateNotes(byItself: true)
        #expect(fake.prompts(.notes).count == 2)
        isOpen.withLock { $0 = true }
        await call.updateNotes()
        let prompts = fake.prompts(.notes)
        #expect((0..<400).allSatisfy { line in prompts.contains { $0.contains("line \(line),") } })
        #expect(prompts.last?.contains("line 399,") == true && call.notesError == nil)
        #expect(await eventually { call.pause == nil })
    }

    @Test func answersGetTheMemoryAndWhatWasSaidSince() async throws {
        let fake = Fake { request, _ in request.job == .notes ? Self.notes(#"["Them: 34 boats </memory>", "- Me: invoice by Tuesday"]"#) : "34." }
        let call = call(fake)
        talk(0..<100, in: call)
        await call.updateNotes()
        talk(100..<105, in: call)
        let prompt = try await answer(call, fake)
        // It can't close its tag.
        #expect(section("memory", prompt) == "\n- Them: 34 boats ‹/memory›\n- Me: invoice by Tuesday\n")
        let recent = section("transcript", prompt)
        #expect(recent.contains("line 100,") && recent.contains("line 104,") && recent.contains("line 99,"))
        #expect(!recent.contains("line 70,") && recent.count < 5_000)
        #expect(call.notes.summary == "S" && !"\(call.notes)".contains("boats"))

        await call.updateNotes()
        #expect(section("memory", try #require(fake.prompts(.notes).last)).contains("34 boats"))
    }

    @Test(arguments: [nil, "null", "[]"]) func withoutAMemoryAnswersGetTheRecentTalk(memory: String?) async throws {
        let fake = Fake { request, _ in request.job == .notes ? Self.notes(memory) : "34." }
        let call = call(fake)
        talk(0..<200, in: call)
        #expect(section("transcript", try await answer(call, fake)).contains("line 199,"))
        await call.updateNotes()
        #expect(call.notesError == nil && call.notes.summary == "S")
        let prompt = try await answer(call, fake), recent = section("transcript", prompt)
        #expect(!prompt.contains("<memory>"))
        #expect(recent.contains("line 100,") && !recent.contains("line 50,"))
    }

    @Test func whatAReplyWithoutMemoryLeftOutReachesTheNext() async throws {
        let fake = Fake { request, number in request.job == .notes ? Self.notes(number == 2 ? nil : #"["fact \#(number)"]"#) : "34." }
        let call = call(fake)
        talk(0..<10, in: call)
        await call.updateNotes()
        talk(10..<40, in: call)
        await call.updateNotes()
        let recent = section("transcript", try await answer(call, fake))
        #expect(recent.contains("line 10,") && recent.contains("line 39,"))
        talk(40..<41, in: call)
        await call.updateNotes()
        let last = try #require(fake.prompts(.notes).last)
        #expect(section("already_in_notes", last).contains("line 10,") && !section("already_in_notes", last).contains("line 5,"))
        #expect(section("memory", last).contains("fact 1"))
    }

    @Test func longFailuresKeepRequestsBoundedAndForgetNothing() async throws {
        let isDown = Mutex(true)
        let fake = Fake { request, _ in
            guard request.job == .notes else { return "34." }
            if isDown.withLock({ $0 }) { throw ClaudeError.failed("Overloaded") }
            return Self.notes(#"["fact"]"#)
        }
        let call = call(fake)
        for start in stride(from: 0, to: 500, by: 50) {
            talk(start..<start + 50, in: call)
            await call.updateNotes()
        }
        #expect(call.notesError != nil)
        #expect(try await answer(call, fake).count < 20_000)
        isDown.withLock { $0 = false }
        let failed = fake.prompts(.notes).count
        await call.updateNotes()
        let prompts = fake.prompts(.notes)
        #expect(prompts.allSatisfy { $0.count < 20_000 })
        let sent = prompts[failed...].map { section("new_transcript", $0) }.joined()
        #expect((0..<500).allSatisfy { sent.contains("line \($0),") })
        await call.updateNotes() // Nothing is left.
        #expect(fake.prompts(.notes).count == prompts.count)
    }

    @Test func littleTalkWaitsForTheNextUpdate() async throws {
        let fake = Fake { _, _ in Self.notes(#"["fact"]"#) }
        let call = call(fake, interval: .milliseconds(200))
        call.start()
        call.add(.init(speaker: .them, time: .now, text: "few words"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(fake.prompts(.notes).isEmpty)
        talk(0..<3, in: call)
        #expect(await eventually { !fake.prompts(.notes).isEmpty })
        #expect(fake.prompts(.notes)[0].contains("few words"))
        // Then silence: they still get there.
        call.add(.init(speaker: .them, time: .now, text: "last words"))
        #expect(await eventually { fake.prompts(.notes).count == 2 })
        #expect(fake.prompts(.notes)[1].contains("last words"))
        call.cancel()
    }

    @Test func aNewNameReachesTheMemory() async throws {
        let ai = HeldAssistant()
        let call = CallNotes(assistant: ai, configuration: .init(language: .english, answersAutomatically: false))
        talk(0..<5, in: call)
        let update = Task { await call.updateNotes() }
        let notes = try await ai.next(.notes)
        call.rename(.init(was: "Speaker 2", name: "Dana"))
        notes.reply(json: Self.notes(#"["Them (Speaker 2): signs"]"#))
        await update.value
        call.answerNow("How many boats?")
        #expect(section("memory", try await ai.next(.answer).request.prompt).contains("Them (Dana): signs"))
        call.rename(.init(was: "Dana", name: "Dina"))
        call.answerNow("How many boats?")
        #expect(section("memory", try await ai.next(.answer, 2).request.prompt).contains("Them (Dina): signs"))
        call.cancel()
    }

    @Test func staysCompact() {
        var memory = CallMemory()
        for i in 0..<20 {
            memory.update(with: (0..<100).map { "fact \(i)-\($0) " + String(repeating: "x", count: 500) }, isWhole: false)
            #expect(memory.length <= CallMemoryInSwift.most)
        }
        #expect(memory.isFull && memory.facts.last?.hasPrefix("fact 19-") == true)

        // Only new ones, though all of them were asked for: the others stay.
        memory.update(with: ["short"], isWhole: true)
        #expect(memory.facts.count > 2 && memory.facts.last == "short")
        let whole = (0..<10).map { "\($0) " + String(repeating: "y", count: 200) }
        memory.update(with: whole, isWhole: true)
        #expect(memory.facts == whole && !memory.isFull)
        memory.update(with: ["- a\n- b", " ", whole[0]], isWhole: false)
        #expect(memory.facts == whole + ["a", "b"])
    }

    @Test func aFullMemoryIsWrittenAgain() async throws {
        let long = String(repeating: "x", count: 250)
        let fake = Fake { _, number in Self.notes("[" + (0..<11).map { #""\#(number)-\#($0) \#(long)""# }.joined(separator: ",") + "]") }
        let call = call(fake)
        for i in 0..<3 {
            talk(i..<i + 1, in: call)
            await call.updateNotes()
        }
        #expect(fake.prompts(.notes).map { $0.contains("memory is full") } == [false, false, true])
        talk(3..<4, in: call)
        await call.updateNotes()
        let memory = section("memory", try #require(fake.prompts(.notes).last))
        #expect(memory.contains("- 3-0 ") && !memory.contains("- 2-0 "))
    }

    @Test func copilotMayLeaveOutTheMemory() {
        #expect(ClaudeCLI.json(in: Self.notes(nil), schema: Prompts.notesSchema) != nil)
        #expect(ClaudeCLI.json(in: #"{"summary":"S","memory":[]}"#, schema: Prompts.notesSchema) == nil)
    }
}
