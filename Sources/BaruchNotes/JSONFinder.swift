import Foundation

/// Finds the JSON in what an AI wrote, for one that can't be held to a schema.
enum JSONFinder {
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
