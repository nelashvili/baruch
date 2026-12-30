import CBaruchCore
import Synchronization

/// Which words are in which part of a file. Making one takes a while for a long file. Any thread may use it.
public final class BloodFileIndex: Sendable {
    /// The core refuses a second call on a handle while one is running, so they take turns.
    private let handle: Mutex<UInt64>

    public init(_ texts: [String]) throws {
        var input = Packer()
        input.put(texts)
        let new = try input.bytes.withUnsafeBufferPointer { input in try checked { baruch_file_index_new(input.baseAddress, input.count) } }
        guard new != 0 else { throw CoreError.noHandle }
        handle = Mutex(new)
    }

    deinit { handle.withLock { _ = baruch_file_index_free($0) } }

    /// How well each part matches, only of those that do.
    public func scores(_ words: [String]) throws -> [(part: Int, score: Double)] {
        try ask(room: 4096) { $0.put(words) } read: { try $0.list { (try $0.count(), try $0.double()) } } from: { baruch_file_index_scores($0, $1, $2, $3, $4) }
    }

    public func isTelling(_ word: String) throws -> Bool { try ask { $0.put(word) } read: { try $0.bool() } from: { baruch_file_index_is_telling($0, $1, $2, $3, $4) } }

    public func together(_ words: [String]) throws -> Int { try ask { $0.put(words) } read: { try $0.count() } from: { baruch_file_index_together($0, $1, $2, $3, $4) } }

    public func isTouched(name: String, by line: String) throws -> Bool {
        try ask {
            $0.put(name)
            $0.put(line)
        } read: { try $0.bool() } from: { baruch_file_index_is_touched($0, $1, $2, $3, $4) }
    }

    public func overview(name: String, pages: Int?, language: String?, talk: [String]) throws -> String {
        try ask {
            $0.put(name)
            $0.put(pages)
            $0.put(language)
            $0.put(talk)
        } read: { try $0.text() } from: { baruch_file_index_overview($0, $1, $2, $3, $4) }
    }

    private func ask<Answer>(room: Int = 1024, _ write: (inout Packer) -> Void, read: (inout Unpacker) throws -> Answer,
                             from call: (UInt64, UnsafePointer<UInt8>?, Int, UnsafeMutablePointer<UInt8>?, Int) -> Int64) throws -> Answer {
        var answer: Answer?
        try handle.withLock { handle in answer = try CoreFunction.ask(room: room, write, read) { call(handle, $0, $1, $2, $3) } }
        return answer!
    }
}
