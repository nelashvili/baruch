import CBaruchCore

/// Hebrew words to look at until their final line is there. Only `BloodDrafts` makes one, and it is no line of the call:
/// don't put its text in one. Lines go to the notes, answers, lookups, translations and the saved call; a draft never may.
public struct LiveDraft: Equatable, Sendable {
    public let text: String
    fileprivate init(_ text: String) { self.text = text }
}

/// Which draft to show for one side of a call. The rule is in drafts.blood. Places are samples of that side's 16 kHz sound,
/// as `BloodClips` counts them. Any thread may use it, one at a time. Open for tests, which make it fail.
open class BloodDrafts {
    public struct Piece {
        let text: String, start: Double?, confidence: Double?
        /// `start` is in seconds since its engine began to listen.
        public init(text: String, start: Double?, confidence: Double?) { (self.text, self.start, self.confidence) = (text, start, confidence) }
    }

    public enum Settled: Sendable { case wasNotShown, replaced, removed }

    private let handle: UInt64

    public init(confidence: Double = 0.4, hebrew: Double = 0.5, words: Int = 2) throws {
        handle = try checked { baruch_drafts_new(confidence, hebrew, UInt64(words)) }
        guard handle != 0 else { throw CoreError.noHandle }
    }

    deinit { _ = baruch_drafts_free(handle) }

    /// Whether this side is now known to speak Hebrew.
    public func speaks(hebrew: Bool) throws { try done(checked { baruch_drafts_speaks(handle, hebrew) }) }

    /// The cutter has speech in the clip that the engine begun at `from` listens to.
    open func speech(from: Int) throws { try done(checked { baruch_drafts_speech(handle, Int64(from)) }) }

    /// What that engine heard. Until `isDone`, the next update has the same words again.
    public func heard(from: Int, isDone: Bool, _ pieces: [Piece]) throws {
        let text = pieces.flatMap { Array($0.text.utf8) }, lengths = pieces.map { UInt64($0.text.utf8.count) }
        let starts = pieces.map { $0.start ?? .nan }, confidences = pieces.map { $0.confidence ?? .nan }
        let result = try text.withUnsafeBufferPointer { text in
            try lengths.withUnsafeBufferPointer { lengths in
                try starts.withUnsafeBufferPointer { starts in
                    try confidences.withUnsafeBufferPointer { sure in
                        try checked {
                            baruch_drafts_heard(handle, Int64(from), isDone, text.baseAddress, text.count, lengths.baseAddress, lengths.count,
                                                starts.baseAddress, starts.count, sure.baseAddress, sure.count)
                        }
                    }
                }
            }
        }
        try done(result)
    }

    /// A clip that ends at `through` is done, with a line or without.
    public func settle(through: Int, hasLine: Bool) throws -> Settled {
        switch try checked({ baruch_drafts_settle(handle, Int64(through), hasLine) }) {
        case 1: return .wasNotShown
        case 2: return .replaced
        case 3: return .removed
        default: throw CoreError.noHandle
        }
    }

    /// What to show now, instead of what was shown before.
    public func shown() throws -> LiveDraft? {
        let size = try checked { baruch_drafts_shown(handle, nil, 0) }
        guard size >= 0 else { throw CoreError.noHandle }
        guard size > 0 else { return nil }
        let text = try withUnsafeTemporaryAllocation(of: UInt8.self, capacity: Int(size)) { out in
            let now = try checked { baruch_drafts_shown(handle, out.baseAddress, out.count) }
            return String(decoding: out.prefix(max(0, Int(now))), as: UTF8.self)
        }
        return LiveDraft(text)
    }

    public func end() throws { try done(checked { baruch_drafts_end(handle) }) }

    private func done(_ result: Int64) throws { guard result == 0 else { throw CoreError.noHandle } }
}
