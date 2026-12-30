// Writes core/blood/src/letters_data.blood: what Swift and Foundation know about characters, for comparing names and searching.
//   swiftc -O core/tools/letters.swift -o /tmp/letters && /tmp/letters > core/blood/src/letters_data.blood
import Foundation

let scalars = (UInt32(0)...0x10FFFF).compactMap(Unicode.Scalar.init)

func ranges(_ test: (Unicode.Scalar) -> Bool) -> [UInt32] {
    var result: [UInt32] = []
    for scalar in scalars where test(scalar) {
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

func text(_ values: UInt32...) -> String { String(String.UnicodeScalarView(values.map { Unicode.Scalar($0)! })) }
func fold(_ text: String) -> [UInt32] {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).unicodeScalars.map(\.value)
}

print("// Written by core/tools/letters.swift. Don't edit.\nnamespace baruch_core.text")
table("NUMBERS", "Ranges (first, last) of scalars that stand for a number.", ranges { $0.properties.numericType != nil })
table("CAPITALS", "Ranges of scalars that are capitals.", ranges { Character($0).isUppercase })

var index: [UInt32] = [], parts: [UInt32] = []
for scalar in scalars {
    let folded = fold(String(Character(scalar)))
    guard folded != [scalar.value] else { continue }
    index += [scalar.value, folded.count == 1 ? folded[0] : 0x8000_0000 | UInt32(parts.count) << 3 | UInt32(folded.count)]
    if folded.count > 1 { parts += folded }
}
table("FOLDS", "Scalars that change when case, accents and width don't count, each with what it becomes, or 0x80000000 | its place in FOLDED << 3 | how many.", index)
table("FOLDED", "What becomes of those that become several.", parts)
let a = fold("a")
table("MARKS", "Ranges of the marks that then go after a Latin, Greek or Cyrillic letter.", ranges { $0.value != 0 && fold(text(0x61, $0.value)) == a })
let raised = scalars.filter { $0.properties.uppercaseMapping.unicodeScalars.count > 1 }.flatMap { scalar in
    let capitals = scalar.properties.uppercaseMapping.unicodeScalars.map(\.value)
    return [scalar.value] + capitals + Array(repeating: 0, count: 3 - capitals.count)
}
table("RAISED", "Scalars whose capital is several, each with those, filled up to three with zeros.", raised)
table("EXTENDS", "Ranges of the marks that belong to the character before them, whatever it is.", ranges { $0.properties.isGraphemeExtend })
