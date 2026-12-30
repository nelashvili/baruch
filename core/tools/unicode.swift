// Writes core/blood/src/unicode_data.blood: the Unicode facts the core needs and Blood's library lacks, as Swift sees them.
//   swiftc -swift-version 6 -O core/tools/unicode.swift -o /tmp/unicode && /tmp/unicode > core/blood/src/unicode_data.blood
import Foundation

nonisolated(unsafe) let before = /\bcan/
nonisolated(unsafe) let after = /can\b/

nonisolated(unsafe) let scalars = (UInt32(0x80)...0x10FFFF).lazy.compactMap(Unicode.Scalar.init)

func ranges(_ holds: (Unicode.Scalar) -> Bool) -> [UInt32] {
    var result: [UInt32] = []
    for scalar in scalars where holds(scalar) {
        if let last = result.last, last + 1 == scalar.value { result[result.count - 1] = scalar.value } else { result += [scalar.value, scalar.value] }
    }
    return result
}

func table(_ name: String, _ about: String, _ values: [UInt32]) {
    print("\n/// \(about)\npriv const \(name): [u32; \(values.count)] = [")
    for start in stride(from: 0, to: values.count, by: 12) {
        print("    " + values[start..<min(start + 12, values.count)].map { "0x" + String($0, radix: 16) }.joined(separator: ", ") + ",")
    }
    print("]")
}

func joins(_ text: String) -> Bool { !text.contains(before) }

print("// Written by core/tools/unicode.swift. Don't edit.\nnamespace baruch_core.text")
let joining = ranges { joins("\($0)can") }
table("LETTERS", "Ranges (first, last) of scalars that word boundaries (UAX #29) count as letters.", ranges { joins("\($0)can") && joins("\($0):can") })
table("DIGITS", "Ranges of the others that join a letter next to them into one word: digits and underscores.", ranges { joins("\($0)can") && !joins("\($0):can") })
table("UNSEEN", "Ranges of scalars that word boundaries look through, such as accents and direction marks.", ranges { !joins("\($0)can") && !"can\($0)".contains(after) })

var parts: [UInt32] = [], index: [UInt32] = []
for scalar in scalars where !(0xAC00...0xD7A3).contains(scalar.value) {
    let whole = String(Character(scalar)).decomposedStringWithCanonicalMapping.unicodeScalars.map(\.value)
    if whole != [scalar.value] {
        index += [scalar.value, UInt32(parts.count) << 3 | UInt32(whole.count)]
        parts += whole
    }
}
table("SPLITS", "Scalars that are short for several (é for e and an accent), each with its place in PARTS << 3 | how many.", index)
table("PARTS", "What they are short for.", parts)

var order: [UInt32] = []
for scalar in scalars {
    let rank = UInt32(scalar.properties.canonicalCombiningClass.rawValue)
    guard rank != 0 else { continue }
    if order.count > 2, order[order.count - 2] + 1 == scalar.value, order[order.count - 1] == rank { order[order.count - 2] = scalar.value } else { order += [scalar.value, scalar.value, rank] }
}
table("RANKS", "Accents, as ranges with the rank (combining class) they are sorted by.", order)
