import CBaruchCore

/// `ClipCutter`, in Blood, with a word in advance when a clip may be about to end. Any thread may use it, one at a time.
/// Open for tests, which make it fail.
open class BloodClips {
    public enum Event: Equatable, Sendable {
        /// The clip so far, which may end here. It will have `whole` samples if it stays silent.
        case mayEnd(start: Int, samples: [Float], whole: Int)
        /// There was sound again, or the call is over: drop what was made of the last `mayEnd`.
        case wentOn
        /// With `isTried`, only silence came after the last `mayEnd`, so what was made of that stands.
        case clip(start: Int, samples: [Float], isTried: Bool)
    }

    private let handle: UInt64
    /// Room for the longest clip, 15 s, and what may be left of a frame.
    private var room = [Float](repeating: 0, count: 16_000 * 15 + 320)

    public init() throws {
        handle = try checked { baruch_clips_new() }
        guard handle != 0 else { throw CoreError.noHandle }
    }

    deinit { _ = baruch_clips_free(handle) }

    /// 16 kHz mono.
    open func add(_ sound: [Float]) throws -> [Event] {
        try events(sound.withUnsafeBufferPointer { sound in try checked { baruch_clips_add(handle, sound.baseAddress, sound.count) } })
    }

    open func finish() throws -> [Event] { try events(checked { baruch_clips_finish(handle) }) }

    open func hasSpeech() throws -> Bool { try checked { baruch_clips_has_speech(handle) } == 1 }

    /// Whether to begin on a `mayEnd` at once.
    public static func mayTry(waiting: Int, usesWhisper: Bool, otherSpeaks: Bool) throws -> Bool {
        try checked { baruch_clips_may_try(UInt64(waiting), usesWhisper, otherSpeaks) }
    }

    private func events(_ count: Int64) throws -> [Event] {
        guard count >= 0 else { throw CoreError.noHandle }
        return try (0..<count).map { _ in
            var kind: Int32 = 0, start: Int64 = 0, whole: Int64 = 0
            let size = Int(try room.withUnsafeMutableBufferPointer { room in
                try checked { baruch_clips_next(handle, &kind, &start, &whole, room.baseAddress, room.count) }
            })
            switch kind {
            case 1: return .mayEnd(start: Int(start), samples: Array(room[..<size]), whole: Int(whole))
            case 2: return .wentOn
            case 3, 4: return .clip(start: Int(start), samples: Array(room[..<size]), isTried: kind == 4)
            default: throw CoreError.noHandle
            }
        }
    }
}
