import CBaruchCore
import Synchronization

/// Finds the lines that call for a lookup without asking anything. Making one compiles its patterns, so do that before a call and keep it.
/// Any thread may use it.
public final class BloodCues: Sendable {
    /// The core refuses a second call on a handle while one is running, so they take turns.
    private let handle: Mutex<UInt64>

    public init() throws {
        let new = try checked { baruch_cues_new() }
        guard new != 0 else { throw CoreError.noHandle }
        handle = Mutex(new)
    }

    deinit { handle.withLock { _ = baruch_cues_free($0) } }

    public func isIn(_ text: String, isHebrew: Bool) throws -> Bool {
        var text = text
        return try text.withUTF8 { text in
            let found = try handle.withLock { handle in try checked { baruch_cues_find(handle, text.baseAddress, text.count, isHebrew) } }
            switch found {
            case 0: return false
            case 1: return true
            case -2: throw CoreError.gaveUp
            default: throw CoreError.noHandle
            }
        }
    }
}
