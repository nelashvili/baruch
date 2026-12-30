import CBaruchCore
import Synchronization

/// The Blood core stopped in the middle of a call. What the call was made on is gone: make a new one.
public struct CoreTrap: Error, CustomStringConvertible {
    public let code: Int32
    public let description: String
}

public enum CoreError: Error { case noHandle, gaveUp }

/// Runs one call into the core, and throws if it trapped. The code is of the last call on this thread, so nothing may
/// come between the two.
public func checked<Result>(_ call: () -> Result) throws(CoreTrap) -> Result {
    let result = call()
    let code = baruch_core_last_trap_code()
    guard code == 0 else {
        throw CoreTrap(code: code, description: baruch_core_last_trap_msg().map { String(cString: $0) } ?? "")
    }
    return result
}

/// `QuestionDetector`, in Blood. Making one compiles its patterns, so do that before a call and keep it. Any thread may use it.
public final class BloodQuestions: Sendable {
    private let handle: Mutex<UInt64>

    public init() throws {
        let new = try checked { baruch_questions_new() }
        guard new != 0 else { throw CoreError.noHandle }
        handle = Mutex(new)
    }

    deinit { handle.withLock { _ = baruch_questions_free($0) } }

    public func question(in text: String, isHebrew: Bool, userName: String = "") throws -> String? {
        var text = text, name = userName
        return try text.withUTF8 { text in
            try name.withUTF8 { name in
                // Room for a space after each sentence, the shortest of which is one byte.
                try withUnsafeTemporaryAllocation(of: UInt8.self, capacity: text.count * 2 + 1) { out in
                    let count = try handle.withLock { handle in
                        try checked {
                            baruch_questions_find(handle, text.baseAddress, text.count, isHebrew, name.baseAddress, name.count, out.baseAddress, out.count)
                        }
                    }
                    switch count {
                    case 0: return nil
                    case -2: throw CoreError.gaveUp
                    case ..<0: throw CoreError.noHandle
                    default: return String(decoding: out[..<Int(count)], as: UTF8.self)
                    }
                }
            }
        }
    }
}

/// `VoiceGroups`, in Blood. Any thread may use it, one at a time.
public final class BloodVoices {
    public struct Voice {
        public let id: Int
        public let seconds: Double
        public let direction: [Float]
    }

    public let handle: UInt64

    public init(joinAt: Float = 0.5, joinLongAt: Float = 0.65, shortest: Double = 1, starts: Double = 4, mergeAt: Float = 0.8, most: Int = 12) throws {
        handle = try checked { baruch_voices_new(joinAt, joinLongAt, shortest, starts, mergeAt, Int64(most)) }
        guard handle != 0 else { throw CoreError.noHandle }
    }

    deinit { _ = baruch_voices_free(handle) }

    public func add(_ embedding: [Float], seconds: Double) throws -> Int? {
        let id = try embedding.withUnsafeBufferPointer { clip in
            try checked { baruch_voices_add(handle, clip.baseAddress, clip.count, seconds) }
        }
        guard id >= 0 else { throw CoreError.noHandle }
        return id == 0 ? nil : Int(id)
    }

    public func current(_ id: Int) throws -> Int { Int(try checked { baruch_voices_current(handle, Int64(id)) }) }

    public func voices() throws -> [Voice] {
        let count = try checked { baruch_voices_count(handle) }
        guard count >= 0 else { throw CoreError.noHandle }
        return try (0..<UInt64(count)).map { index in
            var id: Int64 = 0, seconds = 0.0
            let size = try checked { baruch_voices_get(handle, index, &id, &seconds, nil, 0) }
            var direction = [Float](repeating: 0, count: Int(size))
            _ = try direction.withUnsafeMutableBufferPointer { out in
                try checked { baruch_voices_get(handle, index, &id, &seconds, out.baseAddress, out.count) }
            }
            return Voice(id: Int(id), seconds: seconds, direction: direction)
        }
    }
}
