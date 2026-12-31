import CBaruchCore
import Synchronization

/// Writes English tech words that were heard in Hebrew letters in Latin ones: jargon.blood. Making one works out how all of them sound, so do that
/// before a call and keep it. Any thread may use it. There is no Swift for this: without it a line stays as it was heard.
public final class BloodJargon: Sendable {
    /// The core refuses a second call on a handle while one is running, so they take turns.
    private let handle: Mutex<UInt64>

    private init() throws {
        let new = try checked { baruch_jargon_new() }
        guard new != 0 else { throw CoreError.noHandle }
        handle = Mutex(new)
    }

    /// Nil if the core isn't used or fails.
    public static func make() -> BloodJargon? { CoreFunction.keeping("tech words") { try BloodJargon() } onFailure: {} }

    deinit { handle.withLock { _ = baruch_jargon_free($0) } }

    /// The line as it is to be written, or as it is if the core fails.
    public func written(_ text: String) -> String {
        CoreFunction.keeping("tech words") {
            var text = text
            return try text.withUTF8 { text in
                try handle.withLock { handle in
                    func attempt(_ room: Int) throws -> (needed: Int, text: String) {
                        try withUnsafeTemporaryAllocation(of: UInt8.self, capacity: room) { out in
                            let needed = Int(try checked { baruch_jargon_write(handle, text.baseAddress, text.count, out.baseAddress, out.count) })
                            guard needed >= 0 else { throw CoreError.noHandle }
                            return (needed, needed <= room ? String(decoding: out[..<needed], as: UTF8.self) : "")
                        }
                    }
                    let first = try attempt(text.count * 2 + 64)
                    return first.needed <= text.count * 2 + 64 ? first.text : try attempt(first.needed).text
                }
            }
        } onFailure: {} ?? text
    }
}

/// What the AI is asked about tech words, and what is taken of its reply: jargon_check.blood. All of it is nil if the core isn't used or fails, and
/// then nobody is asked.
public enum BloodJargonCheck {
    public struct Line: Equatable, Sendable {
        public var text: String, isHebrew: Bool, isDone: Bool
        public init(text: String, isHebrew: Bool, isDone: Bool = false) { (self.text, self.isHebrew, self.isDone) = (text, isHebrew, isDone) }
    }

    /// Places in the lines given. Those in `passed` and `new` are done with this. `new` is empty if there is nothing to ask now.
    public struct Next: Equatable, Sendable { public var passed: [Int], before: [Int], new: [Int] }

    public static func next(_ lines: [Line], isOver: Bool) -> Next? {
        CoreFunction.jargonNext.ask {
            $0.put(lines) {
                $0.put($1.isHebrew)
                $0.put($1.isDone)
            }
            $0.put(isOver)
        } read: { unpacker in
            func places() throws -> [Int] {
                let all = try unpacker.list { try $0.count() }
                guard all.allSatisfy(lines.indices.contains) else { throw CoreError.unreadable }
                return all
            }
            return Next(passed: try places(), before: try places(), new: try places())
        } orSwift: { nil }
    }

    /// Each line as the reply puts it right, and nil where nothing changes.
    public static func putRight(_ lines: [Line], reply: String) -> [String?] {
        CoreFunction.jargonPutRight.ask(room: reply.utf8.count + 4096) {
            $0.put(lines) {
                $0.put($1.text)
                $0.put($1.isHebrew)
            }
            $0.put(reply)
        } read: {
            let texts = try $0.list { try $0.optional { try $0.text() } }
            guard texts.count == lines.count else { throw CoreError.unreadable }
            return texts
        } orSwift: { lines.map { _ in nil } }
    }
}
