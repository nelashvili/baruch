import BaruchBlood

/// Cuts one side's sound into clips, with the Blood port of `ClipCutter`, which also says when a clip may be about to end.
/// Any thread may use it, one at a time.
///
/// Should the core fail, `ClipCutter` goes on until the call is over, from the end of the last clip, so no sound is lost.
/// It says nothing in advance.
struct CallClips {
    private var blood: BloodClips?
    private var swift = ClipCutter()
    private(set) var hasSpeech = false
    /// The clip being built, or while nobody speaks what one could begin with. At most about 15 seconds.
    private(set) var recent: [Float] = []
    /// Where `recent` begins, in samples from the start of the sound.
    private(set) var recentStart = 0

    init() {
        var blood: BloodClips?
        if usesBlood {
            do { blood = try BloodClips() } catch { logFailure(of: "clips", error) }
        }
        self.init(blood)
    }

    /// Nil is only Swift.
    init(_ blood: BloodClips?) { self.blood = blood }

    /// False once the core failed.
    var isOnBlood: Bool { blood != nil }

    /// 16 kHz mono.
    mutating func add(_ sound: [Float]) -> [BloodClips.Event] {
        recent += sound
        let events = ask { (try $0.add(sound), try $0.hasSpeech()) } swift: { ($0.add($1).map(Self.event), $0.hasSpeech) } new: { sound }
        forget(events)
        return events
    }

    mutating func finish() -> [BloodClips.Event] {
        let events = ask { (try $0.finish(), false) } swift: { cutter, rest in
            let clips = cutter.add(rest)
            return ((clips + (cutter.finish().map { [$0] } ?? [])).map(Self.event), false)
        } new: { [] }
        forget(events)
        return events
    }

    private static func event(_ clip: ClipCutter.Clip) -> BloodClips.Event { .clip(start: clip.start, samples: clip.samples, isTried: false) }

    /// `new` is what Swift hasn't heard yet. When it takes over, that is all of `recent`.
    private mutating func ask(_ question: (BloodClips) throws -> ([BloodClips.Event], Bool),
                              swift: (inout ClipCutter, [Float]) -> ([BloodClips.Event], Bool), new: () -> [Float]) -> [BloodClips.Event] {
        var events: [BloodClips.Event]
        if let blood {
            do {
                (events, hasSpeech) = try question(blood)
                return events
            } catch {
                logFailure(of: "clips", error)
                self.blood = nil
                self.swift = ClipCutter(start: recentStart)
                (events, hasSpeech) = swift(&self.swift, recent)
                return [.wentOn] + events
            }
        }
        (events, hasSpeech) = swift(&self.swift, new())
        return events
    }

    private mutating func forget(_ events: [BloodClips.Event]) {
        var start = recentStart
        for case .clip(let first, let samples, _) in events { start = first + samples.count }
        // A frame more than a clip begins before its first word: the last one may not be whole yet.
        if !hasSpeech { start = max(start, recentStart + recent.count - ClipCutter.leadInSamples - ClipCutter.rate / 50) }
        guard start > recentStart else { return }
        recent.removeFirst(min(start - recentStart, recent.count))
        recentStart = start
    }
}
