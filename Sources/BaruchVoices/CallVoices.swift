import BaruchBlood

/// The voices of one side of a call, sorted by the Blood port of `VoiceGroups`. Any thread may use it, one at a time.
///
/// Should the core fail, `VoiceGroups` itself goes on until the call is over. It first sorts the same clips again, which gives
/// the same voices with the same ids, so lines keep the voice they already have.
public final class CallVoices {
    public struct Voice: Sendable {
        public let id: Int
        public let seconds: Double
        /// As one unit-length embedding.
        public let direction: [Float]
    }

    private var blood: BloodVoices?
    private var swift: VoiceGroups
    /// Those that got a voice, while Blood sorts them. The others changed nothing. About 1 MB in two hours.
    private var clips: [(embedding: [Float], seconds: Double)] = []

    public convenience init(settings: VoiceGroups.Settings = .init()) {
        var blood: BloodVoices?
        if usesBlood {
            do {
                blood = try BloodVoices(joinAt: settings.joinAt, joinLongAt: settings.joinLongAt, shortest: settings.shortest,
                                        starts: settings.starts, mergeAt: settings.mergeAt, most: settings.most)
            } catch { logFailure(of: "voices", error) }
        }
        self.init(settings: settings, blood: blood)
    }

    /// Without `blood` it is only Swift.
    init(settings: VoiceGroups.Settings, blood: BloodVoices?) {
        self.blood = blood
        swift = VoiceGroups(settings: settings)
    }

    /// False once the core failed.
    public var isOnBlood: Bool { blood != nil }

    /// The voice of a clip, or nil when it is too short to tell.
    public func add(_ embedding: [Float], seconds: Double) -> Int? {
        guard let voice = ask({ try $0.add(embedding, seconds: seconds) }) else { return swift.add(embedding, seconds: seconds) }
        if voice != nil { clips.append((embedding, seconds)) }
        return voice
    }

    /// The id a voice has now, after any merges.
    public func current(_ id: Int) -> Int { ask { try $0.current(id) } ?? swift.current(id) }

    /// All of them, after merges, the oldest first.
    public var voices: [Voice] {
        ask { try $0.voices().map { Voice(id: $0.id, seconds: $0.seconds, direction: $0.direction) } }
            ?? swift.voices.map { Voice(id: $0.id, seconds: $0.seconds, direction: $0.direction) }
    }

    /// What the core says, or nil once Swift has taken over.
    private func ask<Answer>(_ question: (BloodVoices) throws -> Answer) -> Answer? {
        guard let blood else { return nil }
        do { return try question(blood) } catch {
            logFailure(of: "voices", error)
            self.blood = nil
            for clip in clips { _ = swift.add(clip.embedding, seconds: clip.seconds) }
            clips = []
            return nil
        }
    }
}
