import Foundation

/// `Renaming` before it moved to Blood (renaming.blood). It answers when the core fails, and stays for one release.
struct RenamingInSwift {
    private let was, name: String
    /// Longer names the old one is part of. They are someone else's and stay.
    private let kept: [String]

    init(_ renaming: Renaming) {
        let (was, name) = (renaming.was, renaming.name)
        (self.was, self.name) = (was, name)
        // The new name itself too: "Dana" to "Dana Levi" leaves a "Dana Levi" that is there.
        kept = Set(renaming.others + [name]).filter { $0 != was && $0.contains(was) }.sorted { $0.count > $1.count }
    }

    /// Whole names in the same case: "Will" is a name and "will" isn't.
    func applied(to text: String) -> String {
        guard !was.isEmpty, was != name else { return text }
        var result = "", rest = text[...]
        while let found = rest.range(of: was) {
            if let whole = longer(around: found, in: text, from: rest.startIndex) {
                result += rest[..<whole.upperBound]
                rest = rest[whole.upperBound...]
            } else {
                result += rest[..<found.lowerBound] + (isWhole(found, in: text) ? name : was)
                rest = rest[found.upperBound...]
            }
        }
        return result + rest
    }

    private func longer(around found: Range<String.Index>, in text: String, from start: String.Index) -> Range<String.Index>? {
        var best: (range: Range<String.Index>, length: Int)?
        for name in kept {
            let length = name.count
            // The longest, and of equally long ones the one that starts first.
            if let best, best.length > length { break }
            var from = start
            while let range = text.range(of: name, range: from..<text.endIndex), range.lowerBound <= found.lowerBound {
                if range.upperBound >= found.upperBound, isWhole(range, in: text) {
                    if best.map({ range.lowerBound < $0.range.lowerBound }) ?? true { best = (range, length) }
                    break
                }
                from = text.index(after: range.lowerBound)
            }
        }
        return best?.range
    }

    private func isWhole(_ range: Range<String.Index>, in text: String) -> Bool {
        let first = text[range.lowerBound], last = text[text.index(before: range.upperBound)]
        if range.upperBound < text.endIndex {
            let next = text[range.upperBound]
            // Japanese and Korean put endings right after a name.
            guard !Self.isWord(next) || Self.isUnspaced(next) && !Self.isUnspaced(last) || Self.isEnding(next) && Self.isUnspaced(last) else { return false }
        }
        var before = text[..<range.lowerBound]
        if first.unicodeScalars.contains(where: { 0x5D0...0x5EA ~= $0.value }) {
            // "To Dana" and "and Dana" are one word in Hebrew. Not every such letter: with another before it, a name can be a different one.
            if before.last.map({ "למב".contains($0) }) == true { before.removeLast() }
            if before.last == "ו" { before.removeLast() }
        }
        guard let previous = before.last else { return true }
        return !Self.isWord(previous) || Self.isUnspaced(previous) && !Self.isUnspaced(first) || Self.isKana(previous) && Self.isUnspaced(first)
    }

    private static func isWord(_ character: Character) -> Bool { character.isLetter || character.isNumber }
    private static func isKana(_ character: Character) -> Bool { character.unicodeScalars.contains { 0x3040...0x309F ~= $0.value } }
    private static func isEnding(_ character: Character) -> Bool { isKana(character) || character.unicodeScalars.contains { 0xAC00...0xD7A3 ~= $0.value } }
    /// Of a script that is written without spaces, or with endings.
    private static func isUnspaced(_ character: Character) -> Bool {
        character.unicodeScalars.contains { 0x3040...0x30FF ~= $0.value || 0x3400...0x9FFF ~= $0.value || 0xAC00...0xD7A3 ~= $0.value }
    }
}
