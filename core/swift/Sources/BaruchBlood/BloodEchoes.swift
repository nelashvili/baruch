import CBaruchCore

/// Whether a finished line of the user can be handed on, or may be the other side heard from the speakers. The rule is in
/// echo.blood. Times are in seconds on one clock. Any thread may use it, one at a time.
/// Open for tests, which make it fail.
open class BloodEchoes {
    public enum Verdict: Equatable, Sendable {
        /// The other side was silent: hand it on at once.
        case noEcho
        /// It has waited long enough: compare the words a last time, then hand it on.
        case handOn
        /// Ask again then.
        case hold(until: Double)
        /// With only the microphone: wait for its voice, but not longer than this.
        case waitForVoice(until: Double)
    }

    private let handle: UInt64

    public init(hold: Double = 3, before: Double = 2, after: Double = 0.5, silence: Float = 0.0005) throws {
        handle = try checked { baruch_echo_new(hold, before, after, silence) }
        guard handle != 0 else { throw CoreError.noHandle }
    }

    deinit { _ = baruch_echo_free(handle) }

    /// For every bit of sound, also a silent one. `level` is its root mean square.
    open func heard(isThem: Bool, _ time: ClosedRange<Double>, level: Float) throws {
        guard try checked({ baruch_echo_heard(handle, isThem, time.lowerBound, time.upperBound, level) }) == 0 else { throw CoreError.noHandle }
    }

    open func decide(spoken: ClosedRange<Double>?, finished: Double, now: Double, microphoneOnly: Bool) throws -> Verdict {
        var until = 0.0
        let kind = try checked {
            baruch_echo_decide(handle, spoken?.lowerBound ?? .nan, spoken?.upperBound ?? .nan, finished, now, microphoneOnly, &until)
        }
        switch kind {
        case 1: return .noEcho
        case 2: return .handOn
        case 3: return .hold(until: until)
        case 4: return .waitForVoice(until: until)
        default: throw CoreError.noHandle
        }
    }
}
