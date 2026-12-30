import BaruchBlood
import Foundation
import Testing
@testable import BaruchNotes

/// The two state machines behind the lookups against the Swift ones, on made-up events: the same state, actions and time to wake up after each.
/// Some of the events make the core trap, and then the next one has to go on as if nothing had happened.
struct FlowsInBothLanguages {
    @Test func flowsAreTheSame() async {
        await #expect(processExitsWith: .success) {
            var random = SystemRandomNumberGenerator()
            for _ in 0..<BothLanguages.rounds(20_000) { Self.lookups(&random) }
            for _ in 0..<BothLanguages.rounds(20_000) { Self.topics(&random) }
            for _ in 0..<BothLanguages.rounds(10_000) { Self.cards(&random) }
        }
    }

    private static let queries = ["price per seat", "the price per seat", "euro rate", "price Leeds", "", "Yossi 050-123-4567", "050 123 4567", "Dana's offer"]
    /// Whether the core failed as often as it should have.
    private static func failures(_ expected: Int, _ work: () -> Void) -> Bool {
        let before = CoreFunction.mode.counts.failures
        work()
        return CoreFunction.mode.counts.failures - before == expected
    }

    private static func lookups(_ random: inout SystemRandomNumberGenerator) {
        typealias Flow = LookupFlow
        var blood = Flow(), swift = Flow(), settings = Flow.Settings(), at = Int.random(in: 0...100_000, using: &random), told: [String] = []
        if Bool.random() { settings.limit = [0, -5, 3_000, 12_000].randomElement()! }
        if Bool.random() { settings.most = Int.random(in: 0...3) }
        (blood.accounts, blood.web, blood.hasFiles) = (Bool.random(), Bool.random(), Bool.random())
        swift = blood
        for line in 1...40 {
            at += [0, 1, 100, 999, 1_000, 1_001, 5_000, 9_999, 16_000, 31_000].randomElement(using: &random)!
            let current: Int = switch swift.run?.stage {
            case .choosing(let request, _), .listing(let request, _, _), .searching(let request, _, _, _): request
            default: 0
            }
            let request = Int.random(in: 0..<8, using: &random) == 0 ? Int.random(in: 0...swift.nextID, using: &random) : current
            let isUnderWay = current != 0
            let query = queries.randomElement(using: &random)!, kind = LookupKind.allCases.randomElement(using: &random)
            let event: Flow.Event = switch Int.random(in: 0..<30, using: &random) {
            case 0..<6: .heard(line: line, reason: [.words, .words, .file, nil].randomElement(using: &random)!, isLate: Int.random(in: 0..<5) == 0)
            case 6: .ask
            case 7..<16:
                switch swift.run?.stage {
                case .choosing: .chosen(request: request, kind: Int.random(in: 0..<6) == 0 ? nil : kind, query: query, lastLine: Bool.random() ? line : nil)
                case .listing: .listed(request: request)
                case .searching: .found(request: request, hasFacts: Bool.random())
                default: .tick
                }
            case 16..<19: .failed(request: request, [.paused, .timedOut, .other].randomElement(using: &random)!)
            case 19: .allowed(accounts: Bool.random(), web: Bool.random())
            case 20: .files(hasAny: Bool.random(), lostAny: Bool.random())
            case 21: .factsGone(request: Int.random(in: 0...swift.nextID, using: &random))
            case 22: .quiet(Bool.random())
            case 23: Int.random(in: 0..<10) == 0 ? .stop : .tick
            case 24: .chosen(request: request, kind: kind, query: query, lastLine: line)
            case 25: .listed(request: request)
            case 26: .found(request: request, hasFacts: Bool.random())
            default: .tick
            }
            let now = Flow.Moment(at: at, isChoicePaused: Int.random(in: 0..<6) == 0, areAccountsPaused: Int.random(in: 0..<6) == 0)
            let traps = isUnderWay && !swift.isOver && Int.random(in: 0..<10, using: &random) == 0
            var came: (actions: [Flow.Action], wakeAt: Int?) = ([], nil)
            let before = swift
            let failedAsExpected = failures(traps && usesBlood ? 1 : 0) { came = blood.step(event, settings, now: now, traps: traps) }
            let want = swift.stepInSwift(event, settings, now: now), wakeAt = swift.wakeAtInSwift(settings)
            told.append("\(event)")
            #expect(failedAsExpected, "trap: \(traps) at \(event) in \(before)")
            guard came.actions == want, came.wakeAt == wakeAt, blood == swift else {
                Issue.record("\(now) \(event) in \(before)\n  blood \(came)\n        \(blood)\n  swift \(want) \(String(describing: wakeAt))\n        \(swift)")
                return
            }
            for case .searchWeb(_, let query, _, _) in came.actions { #expect(!query.isEmpty && !LookupDecision.isPrivate(query)) }
            let lines = (0..<Int.random(in: 0...8)).map { _ in Int.random(in: 1...9) }, cued = Int.random(in: 0...9), dealt = Int.random(in: 0...9)
            #expect(Flow.newCount(lines, cued: cued, dealtWith: dealt, isByHand: traps) == Flow.newCountInSwift(lines, cued: cued, dealtWith: dealt, isByHand: traps))
        }
    }

    private static func topics(_ random: inout SystemRandomNumberGenerator) {
        typealias Flow = TopicFlow
        var blood = Flow(), swift = Flow(), settings = Flow.Settings(), at = Int.random(in: 0...100_000, using: &random)
        if Bool.random() { settings.limit = [0, 30_000, 60_000].randomElement()! }
        if Bool.random() { settings.interval = [0, 1_000].randomElement()! }
        (blood.accounts, blood.web) = (Int.random(in: 0..<5) != 0, Bool.random())
        swift = blood
        for line in 1...40 {
            at += [0, 1, 1_000, 5_000, 24_999, 25_000, 31_000, 80_000].randomElement(using: &random)!
            let current = swift.run?.request ?? 0
            let request = Int.random(in: 0..<8, using: &random) == 0 ? Int.random(in: 0...swift.nextID, using: &random) : current
            let topic = Int.random(in: 0..<6) == 0 ? nil : Flow.Topic(query: queries.randomElement(using: &random)!, importance: ([.passing] + MatterDecision.Importance.allCases + [nil] as [MatterDecision.Importance?]).randomElement(using: &random)!,
                                                                       why: "why", wantsCV: Bool.random(), web: Bool.random() ? "" : queries.randomElement(using: &random)!, card: nil)
            let event: Flow.Event = switch Int.random(in: 0..<30, using: &random) {
            case 0..<9: .heard(line: line, length: [10, 200, 4_000, 7_000].randomElement()!, words: [2, 15, 40].randomElement()!)
            case 9..<21:
                switch swift.run?.stage {
                case .checking: .checked(request: request, summary: "S\(line)", topic)
                case .listing: .listed(request: request)
                case .reading: .read(request: request, hasFacts: Bool.random(), isRightForWeb: Int.random(in: 0..<4) != 0)
                case .searching: .searched(request: request, hasFacts: Bool.random())
                case nil: .heard(line: line, length: 100, words: 40)
                }
            case 21..<24: .failed(request: request, [.paused, .timedOut, .other].randomElement(using: &random)!)
            case 24: .allowed(accounts: Int.random(in: 0..<4) != 0, web: Bool.random())
            case 25: .quiet(Bool.random())
            case 26: Int.random(in: 0..<10) == 0 ? .stop : .tick
            case 27: .checked(request: request, summary: "", topic)
            default: .tick
            }
            let now = Flow.Moment(at: at, isCheckPaused: Int.random(in: 0..<6) == 0, areAccountsPaused: Int.random(in: 0..<6) == 0)
            let traps = current != 0 && !swift.isOver && Int.random(in: 0..<10, using: &random) == 0
            var came: (actions: [Flow.Action], wakeAt: Int?) = ([], nil)
            let before = swift
            let failedAsExpected = failures(traps && usesBlood ? 1 : 0) { came = blood.step(event, settings, now: now, traps: traps) }
            let want = swift.stepInSwift(event, settings, now: now), wakeAt = swift.wakeAtInSwift(settings)
            #expect(failedAsExpected, "trap: \(traps) at \(event) in \(before)")
            guard came.actions == want, came.wakeAt == wakeAt, blood == swift else {
                Issue.record("\(now) \(event) in \(before)\n  blood \(came)\n        \(blood)\n  swift \(want) \(String(describing: wakeAt))\n        \(swift)")
                return
            }
            for case .searchWeb(_, let query, _) in came.actions { #expect(!query.isEmpty && !LookupDecision.isPrivate(query)) }
        }
    }

    private static func cards(_ random: inout SystemRandomNumberGenerator) {
        let texts = ["The price is 40", "The price is 40 euros", "It begins in May", "Dana leads it", "- [ ]"], sources: [String?] = [nil, "Mail: Offer", "Slack: sales", "b.example"]
        func facts(_ most: Int) -> [Lookup.Fact] {
            (0..<Int.random(in: 0...most, using: &random)).map { _ in Lookup.Fact(text: texts.randomElement(using: &random)!, source: sources.randomElement(using: &random)! ?? "") }
        }
        let new = facts(6), known = facts(4), most = Int.random(in: 0...6, using: &random)
        let cards = (0..<Int.random(in: 0...4, using: &random)).map { _ in
            var card = Lookup(isRequested: false)
            (card.isAboutCall, card.facts) = (Bool.random(using: &random), facts(4))
            return card
        }
        let before = CoreFunction.mode.counts.failures
        #expect(LookupCards.fresh(new, known: known, most: most) == LookupInSwift.fresh(new, known: known, most: most))
        #expect(LookupCards.withoutAnswered(cards, by: known) == cards.compactMap { card in
            guard card.isAboutCall else { return card }
            var card = card
            card.facts.removeAll { fact in known.contains { LookupInSwift.isCovered(fact, by: $0) } }
            return card.facts.isEmpty ? nil : card
        })
        #expect(CoreFunction.mode.counts.failures == before)
    }
}
