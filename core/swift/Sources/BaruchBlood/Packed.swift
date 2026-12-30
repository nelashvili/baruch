/// What goes to the core and comes from it as a whole.
public protocol Packable {
    func pack(to packer: inout Packer)
    init(from unpacker: inout Unpacker) throws
}

/// Writes values as the core reads them (`bind.Pack`): the fields of a struct one after the other, whole numbers in as few bytes as they
/// need, and before a text or a list how long it is.
public struct Packer {
    public private(set) var bytes: [UInt8] = []

    public init() {}

    public static func bytes(of value: some Packable) -> [UInt8] {
        var packer = Self()
        value.pack(to: &packer)
        return packer.bytes
    }

    /// Four letters for what it is and a version, before a state that is saved (snapshot.blood).
    public mutating func put(header magic: String, version: UInt8) { bytes += Array(magic.utf8) + [version] }

    public mutating func put(_ value: some Packable) { value.pack(to: &self) }
    public mutating func put(_ value: (some Packable)?) { put(value) { $0.put($1) } }
    public mutating func put(_ values: [some Packable]) { put(values) { $0.put($1) } }
    public mutating func put(_ numbers: [Int]) { put(numbers) { $0.put($1) } }
    public mutating func put(_ number: Double?) { put(number) { $0.put($1) } }
    public mutating func put(_ value: Bool?) { put(value) { $0.put($1) } }

    /// A length, or which case of an enum it is.
    public mutating func put(count: Int) { put(raw: UInt64(count)) }

    private mutating func put(raw number: UInt64) {
        var rest = number
        while rest >= 0x80 {
            bytes.append(UInt8(truncatingIfNeeded: rest) | 0x80)
            rest >>= 7
        }
        bytes.append(UInt8(rest))
    }

    public mutating func put(_ number: Int) { put(raw: UInt64(bitPattern: Int64(number) << 1 ^ Int64(number) >> 63)) }
    public mutating func put(_ value: Bool) { bytes.append(value ? 1 : 0) }
    public mutating func put(_ number: Double) { withUnsafeBytes(of: number.bitPattern.littleEndian) { bytes.append(contentsOf: $0) } }
    public mutating func put(_ number: Float) { withUnsafeBytes(of: number.bitPattern.littleEndian) { bytes.append(contentsOf: $0) } }

    public mutating func put(_ text: String) {
        let text = text.utf8
        put(count: text.count)
        bytes.append(contentsOf: text)
    }

    public mutating func put<Value>(_ value: Value?, _ write: (inout Packer, Value) -> Void) {
        put(value != nil)
        if let value { write(&self, value) }
    }

    public mutating func put(_ text: String?) { put(text) { $0.put($1) } }
    public mutating func put(_ number: Int?) { put(number) { $0.put($1) } }

    public mutating func put<Items: Collection>(_ items: Items, _ write: (inout Packer, Items.Element) -> Void) {
        put(count: items.count)
        for item in items { write(&self, item) }
    }

    public mutating func put(_ texts: [String]) { put(texts) { $0.put($1) } }
}

/// Reads what the core wrote in the same way.
public struct Unpacker {
    private let bytes: UnsafeBufferPointer<UInt8>
    private var at = 0

    init(_ bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

    var isDone: Bool { at == bytes.count }

    /// `read` has to take all of them.
    public static func read<Value>(_ bytes: [UInt8], _ read: (inout Unpacker) throws -> Value) throws -> Value {
        try bytes.withUnsafeBufferPointer {
            var unpacker = Self($0)
            let value = try read(&unpacker)
            guard unpacker.isDone else { throw CoreError.unreadable }
            return value
        }
    }

    public mutating func expect(header magic: String, version: UInt8) throws {
        guard Array(try take(5)) == Array(magic.utf8) + [version] else { throw CoreError.unreadable }
    }

    public mutating func value<Value: Packable>() throws -> Value { try Value(from: &self) }
    public mutating func value<Value: Packable>() throws -> Value? { try optional { try $0.value() } }
    public mutating func values<Value: Packable>() throws -> [Value] { try list { try $0.value() } }
    public mutating func numbers() throws -> [Int] { try list { try $0.number() } }
    public mutating func optionalNumber() throws -> Int? { try optional { try $0.number() } }
    public mutating func optionalDouble() throws -> Double? { try optional { try $0.double() } }
    public mutating func optionalBool() throws -> Bool? { try optional { try $0.bool() } }

    private mutating func take(_ count: Int) throws -> UnsafeBufferPointer<UInt8> {
        guard count >= 0, count <= bytes.count - at else { throw CoreError.unreadable }
        defer { at += count }
        return UnsafeBufferPointer(rebasing: bytes[at..<at + count])
    }

    private mutating func raw() throws -> UInt64 {
        var result: UInt64 = 0, shift: UInt64 = 0
        while true {
            let byte = try take(1)[0]
            result |= UInt64(byte & 0x7F) << shift
            if byte < 0x80 { return result }
            shift += 7
            guard shift < 64 else { throw CoreError.unreadable }
        }
    }

    public mutating func count() throws -> Int {
        guard let count = Int(exactly: try raw()) else { throw CoreError.unreadable }
        return count
    }

    public mutating func number() throws -> Int {
        let raw = try raw()
        return Int(Int64(bitPattern: raw >> 1) ^ -Int64(bitPattern: raw & 1))
    }

    public mutating func bool() throws -> Bool { try take(1)[0] != 0 }
    public mutating func double() throws -> Double {
        Double(bitPattern: UInt64(littleEndian: UnsafeRawBufferPointer(try take(8)).loadUnaligned(as: UInt64.self)))
    }
    public mutating func text() throws -> String { String(decoding: try take(count()), as: UTF8.self) }

    public mutating func optional<Value>(_ read: (inout Unpacker) throws -> Value) throws -> Value? { try bool() ? try read(&self) : nil }

    public mutating func list<Value>(_ read: (inout Unpacker) throws -> Value) throws -> [Value] {
        let count = try count()
        // Each takes a byte at least.
        guard count <= bytes.count - at else { throw CoreError.unreadable }
        var result: [Value] = []
        result.reserveCapacity(count)
        for _ in 0..<count { result.append(try read(&self)) }
        return result
    }

    public mutating func texts() throws -> [String] { try list { try $0.text() } }
}
