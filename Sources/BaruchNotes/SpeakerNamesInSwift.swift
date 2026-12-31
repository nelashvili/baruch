import Foundation

/// The rules of `SpeakerNamer` before they moved to Blood (names.blood). They answer when the core fails, and stay for one release.
package enum SpeakerNamesInSwift {
    private static let me = SpeakerNamer.me

    /// Keeps only names the transcript backs up: each piece of evidence must be in the line it points to, in the
    /// right place in the talk, and a voice needs its own introduction or `mentionsNeeded` lines that name it.
    static func check(_ proposed: [SpeakerName], lines: [LabeledLine], participants: [String], guests: [String] = [], userName: String,
                             mentionsNeeded: Int = 2) -> [SpeakerName] {
        let labels = Set(lines.map(\.speaker)).subtracting([me])
        // Whom the user listed comes first.
        let guests = guests.filter { guest in !participants.contains { isSaid($0, guest) } }
        var found: [SpeakerName] = []
        for label in labels {
            let claims = proposed.filter { $0.label == label }
            // Two different names for one voice means the evidence is mixed.
            guard let claim = claims.first, Set(claims.map { fold($0.name) }).count == 1 else { continue }
            let evidence = claims.flatMap(\.evidence).filter { holds($0, for: label, in: lines) }
            guard let name = resolve(claim.name, said: evidence.map(\.said), introduced: evidence.contains { $0.kind == .introduced },
                                     participants: participants, guests: guests),
                  fold(name) != fold(userName) else { continue }
            let isListed = participants.contains { fold($0) == fold(name) }
            let isGuest = !isListed && guests.contains { fold($0) == fold(name) }
            // What is said as much of someone else expected doesn't tell the two apart.
            let others = (isGuest ? participants + guests : participants).filter { fold($0) != fold(name) }
            let kept = evidence.filter { evidence in
                (isGuest ? isSaid(evidence.said, name) : matches(evidence.said, name)) && !others.contains { isSaid(evidence.said, $0) }
            }
            // A name the user didn't list, said like the user's, is more likely the user being named.
            if !isListed, !fold(userName).isEmpty, kept.contains(where: { matches($0.said, userName, otherScripts: false) }) { continue }
            let strong = kept.contains { $0.kind == .introduced } || Set(kept.map(\.line)).count >= mentionsNeeded
            if strong { found.append(SpeakerName(label: label, name: name, evidence: kept.sorted { $0.line < $1.line })) }
        }
        // One name on several voices is a mistake unless each of them gave it themselves.
        let byName = Dictionary(grouping: found) { fold($0.name) }
        found = found.filter { name in
            let shared = byName[fold(name.name)] ?? []
            return shared.count == 1 || name.evidence.contains { $0.kind == .introduced }
        }
        return found.sorted { firstLine(of: $0.label, in: lines) < firstLine(of: $1.label, in: lines) }
    }

    /// The evidence is real: the name is written in that line, and the line sits where its kind says.
    static func holds(_ evidence: SpeakerName.Evidence, for label: String, in lines: [LabeledLine]) -> Bool {
        guard lines.indices.contains(evidence.line), !fold(evidence.said).isEmpty,
              containsWords(lines[evidence.line].text, evidence.said) else { return false }
        let speaker = lines[evidence.line].speaker
        switch evidence.kind {
        case .introduced:
            return speaker == label
        case .calledNext:
            // The first other voice after the line, within a few lines, is this one.
            guard speaker != label else { return false }
            let next = lines[(evidence.line + 1)...].prefix(3).first { $0.speaker != speaker }
            return next?.speaker == label
        case .namedAfter:
            guard speaker != label else { return false }
            let previous = lines[..<evidence.line].suffix(3).last { $0.speaker != speaker }
            return previous?.speaker == label
        }
    }

    /// The participant the name stands for, or the name itself when the voice introduced itself with a name not listed.
    static func resolve(_ name: String, said: [String], introduced: Bool, participants: [String], guests: [String]) -> String? {
        if let listed = (participants + guests).first(where: { fold($0) == fold(name) }) { return listed }
        for people in [participants, guests] {
            let same = people.filter { person in said.contains { isSaid($0, person) } }
            if !same.isEmpty { return same.count == 1 ? same[0] : nil }
        }
        // Speech recognition may have spelled it its own way: one participant whose name it resembles. Guests may not be there, so not theirs.
        let similar = participants.filter { participant in said.contains { matches($0, participant) } }
        if similar.count == 1 { return similar[0] }
        let cleaned = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard similar.isEmpty, introduced, !cleaned.isEmpty, cleaned.count <= 40 else { return nil }
        return cleaned
    }

    /// The spoken form could be this name: the name or a part of it in close spelling. Hebrew and Latin letters are
    /// compared by sound. Names in other scripts can't be compared, so they pass.
    static func matches(_ said: String, _ name: String, otherScripts: Bool = true) -> Bool {
        let saidWords = words(said), nameWords = words(name)
        if otherScripts, !(saidWords + nameWords).allSatisfy(isComparable) { return true }
        return isAlike(saidWords, nameWords, by: isClose)
    }

    /// The spoken form is this name or a part of it, only spelled another way.
    static func isSaid(_ said: String, _ name: String) -> Bool {
        isAlike(words(said), words(name), by: NameSoundsInSwift.isSame)
    }

    /// Every word of the shorter one is in the other: "Dana Levi" is neither Omar Levi nor Dana Cohen.
    private static func isAlike(_ said: [String], _ name: [String], by isAlike: (String, String) -> Bool) -> Bool {
        let count = said.count { spoken in name.contains { isAlike(spoken, $0) } }
        return count > 0 && count >= min(said.count, name.count)
    }

    private static func isClose(_ spoken: String, _ word: String) -> Bool {
        if NameSoundsInSwift.isSame(spoken, word) { return true }
        return isLatin(spoken) && isLatin(word) && min(spoken.count, word.count) >= 4 && distance(spoken, word) <= max(1, word.count / 4)
    }

    // MARK: Text

    /// Words in lower case without accents, for comparing names.
    package static func fold(_ text: String) -> String {
        words(text).joined(separator: " ")
    }

    package static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }
    }

    private static func containsWords(_ text: String, _ part: String) -> Bool {
        let haystack = words(text), needle = words(part)
        guard !needle.isEmpty, needle.count <= haystack.count else { return false }
        // Hebrew writes "and" together with the name: ודנה.
        return (0...(haystack.count - needle.count)).contains { start in
            (haystack[start] == needle[0] || haystack[start] == "ו" + needle[0]) && haystack[(start + 1)..<(start + needle.count)] == needle.dropFirst()
        }
    }

    private static func isLatin(_ word: String) -> Bool {
        word.unicodeScalars.allSatisfy { $0.isASCII || ("\u{00C0}"..."\u{024F}").contains($0) }
    }

    private static func isComparable(_ word: String) -> Bool {
        isLatin(word) || word.unicodeScalars.allSatisfy { $0 == "'" || ("\u{0591}"..."\u{05EA}").contains($0) }
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...b.count {
                let above = row[j]
                row[j] = min(above + 1, row[j - 1] + 1, diagonal + (a[i - 1] == b[j - 1] ? 0 : 1))
                diagonal = above
            }
        }
        return row[b.count]
    }

    private static func firstLine(of label: String, in lines: [LabeledLine]) -> Int {
        lines.firstIndex { $0.speaker == label } ?? .max
    }

    // MARK: Showing

    /// What to show for each voice: its name, or "Speaker 2", "Speaker 3"… in the order they first spoke ("Me" is 1).
    static func displayNames(for lines: [LabeledLine], names: [SpeakerName]) -> [String: String] {
        var shown: [String: String] = [me: me]
        var next = 2
        for line in lines where shown[line.speaker] == nil {
            if let name = names.first(where: { $0.label == line.speaker })?.name {
                shown[line.speaker] = name
            } else {
                shown[line.speaker] = "Speaker \(next)"
                next += 1
            }
        }
        return shown
    }
}
