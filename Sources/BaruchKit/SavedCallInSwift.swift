import BaruchNotes
import Foundation

/// How a saved call was searched, renamed and shared before that moved to Blood (saved_calls.blood). It answers when the core fails, and stays
/// for one release.
extension SavedCall {
    static func namesInTextInSwift(_ was: String, others: Set<String>) -> [String] {
        // "Speaker 3 · Board Room" is often just "Speaker 3" there.
        let person = was.components(separatedBy: " · ").first ?? was
        return person == was || others.contains(where: { $0.components(separatedBy: " · ").first == person }) ? [was] : [was, person]
    }

    var readableInSwift: [Line] {
        let fixes = (final?.corrections ?? []).map { Correction(heard: $0.heard, meant: $0.meant) }
        var result: [Line] = [], lastTime = Date.distantPast
        for var line in transcript {
            line.text = fixes.reduce(line.text) { $1.applied(to: $0) }
            if let last = result.last, last.isMe == line.isMe, last.name == line.name, line.time.timeIntervalSince(lastTime) < 12, last.text.count < 350,
               (last.translation == nil) == (line.translation == nil) {
                if let before = last.translation, let translation = line.translation { result[result.count - 1].translation = before + " " + translation }
                result[result.count - 1].text += " " + line.text
            } else { result.append(line) }
            lastTime = line.time
        }
        return result
    }

    func matchInSwift(_ query: String) -> String? {
        func has(_ text: String) -> Bool { text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        if has(title) { return "" }
        let summary = final?.summary ?? notes.summary
        let decisions = final?.decisions ?? notes.decisions
        let tasks = final?.actionItems.map { [$0.task, $0.owner, $0.due].compactMap { $0 }.joined(separator: " · ") } ?? []
        let found = (lookups ?? []).flatMap { [$0.query] + $0.facts.map(\.text) }
        return ([appName, participants.joined(separator: ", ")] + [summary] + decisions + tasks + readableInSwift.map(\.text) + found + (files ?? []) + [background])
            .first(where: has).map { Self.excerpt($0, around: query) }
    }

    /// Long text starts shortly before the match, so a two-line snippet shows it.
    private static func excerpt(_ text: String, around query: String) -> String {
        guard let range = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]),
              text.distance(from: text.startIndex, to: range.lowerBound) > 40 else { return text }
        let near = text.index(range.lowerBound, offsetBy: -30)
        let start = text[near..<range.lowerBound].firstIndex(where: \.isWhitespace).map(text.index(after:)) ?? near
        return "…" + text[start...]
    }

    var markdownInSwift: String {
        let locale = notesLanguage.locale, words = CallWords(notesLanguage)
        func list(_ items: [String], none: String) -> String { items.isEmpty ? none : items.map { "- \($0)" }.joined(separator: "\n") }

        let minutes = Duration.seconds(max(60, duration)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated).locale(locale))
        var parts = [
            "# \(title)",
            [began.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(locale)), minutes, appName].joined(separator: " · "),
        ]
        if !participants.isEmpty { parts.append("\(words.with): \(participants.joined(separator: ", "))") }
        if let final {
            parts += ["## \(words.summary)", final.summary.isEmpty ? words.notEnough : final.summary]
            parts += ["## \(words.decisions)", list(final.decisions, none: words.noDecisions)]
            let tasks = final.actionItems.map { item in
                let details = [item.owner, item.due].compactMap { $0 }.joined(separator: ", ")
                return "[ ] \(item.task)" + (details.isEmpty ? "" : " (\(details))")
            }
            parts += ["## \(words.actionItems)", list(tasks, none: words.noActionItems)]
        } else if !notes.summary.isEmpty {
            parts += ["## \(words.liveSummary)", notes.summary]
            if !notes.decisions.isEmpty { parts += ["## \(words.decisions)", list(notes.decisions, none: "")] }
        }
        if let files, !files.isEmpty { parts += ["## \(words.files)", list(files, none: "")] }
        if let lookups, !lookups.isEmpty {
            parts.append("## \(words.lookedUp)")
            parts += lookups.map { lookup in
                "**\(lookup.query)**\n\n" + lookup.facts.map { "- \($0.text) (\($0.source))" }.joined(separator: "\n")
            }
        }
        parts.append("## \(words.transcript)")
        parts += readable.map { line in
            let speaker = line.isMe ? line.name.map { "\($0) (\(words.inTheRoom))" } ?? words.me
                : line.name ?? words.them
            return "**\(speaker)** (\(line.time.formatted(.dateTime.hour().minute().second().locale(locale)))): \(line.text)"
        }
        return Self.withoutLinksInSwift(parts.joined(separator: "\n\n"))
    }

    static func withoutLinksInSwift(_ markdown: String) -> String {
        markdown
            .replacingOccurrences(of: "](", with: "] (")
            .replacingOccurrences(of: "][", with: "] [")
            .replacingOccurrences(of: "]:", with: "] :")
            .replacingOccurrences(of: "[[", with: "[ [")
            .replacingOccurrences(of: "<", with: "&lt;") + "\n"
    }

    /// The notes without the transcript: what someone else would want to get.
    private var sections: [(title: String?, lines: [String])] {
        let words = CallWords(notesLanguage)
        let summary = (final?.summary ?? notes.summary).split(whereSeparator: \.isNewline).map(String.init)
        let tasks = (final?.actionItems ?? []).map { item in
            // "Me" means nothing to whoever gets it.
            let isMine = ["Me", "אני"].contains(item.owner ?? "") && !userName.isEmpty
            let details = [isMine ? userName : item.owner, item.due].compactMap { $0 }.joined(separator: ", ")
            return "- \(item.task)" + (details.isEmpty ? "" : " (\(details))")
        }
        return [
            (nil, [began.formatted(.dateTime.day().month(.wide).year().locale(notesLanguage.locale))]),
            (nil, summary),
            (words.actionItems, tasks),
            (words.decisions, (final?.decisions ?? notes.decisions).map { "- \($0)" }),
        ].filter { !$0.1.isEmpty }
    }

    var plainTextInSwift: String {
        ([title] + sections.map { ($0.title.map { [$0] } ?? []).joined() + ($0.title == nil ? "" : "\n") + $0.lines.joined(separator: "\n") })
            .joined(separator: "\n\n").replacingOccurrences(of: "\n- ", with: "\n• ") + "\n"
    }

    var htmlInSwift: String {
        let safe = { (text: String) in
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        let body = sections.map { section in
            var html = section.title.map { "<h3>\(safe($0))</h3>" } ?? "", isList = false
            for line in section.lines {
                let isPoint = line.hasPrefix("- ")
                if isPoint != isList { html += isPoint ? "<ul>" : "</ul>" }
                isList = isPoint
                html += isPoint ? "<li>\(safe(String(line.dropFirst(2))))</li>" : "<p>\(safe(line))</p>"
            }
            return html + (isList ? "</ul>" : "")
        }.joined()
        return "<meta charset=\"utf-8\"><div dir=\"\(isHebrew ? "rtl" : "ltr")\"><h2>\(safe(title))</h2>\(body)</div>"
    }

    static func emailInSwift(_ title: String, _ text: String) -> String? {
        // Everything but letters and digits is escaped, so nothing said on a call can add a recipient.
        let allowed = CharacterSet(charactersIn: "a"..."z").union(.init(charactersIn: "A"..."Z")).union(.init(charactersIn: "0"..."9"))
        func escaped(_ text: String) -> String? { text.addingPercentEncoding(withAllowedCharacters: allowed) }
        guard let subject = escaped(title), let body = escaped(text.replacingOccurrences(of: "\n", with: "\r\n")) else { return nil }
        return "mailto:?subject=\(subject)&body=\(body)"
    }

    static func fileNameInSwift(_ title: String, _ date: String) -> String {
        let safe = title.map { $0 == "/" || $0 == ":" || $0.isNewline ? "-" : $0 }
        return "\(String(safe).prefix(80)) \(date).md"
    }
}
