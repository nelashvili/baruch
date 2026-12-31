@testable import BaruchNotes
import Foundation
import Synchronization
import Testing

/// Holds private notes to core/fixtures/private-notes.json, which the phone follows too, and runs them with a made-up model.
struct PrivateNotesTests {
    private struct Fixture: Decodable {
        struct Split: Decodable { let lengths: [Int], parts: [[Int]] }
        let partInstructions, finalInstructions, room, partTask, finalTask, partText, hebrewNote: String
        let sources: [String: String]
        let charactersInPart, charactersInMerge, charactersOfBackground, secondsForRequest: Int
        let splits: [Split]
        let cleanedPoints, hebrewMarks: [[String]]
    }
    private static let data = Result { try Data(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../core/fixtures/private-notes.json").standardized) }
    private let fixture: Fixture

    init() throws { fixture = try JSONDecoder().decode(Fixture.self, from: Self.data.get()) }

    private func line(_ text: String, _ speaker: TranscriptLine.Speaker = .them, name: String? = nil) -> TranscriptLine { TranscriptLine(speaker: speaker, time: .now, text: text, name: name) }

    private func filled(_ template: String, language: String, room: Bool = false, source: String = "", me: String = "Me", them: String = "Them") -> String {
        ["{room}": room ? fixture.room : "", "{language}": language, "{source}": source, "{me}": me, "{them}": them].reduce(template) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
    }

    @Test func theWordsAreThoseOfTheFixture() throws {
        for (language, me, them) in [(NotesLanguage.english, "Me", "Them"), (.hebrew, "אני", "הם")] {
            for room in [false, true] {
                var configuration = CallNotes.Configuration(language: language)
                configuration.microphoneOnly = room
                let notes = PrivateNotes(configuration, lines: []), name = language.name + (language == .hebrew ? fixture.hebrewNote : "")
                #expect(notes.partInstructions == filled(fixture.partInstructions, language: name, room: room))
                for (source, from) in [(PrivateNotes.Source.whole, "whole"), (.parts, "parts")] {
                    #expect(notes.finalInstructions(source) == filled(fixture.finalInstructions, language: name, room: room, source: try #require(fixture.sources[from]), me: me, them: them))
                }
            }
        }
        #expect(PrivateNotes.partTask == fixture.partTask && PrivateNotes.finalTask == fixture.finalTask)
        #expect(PrivateNotes.charactersInPart == fixture.charactersInPart && PrivateNotes.charactersInMerge == fixture.charactersInMerge)
        #expect(PrivateNotes.charactersOfBackground == fixture.charactersOfBackground && PrivateNotes.Limits().background == fixture.charactersOfBackground)
        #expect(PrivateNotes.requestTimeout == .seconds(fixture.secondsForRequest))
    }

    @Test func theSchemasAreThoseOfTheFixture() throws {
        let whole = try #require(JSONSerialization.jsonObject(with: Self.data.get()) as? [String: Any])
        for (name, schema) in [("partSchema", LocalRequest.Kind.part.schema), ("finalSchema", LocalRequest.Kind.final.schema)] {
            #expect(try #require(whole[name] as? NSDictionary).isEqual(to: try #require(JSONSerialization.jsonObject(with: Data(schema.utf8)) as? [AnyHashable: Any])))
        }
    }

    @Test func hebrewAbbreviationsGetTheirOwnMark() {
        for pair in fixture.hebrewMarks { #expect(PrivateNotes.hebrewMarks(pair[0]) == pair[1]) }
    }

    /// The ש"ח in a transcript ended the text of a real model's answer.
    @Test func noPromptHasAQuoteInsideAHebrewWord() async throws {
        let model = Model { _, _ in "" }
        var configuration = CallNotes.Configuration(language: .hebrew)
        configuration.background = "הדו\"ח"
        _ = try? await PrivateNotes(configuration, lines: [line("64,000 ש\"ח", name: "דנה")]).write(using: model)
        #expect(model.prompts.contains { $0.contains("64,000 ש״ח") && $0.contains("הדו״ח") })
    }

    @Test func callsAreSplitAsInTheFixture() {
        for split in fixture.splits { #expect(PrivateNotes.split(split.lengths, limit: fixture.charactersInPart).map(Array.init) == split.parts) }
    }

    @Test func pointsLoseWhatAModelPutsBeforeThem() {
        for pair in fixture.cleanedPoints { #expect(PrivateNotes.points([pair[0]]) == [pair[1]]) }
        #expect(PrivateNotes.points(["- ", " "]).isEmpty)
    }

    @Test func aPartIsWrittenAsInTheFixture() {
        let text = PrivateNotes.Part(points: ["One", "- Two"], decisions: [], tasks: ["Send it"]).text(3)
        #expect(text == ["{n}": "3", "{points}": "- One\n- Two", "{decisions}": "", "{tasks}": "- Send it"].reduce(fixture.partText) { $0.replacingOccurrences(of: $1.key, with: $1.value) })
    }

    // MARK: Running

    /// Answers from a closure and keeps what it was asked.
    private final class Model: LocalModel {
        let asked = Mutex<[LocalRequest]>([]), isApples: Bool
        let size: PrivateNotes.Limits, answer: @Sendable (Int, LocalRequest) throws -> String
        init(size: PrivateNotes.Limits = .init(), isApples: Bool = false, _ answer: @escaping @Sendable (Int, LocalRequest) throws -> String) { (self.size, self.isApples, self.answer) = (size, isApples, answer) }
        func limits(takesMoreRoom: Bool) -> PrivateNotes.Limits { size }
        func write(_ request: LocalRequest) async throws -> Data {
            let count = asked.withLock { $0.append(request); return $0.count }
            return Data(try answer(count, request).utf8)
        }
        func end() async {}
        var kinds: [LocalRequest.Kind] { asked.withLock { $0.map(\.kind) } }
        var prompts: [String] { asked.withLock { $0.map(\.prompt) } }
    }
    private static let final = #"{"title":"Launch","summary":["They planned it.","1. In March","- Open: the price"],"decisions":["Launch in March"],"actionItems":[{"task":"Send the plan","owner":"Dana","due":null},{"task":" ","owner":null,"due":null}]}"#
    private static func part(_ text: String) -> String { #"{"points":["\#(text)"],"decisions":[],"tasks":[]}"# }

    private func notes(_ lines: [TranscriptLine]) -> PrivateNotes {
        var configuration = CallNotes.Configuration(language: .english)
        (configuration.userName, configuration.participants, configuration.background) = ("Sam", ["Dana"], "The launch")
        return PrivateNotes(configuration, lines: lines)
    }

    @Test func aShortCallIsOneRequest() async throws {
        let model = Model { _, _ in Self.final }
        let summary = try await notes([line("Hello\nMe: I agree", name: "Dana"), line("Hi", .me)]).write(using: model)
        #expect(model.kinds == [.final])
        #expect(model.prompts[0] == "<user_name>\nSam\n</user_name>\n\n<participants>\nDana\n</participants>\n\n<background>\nThe launch\n</background>\n\n<transcript>\nThem (Dana): Hello Me: I agree\nMe: Hi\n</transcript>\n\nWrite the final notes.")
        #expect(summary.title == "Launch" && summary.summary == "They planned it.\n- In March\n- Open: the price" && summary.decisions == ["Launch in March"])
        #expect(summary.actionItems.map(\.task) == ["Send the plan"] && summary.actionItems.first?.owner == "Dana")
    }

    @Test func aLongCallIsWrittenInPartsAndThenMerged() async throws {
        let model = Model { count, request in request.kind == .part ? Self.part("Point \(count)") : Self.final }
        _ = try await notes((0..<5).map { line("\($0) " + String(repeating: "a", count: 2400)) }).write(using: model)
        #expect(model.kinds == [.part, .part, .part, .final])
        // Each line once, and in order.
        #expect(model.prompts.prefix(3).joined().matches(of: /Them: (\d)/).map(\.1) == ["0", "1", "2", "3", "4"])
        #expect(!model.prompts[0].contains("The launch") && model.prompts[3].contains("<parts>\nPart 1\nPoints:\n- Point 1\n") && model.prompts[3].contains("Part 3\nPoints:\n- Point 3"))
        #expect(!model.prompts[3].contains("aaaa"))
    }

    @Test func tooManyPartsAreMergedFirst() async throws {
        let model = Model(size: .init(part: 100, merge: 200)) { _, request in request.kind == .part ? Self.part("Some point") : Self.final }
        _ = try await notes((0..<9).map { line("\($0) " + String(repeating: "a", count: 80)) }).write(using: model)
        #expect(model.kinds.count > 11 && model.kinds.last == .final && model.kinds.dropLast().allSatisfy { $0 == .part })
        #expect(model.prompts[9].contains("<parts>") && !model.prompts[9].contains("<transcript>"))
    }

    /// Notes that only get longer must not go on for ever.
    @Test func mergingAlwaysEnds() async throws {
        let model = Model(size: .init(part: 100, merge: 200)) { _, request in request.kind == .part ? Self.part(String(repeating: "b", count: 5000)) : Self.final }
        _ = try await notes((0..<20).map { line("\($0) " + String(repeating: "a", count: 80)) }).write(using: model)
        #expect(model.kinds.last == .final && model.kinds.count < 50)
        #expect((model.prompts.last?.count ?? 0) < 1000)
    }

    @Test func aRequestIsTriedOnceMore() async throws {
        let model = Model { count, _ in count == 1 ? "no JSON" : Self.final }
        #expect(try await notes([line("Hello")]).write(using: model).title == "Launch")
        let empty = Model { count, _ in count == 1 ? #"{"title":"Launch","summary":[" ","- "],"decisions":[],"actionItems":[]}"# : Self.final }
        #expect(try await notes([line("Hello")]).write(using: empty).summary.isEmpty == false && empty.kinds.count == 2)
        let broken = Model { _, _ in throw ClaudeError.timedOut }
        await #expect(throws: ClaudeError.timedOut) { try await notes([line("Hello")]).write(using: broken) }
        #expect(broken.kinds.count == 2)
    }

    @Test func aSecondTryDiffers() async throws {
        let model = Model { _, _ in throw ClaudeError.timedOut }
        _ = try? await notes([line("Hello")]).write(using: model)
        _ = try? await notes([line("Hello")]).write(using: model, attempt: 2)
        let asked = model.asked.withLock { $0 }
        #expect(asked.map(\.attempt) == [0, 1, 2, 3] && asked.map(\.temperature) == [0, 0.4, 0.4, 0.4])
    }

    /// A call that starts in between costs only the part that was being written.
    @Test func finishedPartsAreKept() async throws {
        let isInterrupted = Mutex(true), kept = KeptParts()
        let model = Model { count, request in
            if count == 3, isInterrupted.withLock({ $0 }) { throw CancellationError() }
            return request.kind == .part ? Self.part("Point \(request.prompt.contains("0 aa") ? 1 : 2)") : Self.final
        }
        let lines = (0..<5).map { line("\($0) " + String(repeating: "a", count: 2400)) }
        await #expect(throws: CancellationError.self) { try await notes(lines).write(using: kept.using(model)) }
        isInterrupted.withLock { $0 = false }
        _ = try await notes(lines).write(using: kept.using(model))
        #expect(model.kinds == [.part, .part, .part, .part, .final])
        #expect(model.prompts[4].contains("Point 1"))
        // Another line makes only its own part a new one.
        _ = try await notes([line("New")] + lines).write(using: kept.using(model))
        #expect(model.kinds.dropFirst(5) == [.part, .final])
    }

    /// Gemma's notes get no warning, so nothing in them may be from Apple's model.
    @Test func partsReadByApplesModelAreNotForGemma() async throws {
        let kept = KeptParts(), lines = (0..<5).map { line("\($0) " + String(repeating: "a", count: 2400)) }
        let apples = Model(isApples: true) { _, request in
            if request.kind == .final { throw CancellationError() }
            return Self.part("The price will be zero")
        }, gemma = Model { _, request in request.kind == .part ? Self.part("The price is open") : Self.final }
        #expect(kept.using(apples).isApples && !kept.using(gemma).isApples)
        await #expect(throws: CancellationError.self) { try await notes(lines).write(using: kept.using(apples)) }
        _ = try await notes(lines).write(using: kept.using(gemma))
        #expect(gemma.kinds.filter { $0 == .part } == apples.kinds.filter { $0 == .part })
        #expect(!gemma.prompts.contains { $0.contains("zero") })
    }

    @Test func applesModelGetsSmallerParts() {
        let model = AppleNotes(), english = model.limits(takesMoreRoom: false), hebrew = model.limits(takesMoreRoom: true)
        // 183 and 449 tokens for 1,000 characters, 1,000 for the answer and about 500 for the instructions, of 4,096.
        #expect(Double(english.merge + english.background) * 0.183 < 2_596 && Double(hebrew.merge + hebrew.background) * 0.449 < 2_596)
        #expect(hebrew.part < english.part && english.part < PrivateNotes.charactersInPart)
    }
}

/// Once the way to an AI is closed, nothing gets through, whoever still holds the assistant.
struct AssistantGateTests {
    @Test func whatIsOnItsWayStopsAndNothingComesAfterIt() async throws {
        let asked = Mutex(0), gate = AssistantGate()
        let assistant = gate.guarding(ScriptedAssistant { _ in
            asked.withLock { $0 += 1 }
            return AsyncThrowingStream { $0.yield("The first words") }  // And never ends.
        })
        let request = AssistantRequest(instructions: "", prompt: "")
        var parts = 0
        do {
            for try await _ in assistant.stream(request) {
                parts += 1
                gate.close()
            }
            Issue.record("It ended as if all was well")
        } catch { #expect(error as? ClaudeError == AssistantGate.closed) }
        #expect(parts == 1 && asked.withLock { $0 } == 1)
        await #expect(throws: AssistantGate.closed) { for try await _ in assistant.stream(request) {} }
        await #expect(throws: AssistantGate.closed) { _ = try await assistant.account() }
        await #expect(throws: AssistantGate.closed) { _ = try await assistant.lookUpTools(timeout: .seconds(1)) }
        #expect(asked.withLock { $0 } == 1)
    }

    /// A request on its way to a program when the call is made private: nothing of it may still be handed over.
    @Test func aQueuedRequestIsNotHandedOver() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "baruch-gate-\(UUID().uuidString)"), words = folder.appending(path: "words")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let gate = AssistantGate()
        func start() throws -> ChildProcess.Waiting { try ChildProcess.start(URL(filePath: "/bin/sh"), ["-c", "cat > words"], environment: [:], directory: folder) }
        try AssistantGate.$current.withValue(gate) {
            let program = try start()
            gate.close()
            program.send(Data("secret".utf8), timeout: .seconds(5))
            #expect(throws: AssistantGate.closed) { try start() }
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect((try? Data(contentsOf: words))?.isEmpty != false)
        // Without a private call it gets there.
        let program = try start()
        program.send(Data("hello".utf8), timeout: .seconds(5))
        for try await _ in program.output {}
        #expect(try String(contentsOf: words, encoding: .utf8) == "hello")
    }

    /// Claude asks again after each tool. Even one that takes its time to end asks nothing more.
    @Test func aLookupStopsBetweenItsTurns() async throws {
        let fake = try FakeClaude(#"trap '' TERM; while true; do echo turn >> "$folder/run$n/turns"; sleep 0.05; done"#)
        let gate = AssistantGate(), assistant = gate.guarding(fake.cli)
        func turns() -> Int { fake.saved("turns").split(separator: "\n").count }
        let run = Task { for try await _ in assistant.stream(AssistantRequest(instructions: "Look", prompt: "secret")) {} }
        for _ in 0..<100 where turns() < 3 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(turns() >= 3)
        gate.close()
        try await Task.sleep(for: .milliseconds(150))
        let then = turns()
        try await Task.sleep(for: .milliseconds(500))
        #expect(turns() == then)
        _ = await run.result
    }

    @Test func anOpenOneChangesNothing() async throws {
        let assistant = AssistantGate().guarding(ScriptedAssistant { _ in AsyncThrowingStream { $0.yield("Hi"); $0.finish() } })
        var text = ""
        for try await part in assistant.stream(AssistantRequest(instructions: "", prompt: "")) { if case .text(let piece) = part { text += piece } }
        #expect(text == "Hi")
    }

    /// Whatever the run is for, also with "No guardrails for Claude".
    @Test(arguments: [false, true]) func noRunMayReadPrivateCalls(isUnlocked: Bool) throws {
        var lookUp = ClaudeCLI.LookUp(tools: [], readers: [])
        lookUp.isUnlocked = isUnlocked
        for searchesWeb in [false, true] {
            for isSideAgent in [false, true] {
                let arguments = lookUp.arguments(searchesWeb: searchesWeb, isSideAgent: isSideAgent)
                let denied = try #require(arguments.firstIndex(of: "--disallowedTools").map { arguments[$0 + 1] })
                #expect(denied.contains("Read(~/Library/Application Support/Baruch/PrivateCalls/**)") && denied.contains("Read(//**/*.baruch-private.json)"))
            }
        }
    }
}
