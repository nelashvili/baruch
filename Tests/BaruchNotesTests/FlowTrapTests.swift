import BaruchBlood
import Foundation
import Testing
@testable import BaruchNotes

/// Real traps in the core in the middle of a call, and that nobody notices.
@MainActor @Suite(.enabled(if: usesBlood))
struct FlowTrapTests {
    /// Which events meet a core that traps, and when.
    final class Traps {
        enum When { case before, whileSaving }
        var when = When.before
        /// Also the core that takes over traps on it, so Swift has to go on.
        var isEach = false
        var hits: (NotesFlow.Event) -> Bool
        private(set) var count = 0, made = 0
        /// How many of them the core reported.
        fileprivate(set) var real = 0

        init(_ hits: @escaping (NotesFlow.Event) -> Bool) { self.hits = hits }

        var make: KeptNotesFlow.Make {
            { settings, saved in
                self.made += 1
                return try saved.map { try Trapping(self, saved: $0) } ?? Trapping(self, settings: settings)
            }
        }

        fileprivate var last: [UInt8]?
        fileprivate func shouldTrap(_ told: [UInt8]) throws -> Bool {
            let event = try Unpacker.read(told) { try NotesFlowTold(from: &$0) }.event
            // The one that takes over gets the same event right after.
            if !isEach, last == told {
                last = nil
                return false
            }
            guard hits(event) else { return false }
            (last, count) = (told, count + 1)
            return true
        }
    }

    private final class Trapping: BloodFlow {
        private let traps: Traps
        private var trapsNext = false

        init(_ traps: Traps, settings: [UInt8]) throws { self.traps = traps; try super.init(.notes, settings: settings) }
        init(_ traps: Traps, saved: [UInt8]) throws { self.traps = traps; try super.init(.notes, saved: saved) }

        override func step(_ told: [UInt8]) throws -> [UInt8] {
            guard try traps.shouldTrap(told) else { return try super.step(told) }
            if traps.when == .whileSaving {
                trapsNext = true
                return try super.step(told)
            }
            try trap()
            return []
        }

        override func saved() throws -> [UInt8] {
            if trapsNext { try trap() }
            return try super.saved()
        }

        /// A time beyond the last one there is, plus an interval: the core stops on the overflow, as it would on a mistake of its own.
        private func trap() throws {
            let end = NotesFlow.Moment(ms: .max, date: 0)
            let steps: [NotesFlow.Event] = [.start, .leaveFinal, .finish(retryAfter: 1)] + (1...400).map { .failed(request: $0, .mayPass) }
            do { for event in steps { _ = try super.step(Packer.bytes(of: NotesFlowTold(event, at: end))) } } catch let error as CoreTrap {
                traps.real += 1
                throw error
            }
            // A call that is over and in which nobody spoke adds up nothing.
            throw CoreError.noHandle
        }
    }

    private func call(_ ai: HeldAssistant, _ traps: Traps, _ configuration: CallNotes.Configuration = .init(language: .english, userName: "Noa")) -> CallNotes {
        var configuration = configuration
        configuration.hintInterval = .milliseconds(1)
        let call = CallNotes(assistant: ai, configuration: configuration, core: traps.make)
        call.finalNotesWait = .milliseconds(1)
        return call
    }
    private func line(_ speaker: TranscriptLine.Speaker, _ text: String, at seconds: Double) -> TranscriptLine { .init(speaker: speaker, time: Date(timeIntervalSince1970: seconds), text: text) }

    /// Each of these with a core that is replaced, and with one that never works again; and with a trap before the event, or after it but before its
    /// state was saved.
    nonisolated static let ways: [(isEach: Bool, isWhileSaving: Bool)] = [(false, false), (true, false), (false, true), (true, true)]
    private func traps(_ way: (isEach: Bool, isWhileSaving: Bool), _ hits: @escaping (NotesFlow.Event) -> Bool) -> Traps {
        let traps = Traps(hits)
        (traps.isEach, traps.when) = (way.isEach, way.isWhileSaving ? .whileSaving : .before)
        return traps
    }

    /// What it saves can't be read, and then it fails for good.
    private final class Forgetful: BloodFlow {
        var fails = false
        override func step(_ told: [UInt8]) throws -> [UInt8] { if fails { throw CoreError.noHandle } else { try super.step(told) } }
        override func saved() throws -> [UInt8] { [1, 2, 3] }
    }

    @Test func notesOfNothingAreNeverTheFinalOnes() async throws {
        var core: Forgetful?
        let call = CallNotes(assistant: HeldAssistant(), configuration: .init(language: .english)) { settings, saved in
            if let saved { return try BloodFlow(.notes, saved: saved) }
            let made = try Forgetful(.notes, settings: settings)
            core = made
            return made
        }
        let said = line(.them, "We launch in May.", at: 1)
        call.add(said)
        #expect(call.covers([said.id]) && !call.covers([said.id, UUID()]))
        try #require(core).fails = true
        call.end()
        #expect(call.isInSwift && !call.covers([said.id]))
        await #expect(throws: ClaudeError.wrongFormat) { try await call.finish() }
    }

    @Test func theTrapIsReal() throws {
        let traps = Traps { _ in true }
        let core = try traps.make(Packer.bytes(of: NotesFlow.Settings.standard), nil)
        let tick = Packer.bytes(of: NotesFlowTold(.tick, at: .init(ms: 0, date: 0)))
        let error = #expect(throws: CoreTrap.self) { try core.step(tick) }
        #expect(error?.code != 0)
        // The handle it happened on is gone, and a new one works.
        #expect(throws: CoreError.self) { try core.step(tick) }
        #expect(try !KeptNotesFlow.core(Packer.bytes(of: NotesFlow.Settings.standard), nil).step(tick).isEmpty)
    }

    @Test(arguments: ways) func anAnswerGoesOnWhereItWas(way: (isEach: Bool, isWhileSaving: Bool)) async throws {
        let ai = HeldAssistant()
        let traps = traps(way) { if case .wrote = $0 { true } else if case .replied = $0 { true } else { false } }
        let call = call(ai, traps)
        call.stopTheClock()
        call.add(line(.them, "How long have you worked there?", at: 1))
        let asked = try await ai.next(.answer)
        asked.write("Six years")
        #expect(await eventually { call.answers.first?.text == "Six years" })
        let id = call.answers.first?.id
        #expect(traps.count > 0 && call.currentAnswerID == id && call.answers.first?.state == .writing)
        asked.write(", in insurance")
        #expect(await eventually { call.answers.first?.text == "Six years, in insurance" })
        asked.reply("Six years, in insurance.")
        #expect(await eventually { call.answers.first?.state == .done })
        #expect(call.answers.map(\.text) == ["Six years, in insurance."] && call.answers.first?.id == id && call.currentAnswerID == id && call.usage.calls == 1)
        // It is the same question that goes on, and the reply was the only one asked for.
        call.add(line(.them, "And where was that exactly?", at: 3))
        try await ai.next(.answer, 2).reply("In Haifa, for six years.")
        #expect(await eventually { call.answers.first?.text == "In Haifa, for six years." })
        #expect(call.answers.map(\.id) == [id] && ai.asked().count == 2 && !ai.asked().contains { $0.wasCancelled })
        #expect(traps.real == traps.count && traps.count >= (way.isEach ? 2 : 4) && call.isInSwift == way.isEach)
        call.cancel()
    }

    @Test(arguments: ways) func anUpdateIsTakenOnceWithItsMemory(way: (isEach: Bool, isWhileSaving: Bool)) async throws {
        let ai = HeldAssistant()
        let traps = traps(way) { if case .notesCame = $0 { true } else if case .renamed = $0 { true } else { false } }
        let call = call(ai, traps)
        call.add(line(.them, "The first thing was the beta.", at: 1))
        let update = Task { await call.updateNotes() }
        let notes = try await ai.next(.notes)
        call.rename(.init(was: "Speaker 2", name: "Dana"))
        notes.reply(json: #"{"summary":"Speaker 2 spoke.","decisions":["Beta first"],"followUps":[],"memory":["Speaker 2: beta first"]}"#)
        await update.value
        #expect(traps.count > 0 && traps.real == traps.count && !call.isUpdatingNotes && call.notesError == nil)
        #expect(call.notes.summary == "Dana spoke." && call.notes.decisions == ["Beta first"])
        await call.updateNotes()
        #expect(ai.asked(.notes).count == 1)  // Those lines are in the notes.
        call.add(line(.them, "The second thing was the price.", at: 20))
        let second = Task { await call.updateNotes() }
        let prompt = try await ai.next(.notes, 2).request.prompt
        #expect(prompt.contains("Dana: beta first") && prompt.contains("The second thing was the price."))
        ai.open(.notes)?.fail()
        await second.value
        #expect(call.notesError != nil && call.notes.summary == "Dana spoke." && call.isInSwift == way.isEach)
        call.cancel()
    }

    @Test(arguments: ways) func theFinalNotesAreWrittenOnce(way: (isEach: Bool, isWhileSaving: Bool)) async throws {
        // The end of the live work, the reply, a failure, and the wait after it.
        for event in 0..<4 {
            let ai = HeldAssistant()
            let traps = traps(way) {
                switch $0 {
                case .finish: event == 0
                case .finalCame: event == 1
                case .failed: event == 2
                case .tick: event == 3
                default: false
                }
            }
            let call = call(ai, traps)
            call.add(line(.them, "We ship it in May.", at: 1))
            let final = Task { try await call.finish() }
            if event >= 2 { try await ai.next(.finalNotes).fail(ClaudeError.timedOut) }
            try await ai.next(.finalNotes, event >= 2 ? 2 : 1).reply(json: #"{"title":"Plan","summary":"It ships in May.","decisions":["May"],"actionItems":[]}"#)
            #expect(try await final.value.summary == "It ships in May.")
            #expect(traps.count > 0 && traps.real == traps.count && call.isInSwift == way.isEach, "event \(event)")
            #expect(ai.asked(.finalNotes).count == (event >= 2 ? 2 : 1) && !ai.asked().contains { $0.wasCancelled }, "event \(event)")
            if event == 1 {
                // Asked for again they are written again, once.
                let again = Task { try await call.finish() }
                try await ai.next(.finalNotes, 2).reply(json: #"{"summary":"Again.","decisions":[],"actionItems":[]}"#)
                #expect(try await again.value.summary == "Again." && ai.asked(.finalNotes).count == 2)
            }
        }
    }

    @Test func aTrapOnEveryEventChangesNothing() {
        for way in Self.ways {
            for seed in 0..<40 as Range<UInt64> {
                var random = Recorded.Seeded(state: seed)
                let script = FlowScript.random(&random, steps: 60)
                let traps = traps(way) { _ in true }
                #expect(script.played(traps.make) == script.played(), "seed \(seed), \(way)")
                #expect(traps.count > 0 && (way.isEach || traps.made > script.steps.count))
            }
        }
    }

    @Test func aCoreThatCantBeMadeLeavesItToSwift() async throws {
        let ai = HeldAssistant()
        let call = CallNotes(assistant: ai, configuration: .init(language: .english), core: { _, _ in throw CoreError.noHandle })
        call.answerNow("What next?")
        try await ai.next(.answer).reply("Say this.")
        #expect(await eventually { call.answers.first?.text == "Say this." } && call.isInSwift)
        call.cancel()
    }
}
