import BaruchBlood
import Foundation

/// Finds the JSON in what an AI wrote, for one that can't be held to a schema.
enum JSONFinder {
    /// The longest JSON object in the text, whatever is written around it.
    static func object(in text: String) -> Data? {
        CoreFunction.findJSON.ask { $0.put(text) } read: {
            try $0.optional { place in
                let start = try place.count(), end = try place.count(), bytes = text.utf8
                guard start < end, end <= bytes.count else { throw CoreError.unreadable }
                return Data(bytes.dropFirst(start).prefix(end - start))
            }
        } orSwift: { JSONFinderInSwift.object(in: text) }
    }
}
