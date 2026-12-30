import BaruchBlood
import BaruchCore
import BaruchNotes
import Foundation
import Synchronization

/// Whether a finished line of the user must wait, because it may be the other side heard from the speakers. The rule is in
/// Blood (echo.blood): if the other side was silent around it, it needn't. One for each call. Any thread may use it.
///
/// Whatever it doesn't know keeps the whole wait, and so does everything after the core failed.
final class EchoCheck: Sendable {
    /// With false every line of the user waits as long as it always did.
    static let isOn = true
    /// The whole wait, in seconds.
    static let hold = 3.0

    enum Verdict: Equatable { case handOn, askAgain(at: Date) }

    private let blood: Mutex<BloodEchoes?>

    convenience init() {
        var blood: BloodEchoes?
        if usesBlood, Self.isOn {
            do { blood = try BloodEchoes(hold: Self.hold) } catch { logFailure(of: "echoes", error) }
        }
        self.init(blood)
    }

    /// Nil always waits.
    init(_ blood: sending BloodEchoes?) { self.blood = Mutex(blood) }

    /// False once the core failed.
    var isOnBlood: Bool { blood.withLock { $0 != nil } }

    /// For every bit of sound as it arrives, also a silent one.
    func heard(_ speaker: Speaker, seconds: Double, level: Float, at now: Date = Date()) {
        let now = now.timeIntervalSinceReferenceDate
        guard seconds > 0 else { return }
        _ = ask { try $0.heard(isThem: speaker == .them, now - seconds...now, level: level) }
    }

    /// `finished` is when the text was there.
    func verdict(spoken: ClosedRange<Date>?, finished: Date, now: Date = Date()) -> Verdict {
        let end = finished.addingTimeInterval(Self.hold)
        let spoken = spoken.map { $0.lowerBound.timeIntervalSinceReferenceDate...$0.upperBound.timeIntervalSinceReferenceDate }
        let verdict = ask {
            try $0.decide(spoken: spoken, finished: finished.timeIntervalSinceReferenceDate, now: now.timeIntervalSinceReferenceDate, microphoneOnly: false)
        }
        return switch verdict {
        case .noEcho, .handOn: .handOn
        case .hold(let until), .waitForVoice(let until): .askAgain(at: min(Date(timeIntervalSinceReferenceDate: until), end))
        case nil: now < end ? .askAgain(at: end) : .handOn
        }
    }

    /// What the core says, or nil once it failed.
    private func ask<Answer: Sendable>(_ question: (BloodEchoes) throws -> Answer) -> Answer? {
        blood.withLock { blood in
            guard let echoes = blood else { return nil }
            do { return try question(echoes) } catch {
                logFailure(of: "echoes", error)
                blood = nil
                return nil
            }
        }
    }
}
