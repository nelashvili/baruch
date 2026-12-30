import BaruchBlood
import Synchronization

/// Work on a clip from the first short pause that may be its end, instead of from its end. If any sound comes, the work is
/// given up. Only when the clip has really ended may anything be made of it. The rules are in Blood (clip_cutter.blood).
protocol EarlyWork: Sendable {
    func cancel()
}

/// How one side of a call begins early.
package struct EarlyStart: Sendable {
    /// Which recognizers do it. With false one waits for the end of each clip, as before. `Tests/early-check.sh` tells
    /// whether their texts stay the same: they did, for all of 224 made-up sentences in English and Hebrew.
    package struct Switches: Sendable {
        package var apple = true, whisper = true
        package init() {}
    }

    /// Whether the work would take Whisper now, which both sides share. Nil to wait for the end of the clip.
    let usesWhisper: @Sendable () -> Bool?
    let begin: @Sendable (SpeechClip) -> any EarlyWork
}

/// What the two sides of a call know of each other, so that work that may be in vain never gets in the way of a clip.
final class BothSides: Sendable {
    private struct State {
        /// Clips of both sides that wait or are worked on.
        var waiting = 0
        var speaking: Set<ObjectIdentifier> = []
    }

    private let state = Mutex(State())

    func waits(_ more: Int) { state.withLock { $0.waiting += more } }

    /// Whether there is speech in the clip that a side is hearing.
    func speaks(_ side: AnyObject, _ speaks: Bool) {
        state.withLock { state in
            if speaks { state.speaking.insert(ObjectIdentifier(side)) } else { state.speaking.remove(ObjectIdentifier(side)) }
        }
    }

    func mayBegin(_ side: AnyObject, usesWhisper: Bool) -> Bool {
        let (waiting, othersSpeak) = state.withLock { ($0.waiting, $0.speaking.contains { $0 != ObjectIdentifier(side) }) }
        do { return try BloodClips.mayTry(waiting: max(waiting, 0), usesWhisper: usesWhisper, otherSpeaks: othersSpeak) } catch {
            logFailure(of: "early start", error)
            return false
        }
    }
}
