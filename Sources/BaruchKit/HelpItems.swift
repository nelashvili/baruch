import Foundation

/// Help from the host in pieces: paragraphs with blank lines between them, and each point of a list. So what the user put away
/// stays away when something new comes before or after it.
struct HelpItems {
    /// With whether a blank line comes before.
    private var items: [(text: String, isApart: Bool)] = []

    init(_ text: String) {
        var isApart = false, isCode = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            let isBlank = line.allSatisfy(\.isWhitespace), isPoint = line.wholeMatch(of: /[-*•+]\s+.+/) != nil
            if isBlank, !isCode { isApart = true; continue }
            // What is indented goes on with the point above it.
            if items.isEmpty || !isCode && (isApart || isPoint) { items.append((line, isApart)) } else { items[items.count - 1].text += "\n" + line }
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { isCode.toggle() }
            isApart = false
        }
    }

    var texts: [String] { items.map(\.text) }

    /// The rest, without what the user put away. `growing` was the last of it, perhaps not whole yet.
    func without(_ hidden: Set<String>, growing: String?) -> String {
        items.filter { item in !hidden.contains(item.text) && growing.map { !item.text.hasPrefix($0) } ?? true }
            .reduce("") { $0 + ($0.isEmpty ? "" : $1.isApart ? "\n\n" : "\n") + $1.text }
    }
}
