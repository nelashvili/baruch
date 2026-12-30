import BaruchBlood
import BaruchCore
import Foundation
import Testing
@testable import BaruchKit

/// As FlowsInBothLanguages, for the translators.
struct TranslationsInBothLanguages {
    @Test func translationsAreTheSame() async {
        await #expect(processExitsWith: .success) {
            var random = SystemRandomNumberGenerator()
            let rounds = ProcessInfo.processInfo.environment["THOROUGH"] == nil ? 1_000 : 20_000
            for _ in 0..<rounds { Self.queue(&random) }
            for _ in 0..<rounds { Self.rests(&random) }
        }
    }

    private static func queue(_ random: inout SystemRandomNumberGenerator) {
        var blood = TranslationQueue(), swift = TranslationQueue(), now = 1
        let languages: [CallLanguage] = [.english, .english, .hebrew, .german]
        for number in 1...50 {
            now += [0, 1, 500, 5_000, 19_999, 20_000].randomElement(using: &random)!
            let open: Int = switch swift.current?.stage {
            case .asking(let request, _), .translating(let request, _): request
            case nil: swift.checks.randomElement(using: &random)?.request ?? 0
            }
            let request = Int.random(in: 0..<8, using: &random) == 0 ? Int.random(in: 0...swift.nextID, using: &random) : open
            let status = [TranslationAvailability.installed, .installed, .installed, .needsDownload, .unsupported].randomElement(using: &random)!
            let event: TranslationQueue.Event = switch number == 1 ? 20 : Int.random(in: 0..<22, using: &random) {
            case 0..<4: .line(number, languages.randomElement(using: &random)!, isEarlier: Int.random(in: 0..<4, using: &random) == 0)
            case 4: .gone([Int.random(in: 1...number, using: &random), number - 1])
            case 5, 6: .questions((0..<Int.random(in: 0...3, using: &random)).map { _ in .init(id: Int.random(in: 0..<6, using: &random), language: [.english, .hebrew, nil].randomElement(using: &random)!) })
            case 7: .recheck
            case 8..<11: .turn
            case 11..<15: .answered(request: request, status)
            case 15..<19: .translated(request: request, hasText: Int.random(in: 0..<4, using: &random) != 0)
            case 19: .answered(request: swift.checks.randomElement(using: &random)?.request ?? 0, status)
            case 20 where number == 1 || Int.random(in: 0..<10, using: &random) == 0: .start(into: number == 1 ? .hebrew : languages.randomElement(using: &random))
            default: .tick
            }
            let traps = Int.random(in: 0..<8, using: &random) == 0, isTranslating = swift.wakeAtInSwift != nil, before = swift
            let failures = CoreFunction.mode.counts.failures
            let came = blood.step(event, patience: 20_000, now: now, traps: traps), want = swift.stepInSwift(event, patience: 20_000, now: now)
            #expect(CoreFunction.mode.counts.failures - failures == (usesBlood && traps && isTranslating ? 1 : 0))
            guard came.actions == want, came.wakeAt == swift.wakeAtInSwift, came.hasLinesLeft == swift.hasLinesLeftInSwift, blood == swift else {
                Issue.record("\(now) \(event) in \(before)\n  blood \(came)\n        \(blood)\n  swift \(want)\n        \(swift)")
                return
            }
        }
    }

    private static func rests(_ random: inout SystemRandomNumberGenerator) {
        var blood = TranslationRests(), swift = TranslationRests(), now = 0
        for _ in 0..<8 {
            now += Int.random(in: 0...200_000, using: &random)
            let problem = TranslationRests.Problem.allCases.randomElement(using: &random)!
            if Bool.random(using: &random) { (blood.failures, swift.failures) = (0, 0) }
            blood.failed(problem, pause: 20_000, now: now)
            swift = swift.afterInSwift(problem, pause: 20_000, now: now)
            #expect(blood == swift)
        }
    }
}
