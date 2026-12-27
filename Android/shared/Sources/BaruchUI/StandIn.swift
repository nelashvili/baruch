import Foundation

// The Mac's BaruchUI is SwiftUI. These few things in it are used by code that Android shares.

public enum TranscriptLine {
    public static var unnamed: String { "Them" }

    /// Whether a line heard in another language is reason enough for a Translation tab. A word or two may only have sounded like one.
    public static func isSurelyAnotherLanguage(_ text: String) -> Bool { text.split(whereSeparator: \.isWhitespace).count >= 3 }

    /// Words that already mean something in a transcript, so nobody can be called that.
    public static func isReserved(_ name: String) -> Bool {
        ["me", "them", "someone"].contains(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased())
    }
}

public struct NotesMarkdown {
    public static func safe(_ text: some StringProtocol) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}
