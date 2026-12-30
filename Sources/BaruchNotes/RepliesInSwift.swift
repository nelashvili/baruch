import Foundation

// Reading replies before it moved to Blood (memory.blood, replies.blood, json_finder.blood). These answer when the core fails, and stay for
// one release.

/// Finds the JSON in what an AI wrote.
enum JSONFinderInSwift {
    /// The longest JSON object in the text, whatever is written around it.
    static func object(in text: String) -> Data? {
        let bytes = Array(text.utf8)
        var best: Data?
        var start = 0
        while let open = bytes[start...].firstIndex(of: UInt8(ascii: "{")) {
            start = open + 1
            guard let end = end(of: open, in: bytes) else { continue }
            let object = Data(bytes[open...end])
            guard (try? JSONSerialization.jsonObject(with: object)) is [String: Any] else { continue }
            if object.count > best?.count ?? 0 { best = object }
            start = end + 1
        }
        return best
    }

    /// Where the brace at `open` is closed, leaving out braces inside strings.
    private static func end(of open: Int, in bytes: [UInt8]) -> Int? {
        var depth = 0, isInString = false, isEscaped = false
        for i in open..<bytes.count {
            if isEscaped { isEscaped = false; continue }
            switch bytes[i] {
            case UInt8(ascii: "\\") where isInString: isEscaped = true
            case UInt8(ascii: "\""): isInString.toggle()
            case UInt8(ascii: "{") where !isInString: depth += 1
            case UInt8(ascii: "}") where !isInString:
                depth -= 1
                if depth == 0 { return i }
            default: break
            }
        }
        return nil
    }
}

enum LineTranslationInSwift {
    /// Whether the model talked instead of translating, which would look like something said on the call: in paragraphs, or
    /// at far greater length. A short wrong answer gets through.
    static func saysMore(_ reply: String, than original: String) -> Bool {
        func words(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }
        return reply.trimmingCharacters(in: .whitespacesAndNewlines).contains("\n\n") && !original.contains("\n\n") || words(reply) > words(original) * 3 + 8
    }

    /// Without what the model puts around it: the tags of the prompt, and quotation marks that weren't in the original.
    static func cleaned(_ reply: String, of original: String) -> String {
        var text = reply.replacing(/<\/?line>/, with: "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for (open, close) in [("\"", "\""), ("“", "”"), ("„", "”")]
        where text.count > 2 && text.hasPrefix(open) && text.hasSuffix(close) && !original.hasPrefix(open) && !text.dropFirst().dropLast().contains(open) {
            text = String(text.dropFirst().dropLast())
        }
        return text
    }
}

enum RepliesInSwift {
    static func wordCount(of text: String) -> Int {
        let dense = text.unicodeScalars.count { (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value) }
        return text.split(whereSeparator: \.isWhitespace).count + dense / 2
    }

    static func hints(in text: String) -> [Hint] {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = lines.first, first.hasPrefix("- ") || first.hasPrefix("+ ") else { return [] }
        return lines.compactMap { line in
            guard line.hasPrefix("- ") || line.hasPrefix("+ ") else { return nil }
            return Hint(text: String(line.dropFirst(2)), isCovered: line.hasPrefix("+"))
        }
    }

    static func mergedBriefing(_ briefing: String, into background: String) -> String {
        let briefing = briefing.trimmingCharacters(in: .whitespacesAndNewlines)
        let background = background.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !briefing.isEmpty else { return background }
        let block = "Briefing looked up before the call:\n" + briefing
        return background.isEmpty ? block : background + "\n\n" + block
    }

    static func briefing(in reply: String) -> String? {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text.contains(Prompts.nothingFound) ? nil : text
    }
}

struct CallMemoryInSwift {
    var facts: [String]

    /// In characters. A full one is written again, shorter; whatever the model does, it never gets longer than `most`.
    static let most = 6_000, mostAdded = 3_000

    var length: Int { facts.reduce(0) { $0 + $1.count + 3 } }

    /// `isWhole` if the model was asked to write all of it again.
    mutating func update(with new: [String], isWhole: Bool) {
        let new = new.flatMap { $0.split(whereSeparator: \.isNewline) }.compactMap { line in
            let fact = line.trimmingCharacters(in: .whitespaces)
            let text = fact.hasPrefix("- ") ? String(fact.dropFirst(2)) : fact
            return text.isEmpty ? nil : String(text.prefix(300))
        }
        // Far too short means that only the new ones came back, and the rest must not go.
        if isWhole, new.reduce(0, { $0 + $1.count }) > length / 5 {
            facts = new
        } else {
            var length = 0
            facts += new.filter { !facts.contains($0) }.prefix { length += $0.count + 3; return length <= Self.mostAdded }
        }
        while length > Self.most { facts.removeFirst() }
    }
}

struct CorrectionInSwift {
    var heard, meant: String

    func applied(to text: String) -> String {
        var text = text, from = text.startIndex
        while let range = Self.range(of: heard, in: text, from: from) {
            // A capital at the start of a sentence stays one.
            let isCapital = text[range.lowerBound].isUppercase && heard.first?.isLowercase == true
            let new = isCapital ? meant.prefix(1).uppercased() + meant.dropFirst() : meant
            let start = text.distance(from: text.startIndex, to: range.lowerBound)
            text.replaceSubrange(range, with: new)
            from = text.index(text.startIndex, offsetBy: start + new.count)
        }
        return text
    }

    /// Whole words only, so "bat" isn't found in "battery".
    static func range(of words: String, in text: String, from: String.Index? = nil) -> Range<String.Index>? {
        guard !words.isEmpty else { return nil }
        var start = from ?? text.startIndex
        while let range = text.range(of: words, options: .caseInsensitive, range: start..<text.endIndex) {
            let before = range.lowerBound > text.startIndex ? text[text.index(before: range.lowerBound)] : " "
            let after = range.upperBound < text.endIndex ? text[range.upperBound] : " "
            if !before.isLetter, !before.isNumber, !after.isLetter, !after.isNumber { return range }
            start = range.upperBound
        }
        return nil
    }
}
