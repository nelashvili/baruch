import BaruchBlood
import BaruchCore
import BaruchNotes
import Foundation
import Synchronization
import Testing
@testable import BaruchKit

/// One made-up call for `LineTranslator`: what is said and asked, how much time goes by, and what the translator answers.
struct TranslationScript: Codable, Sendable {
    struct Step: Codable, Sendable {
        /// Begins anew, into this language or none.
        var start: String?
        /// Lines in these languages, all at once. They are called "line 1" and so on.
        var say: [String]?
        var isEarlier: Bool?
        var drop: [Int]?
        /// Places in `TranslationRun.questions`.
        var questions: [Int]?
        var recheck: Bool?
        var stop: Bool?
        /// Seconds.
        var wait: Double?
        /// The answer to the oldest question about a language that is open (or as many further).
        var answer: String?, place: Int?
        /// What comes for the text being translated: a translation, nothing or a failure.
        var reply: String?
        /// A translation comes for one that was called off.
        var late: Bool?
    }
    var name: String, steps: [Step]
}

/// A translator in the test's hands.
final class WaitingTranslator: Translating {
    struct Asked { var words: String, isText: Bool, isOpen = true, wasCancelled = false, status: CheckedContinuation<TranslationAvailability, Never>? = nil, text: CheckedContinuation<String, any Error>? = nil }
    private let state = Mutex([Asked]())
    var all: [Asked] { state.withLock { $0 } }

    // On the main actor, so that they are asked in the order in which they were sent.
    @MainActor func availability(from: Locale.Language, to: Locale.Language) async -> TranslationAvailability {
        await withCheckedContinuation { waits in state.withLock { $0.append(Asked(words: "about \(from.minimalIdentifier) to \(to.minimalIdentifier)", isText: false, status: waits)) } }
    }

    @MainActor func translate(_ text: String, from: Locale.Language, to: Locale.Language) async throws -> String {
        let id = Mutex<Int?>(nil)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waits in
                state.withLock {
                    id.withLock { [count = $0.count] in $0 = count }
                    $0.append(Asked(words: "\(text) from \(from.minimalIdentifier) to \(to.minimalIdentifier)", isText: true, text: waits))
                }
            }
        } onCancel: {
            // It goes on all the same, as one can that nobody waits for any more.
            if let id = id.withLock({ $0 }) { state.withLock { $0[id].wasCancelled = $0[id].isOpen } }
        }
    }

    private func close(_ isIt: (Asked) -> Bool, place: Int = 0) -> Asked? {
        state.withLock { all in
            let open = all.indices.filter { all[$0].isOpen && isIt(all[$0]) }
            guard !open.isEmpty else { return nil }
            let at = open[min(place, open.count - 1)]
            all[at].isOpen = false
            return all[at]
        }
    }
    func answer(_ status: TranslationAvailability, place: Int) { close({ !$0.isText }, place: place)?.status?.resume(returning: status) }
    func reply(_ text: String, late: Bool) {
        guard let asked = close({ $0.isText && $0.wasCancelled == late }) else { return }
        if text == "FAIL" { asked.text?.resume(throwing: CocoaError(.featureUnsupported)) } else { asked.text?.resume(returning: text) }
    }
    /// So that nothing is left waiting.
    func end() { while let asked = close({ _ in true }) { asked.status?.resume(returning: .unsupported); asked.text?.resume(throwing: CancellationError()) } }
}

@MainActor
final class TranslationRun {
    static let questions = ["Who signs off on this?", "מי חותם על זה בסוף?", "Who has the old plan?", "What does a seat cost?", "כמה זה עולה לנו בשנה?"]
    static let statuses: [String: TranslationAvailability] = ["installed": .installed, "download": .needsDownload, "unsupported": .unsupported]

    let ai = WaitingTranslator(), time = TestClock()
    let translator: LineTranslator
    private var ids: [UUID] = [], seen = 0, cancelled: Set<Int> = [], state = "", came: [String] = []

    init() {
        translator = LineTranslator(ai)
        translator.clock = time.clock
    }

    /// What was asked for and called off in this step, and then how things stand if that is new.
    func perform(_ step: TranslationScript.Step, expecting expected: [String]?) async -> [String] {
        if let start = step.start { translator.start(into: CallLanguage(rawValue: start)) }
        if step.stop == true { translator.stop() }
        for name in step.say ?? [] {
            ids.append(UUID())
            translator.add(ids.last!, "line \(ids.count)", in: CallLanguage(rawValue: name)!, isEarlier: step.isEarlier ?? false)
        }
        if let numbers = step.drop { translator.drop(Set(numbers.filter { ids.indices.contains($0 - 1) }.map { ids[$0 - 1] })) }
        if let places = step.questions { translator.setQuestions(places.map { Self.questions[$0] }) }
        if step.recheck == true { translator.recheck() }
        if let answer = step.answer { ai.answer(Self.statuses[answer]!, place: step.place ?? 0) }
        if let reply = step.reply { ai.reply(reply, late: step.late ?? false) }
        if let wait = step.wait {
            await settle()
            time.advance(by: .seconds(wait))
        }
        if let expected { await settle(until: { all == expected }, atMost: 1_500) } else { await settle() }
        defer { (came, state) = ([], now) }
        return all
    }

    private var all: [String] { came.sorted() + (now == state ? [] : [now]) }

    private func settle(until isDone: () -> Bool = { false }, atMost most: Int = 8) async {
        var still = 0, last = ""
        while still <= most {
            still = look() || last != now ? 0 : still + 1
            last = now
            if still > 1, isDone() { return }
            for _ in 0..<10 { await Task.yield() }
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    private func look() -> Bool {
        let asked = ai.all, before = came.count
        while seen < asked.count {
            came.append("asked: \(asked[seen].words)")
            seen += 1
        }
        for (number, one) in asked.enumerated() where one.wasCancelled && cancelled.insert(number).inserted { came.append("called off: \(one.words)") }
        return came.count > before
    }

    private var now: String {
        let lines = ids.enumerated().compactMap { number, id in translator.lines[id].map { "\(number + 1) \($0.text)" } }
        let questions = Self.questions.enumerated().compactMap { number, text in translator.questions[text].map { "\(number) \($0)" } }
        let languages = CallLanguage.allCases.filter(translator.translates).map(\.rawValue)
        return "lines [\(lines.joined(separator: ", "))] questions [\(questions.joined(separator: ", "))] translates [\(languages.joined(separator: ", "))]"
            + (translator.isUnsupported ? " unsupported" : "") + (translator.neededDownload.map { " download \($0.from) to \($0.to)" } ?? "")
    }

    // MARK: Made up

    static func made(_ seed: UInt64) async -> (script: TranslationScript, came: [[String]]) {
        var random = Seeded(seed: seed), run = TranslationRun(), steps: [TranslationScript.Step] = [], came: [[String]] = []
        func pick<T>(_ items: [T]) -> T { items.randomElement(using: &random)! }
        for number in 0..<Int.random(in: 12...30, using: &random) {
            var step = TranslationScript.Step()
            let open = run.ai.all.filter(\.isOpen)
            if number == 0 { step.start = pick(["hebrew", "hebrew", "english", "german"]) } else {
                switch Int.random(in: 0..<20, using: &random) {
                case 0..<6:
                    step.say = (0..<pick([1, 1, 2, 3])).map { _ in pick(["english", "english", "english", "hebrew", "german"]) }
                    if Int.random(in: 0..<4, using: &random) == 0 { step.isEarlier = true }
                case 6, 7: step.questions = pick([[0], [2, 0], [0, 1], [3, 2, 4], []])
                case 8: step.recheck = true
                case 9: step.drop = (0..<pick([1, 2])).map { _ in Int.random(in: max(1, run.ids.count - 3)...max(1, run.ids.count), using: &random) }
                case 10: step.wait = pick([5, 19, 20, 21])
                case 11 where Int.random(in: 0..<4, using: &random) == 0: step.start = pick(["hebrew", "english", "german", "none"])
                case 12 where Int.random(in: 0..<8, using: &random) == 0: step.stop = true
                case 13: (step.reply, step.late) = ("late", true)
                case let any:
                    if any % 2 == 0 ? open.contains(where: \.isText) : !open.contains(where: { !$0.isText }) { step.reply = pick(["done \(number)", "done \(number)", "done \(number)", "", "FAIL"]) } else {
                        step.answer = pick(["installed", "installed", "installed", "download", "unsupported"])
                        step.place = pick([0, 0, 0, 1])
                    }
                }
            }
            steps.append(step)
            came.append(await run.perform(step, expecting: nil))
        }
        run.end()
        return (TranslationScript(name: "random \(seed)", steps: steps), came)
    }

    func end() {
        translator.stop()
        ai.end()
    }

    private struct Seeded: RandomNumberGenerator {
        var seed: UInt64
        mutating func next() -> UInt64 {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}

/// What `LineTranslator` did, step by step, before its decisions moved to Blood: core/fixtures/translations.jsonl.
@MainActor
struct RecordedTranslations {
    private struct Line: Codable { var script: TranslationScript, came: [[String]] }
    nonisolated private static let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../core/fixtures/translations.jsonl").standardized

    @Test func translationsAreAsRecorded() async throws {
        if ProcessInfo.processInfo.environment["RECORD_FIXTURES"] != nil {
            await #expect(processExitsWith: .success) { @MainActor in try await RecordedTranslations.record() }
        }
        await #expect(processExitsWith: .success) { @MainActor in try await RecordedTranslations.check() }
    }

    private static func check() async throws {
        let lines = try Data(contentsOf: file).split(separator: UInt8(ascii: "\n")).map { try JSONDecoder().decode(Line.self, from: Data($0)) }
        #expect(lines.count >= 300)
        for mode in [(CoreFunction.Mode.Kind.blood, traps: false), (.swift, false), (.broken, false), (.blood, true)] {
            CoreFunction.mode.set(mode.0)
            let failures = CoreFunction.mode.counts.failures
            await inGroups(lines) { line in
                let run = TranslationRun()
                run.translator.trapsCore = mode.traps
                for (number, (step, came)) in zip(line.script.steps, line.came).enumerated() {
                    let now = await run.perform(step, expecting: came)
                    if now != came {
                        Issue.record("\(line.script.name), step \(number + 1) in \(mode), \(String(decoding: (try? Recorded.encoded(step)) ?? Data(), as: UTF8.self))\n  was \(came.joined(separator: "\n      "))\n  is  \(now.joined(separator: "\n      "))")
                        break
                    }
                }
                run.end()
            }
            if usesBlood, mode.traps { #expect(CoreFunction.mode.counts.failures > failures + 500) }
        }
    }

    private static func inGroups<Item: Sendable>(_ items: [Item], _ work: @escaping @MainActor (Item) async -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            for (number, item) in items.enumerated() {
                if number >= 32 { await group.next() }
                group.addTask { await work(item) }
            }
        }
    }

    private static func record() async throws {
        let count = Int(ProcessInfo.processInfo.environment["FLOWS"] ?? "") ?? 300
        var lines: [Int: Line] = [:]
        await inGroups(Array(1...count)) { number in
            let made = await TranslationRun.made(UInt64(number))
            lines[number] = Line(script: made.script, came: made.came)
        }
        var data = Data()
        for (_, line) in lines.sorted(by: { $0.key < $1.key }) { data += try Recorded.encoded(line) + Data("\n".utf8) }
        try data.write(to: file)
    }
}
