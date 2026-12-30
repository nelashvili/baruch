import CBaruchCore

/// A state machine in the core: an event goes in and what to do comes out, both packed. One thread at a time. Open for tests, which make it fail.
open class BloodFlow {
    public struct Functions: Sendable {
        typealias Make = @convention(c) (UnsafePointer<UInt8>?, Int) -> UInt64
        typealias Give = @convention(c) (UInt64, UnsafeMutablePointer<UInt8>?, Int) -> Int64
        let new: Make, load: Make
        let step: @convention(c) (UInt64, UnsafePointer<UInt8>?, Int, UnsafeMutablePointer<UInt8>?, Int) -> Int64
        let again: Give, save: Give
        let free: @convention(c) (UInt64) -> Bool

        /// What `CallNotes` decides: exports_flows.blood.
        public static let notes = Self(new: baruch_notes_new, load: baruch_notes_load, step: baruch_notes_step, again: baruch_notes_again, save: baruch_notes_save, free: baruch_notes_free)
    }

    private let functions: Functions, handle: UInt64
    /// Kept, so that a state of the same size needs no second call.
    private var room = 4096

    /// From its settings, or going on from what `saved` gave.
    public init(_ functions: Functions, settings: [UInt8]) throws {
        (self.functions, handle) = (functions, try Self.make(functions.new, settings))
    }
    public init(_ functions: Functions, saved: [UInt8]) throws {
        (self.functions, handle) = (functions, try Self.make(functions.load, saved))
    }
    deinit { _ = functions.free(handle) }

    private static func make(_ make: Functions.Make, _ bytes: [UInt8]) throws -> UInt64 {
        let handle = try bytes.withUnsafeBufferPointer { bytes in try checked { make(bytes.baseAddress, bytes.count) } }
        guard handle != 0 else { throw CoreError.noHandle }
        return handle
    }

    /// After an error the event hasn't happened, and this one can't be used any more.
    open func step(_ told: [UInt8]) throws -> [UInt8] {
        try told.withUnsafeBufferPointer { told in
            try read { functions.step(handle, told.baseAddress, told.count, $0, $1) } again: { functions.again(handle, $0, $1) }
        }
    }

    open func saved() throws -> [UInt8] {
        let save = { [functions, handle] in functions.save(handle, $0, $1) }
        return try read(save, again: save)
    }

    private func read(_ first: (UnsafeMutablePointer<UInt8>?, Int) -> Int64, again: (UnsafeMutablePointer<UInt8>?, Int) -> Int64) throws -> [UInt8] {
        func attempt(_ give: (UnsafeMutablePointer<UInt8>?, Int) -> Int64) throws -> [UInt8]? {
            let room = room
            var needed = 0
            let bytes = try [UInt8](unsafeUninitializedCapacity: room) { out, count in
                needed = Int(try checked { give(out.baseAddress, room) })
                guard needed >= 0 else { throw needed == -1 ? CoreError.noHandle : .unreadable }
                count = needed <= room ? needed : 0
            }
            if needed <= room { return bytes }
            self.room = needed + needed / 4
            return nil
        }
        if let bytes = try attempt(first) { return bytes }
        guard let bytes = try attempt(again) else { throw CoreError.unreadable }
        return bytes
    }
}
