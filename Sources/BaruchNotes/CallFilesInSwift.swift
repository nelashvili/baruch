import Foundation

// What CallFiles.swift and CallFile.swift worked out themselves before it moved to Blood (files.blood). It answers when the core fails, and
// stays for one release.

extension CallFiles {
    private struct Place: Hashable { var file, part: Int }

    func chosenInSwift(for words: String, length: Int, fills: Bool) -> [(file: Int, part: Int)] {
        var chosen: Set<Place> = [], left = length
        // With what goes around it.
        func size(_ place: Place) -> Int { files[place.file].parts[place.part].length + 80 }
        func add(_ place: Place) {
            guard files[place.file].parts.indices.contains(place.part), !chosen.contains(place), size(place) <= left else { return }
            chosen.insert(place)
            left -= size(place)
        }
        let all = files.indices.flatMap { file in files[file].parts.indices.map { Place(file: file, part: $0) } }
        if all.reduce(0, { $0 + size($1) }) <= length { chosen = Set(all) } else {
            let words = FileIndexInSwift.words(words).filter { $0.count > 1 || $0.contains(where: \.isNumber) }
            let ranked = files.indices.flatMap { file in files[file].index.inSwift.scores(words).map { (place: Place(file: file, part: $0.key), score: $0.value) } }
                .sorted { ($0.score, $1.place.file, $1.place.part) > ($1.score, $0.place.file, $0.place.part) }
            // Beside an answer nobody asked for the file, and there a weak match is worse than none.
            let least = fills ? 0 : max(2, (ranked.first?.score ?? 0) * 0.4)
            for (rank, found) in ranked.prefix(40).enumerated() where found.score > least {
                add(found.place)
                // What is asked for often starts in one part and goes on in the next.
                if rank < 3 { add(Place(file: found.place.file, part: found.place.part + 1)) }
                if rank < 3, fills { add(Place(file: found.place.file, part: found.place.part - 1)) }
            }
            if fills { for part in 0..<3 { for file in files.indices { add(Place(file: file, part: part)) } } }
        }
        return chosen.sorted { ($0.file, $0.part) < ($1.file, $1.part) }.map { ($0.file, $0.part) }
    }
}

extension CallFile {
    func isTouchedInSwift(by line: String) -> Bool {
        let words = Set(FileIndexInSwift.words(line)), forms = Set(words.flatMap(FileIndexInSwift.forms))
        return !nameForms.isDisjoint(with: forms) || index.inSwift.together(words) >= 3
    }

    private var nameForms: Set<String> {
        Set(FileIndexInSwift.words(stem).filter { $0.count > 3 && !$0.allSatisfy(\.isNumber) && !FileIndexInSwift.common.contains($0) }.flatMap(FileIndexInSwift.forms))
    }

    func overviewInSwift(talk: [String]) -> String {
        var seen: Set<String> = []
        let words = talk.reversed().flatMap(FileIndexInSwift.words).filter { seen.insert($0).inserted }, known = words.filter(index.inSwift.isTelling).prefix(10)
        let facts = [pages.map { "\($0) pages" }, language.map { "in \($0)" }].compactMap { $0 }.joined(separator: ", ")
        return "- \(name)" + (facts.isEmpty ? "" : " (\(facts))") + (known.isEmpty ? "" : "; words of the talk that are in it: \(known.joined(separator: ", "))")
    }

    static func partsInSwift(_ text: Text) -> [Part] {
        switch text {
        case .plain(let text, let isMarkdown): blocks(text, isMarkdown: isMarkdown).flatMap(split)
        case .blocks(let blocks): blocks.flatMap(split)
        }
    }

    private static func blocks(_ text: String, isMarkdown: Bool) -> [Block] {
        var blocks: [Block] = [], heading: String?, lines: [Substring] = [], length = 0, start = 1, isCode = false
        func close() {
            blocks.append(Block(heading: heading, line: heading == nil ? start : nil, text: lines.joined(separator: "\n")))
            (lines, length) = ([], 0)
        }
        for (number, line) in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if isMarkdown, line.hasPrefix("```") { isCode.toggle() }
            let title = isMarkdown && !isCode ? line.firstMatch(of: /^#{1,6}\s+(.+?)\s*#*$/)?.1 : nil
            // Without headings, the line number is all that says where something is, so it has to be close.
            let isEnough = heading == nil && (lines.count >= 40 || length > 900 || length > 600 && line.allSatisfy(\.isWhitespace))
            if title != nil || isEnough {
                close()
                start = number + 1
            }
            if let title { heading = String(title.prefix(100)) } else { lines.append(line); length += line.count }
        }
        close()
        return blocks
    }

    /// At most this long, cut between paragraphs, lines or words.
    static let partLength = 1_200

    private static func split(_ block: Block) -> [Part] {
        var rest = Substring(block.text.trimmingCharacters(in: .whitespacesAndNewlines)), parts: [Part] = []
        while !rest.isEmpty {
            var end = rest.index(rest.startIndex, offsetBy: partLength, limitedBy: rest.endIndex) ?? rest.endIndex
            if end < rest.endIndex {
                let half = rest.index(rest.startIndex, offsetBy: partLength / 2), later = rest[half..<end]
                end = ["\n\n", "\n", ". ", " "].lazy.compactMap { later.range(of: $0, options: .backwards)?.upperBound }.first ?? end
            }
            let text = rest[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { parts.append(Part(page: block.page, heading: block.heading, line: block.line, text: text)) }
            rest = rest[end...]
        }
        return parts
    }
}

/// Which words are in which part, to find the parts that matter without asking anyone.
struct FileIndexInSwift: Sendable {
    private var places: [String: [Int: Int]] = [:]
    private let count: Int

    init(_ texts: [String]) {
        count = texts.count
        var known: [String: [String]] = [:]
        for (number, text) in texts.enumerated() {
            for word in Self.words(text) {
                let forms = known[word] ?? Self.forms(word)
                known[word] = forms
                for form in forms { places[form, default: [:]][number, default: 0] += 1 }
            }
        }
    }

    /// Where a word is: as it is, or else without what Hebrew puts in front.
    private func parts(with word: String) -> [Int: Int]? { Self.forms(word).lazy.compactMap { places[$0] }.first }

    /// How much each part has of the words, rare ones counting most (BM25, without the length: the parts are alike).
    func scores(_ words: [String]) -> [Int: Double] {
        var scores: [Int: Double] = [:]
        for word in Set(words) {
            guard let found = parts(with: word) else { continue }
            let weight = log(1 + (Double(count - found.count) + 0.5) / (Double(found.count) + 0.5))
            for (part, times) in found { scores[part, default: 0] += weight * Double(times) * 2.2 / (Double(times) + 1.2) }
        }
        return scores
    }

    /// Whether the word says something about this file: it is in it, but not all over it.
    func isTelling(_ word: String) -> Bool {
        guard word.count > 3 || word.contains(where: \.isNumber), !Self.common.contains(word), let found = parts(with: word) else { return false }
        return count < 6 || found.count * 4 <= count
    }

    /// The most telling words that one part has together.
    func together(_ words: Set<String>) -> Int {
        var found: [Int: Int] = [:]
        for word in words where isTelling(word) { for part in (parts(with: word) ?? [:]).keys { found[part, default: 0] += 1 } }
        return found.values.max() ?? 0
    }

    // MARK: Words

    static func words(_ text: String) -> [String] {
        var words: [String] = [], word = String.UnicodeScalarView()
        func close() {
            if !word.isEmpty { words.append(String(word)) }
            word = .init()
        }
        for scalar in text.lowercased().unicodeScalars {
            switch scalar {
            case "\u{05BE}": close()  // The Hebrew hyphen.
            // Vowel points, which some files have and speech recognition never writes; and marks inside a word.
            case "\u{0591}"..."\u{05C7}", "'", "’", "\"", "״", "׳": continue
            default: if scalar.properties.isAlphabetic || scalar.properties.numericType != nil { word.append(scalar) } else { close() }
            }
        }
        close()
        return words
    }

    /// The word without its ending, and for Hebrew also without the letters for "and", "the", "in", "to" and such in front.
    static func forms(_ word: String) -> [String] {
        guard let first = word.unicodeScalars.first else { return [] }
        if ("\u{05D0}"..."\u{05EA}").contains(first) {
            func base(_ word: Substring) -> String {
                for ending in ["ים", "ות", "ה"] where word.count - ending.count >= 3 && word.hasSuffix(ending) { return String(word.dropLast(ending.count)) }
                let plain = ["ם": "מ", "ן": "נ", "ץ": "צ", "ף": "פ", "ך": "כ"][String(word.suffix(1))]
                return plain.map { word.dropLast() + $0 } ?? String(word)
            }
            var forms = [base(word[...])], rest = word[...]
            for _ in 0..<3 where rest.count > 3 && "והבלמשכ".contains(rest.first!) {
                rest = rest.dropFirst()
                if !forms.contains(base(rest)) { forms.append(base(rest)) }
            }
            return forms
        }
        for ending in ["ments", "ment", "ings", "ing", "ied", "ies", "ed", "es", "s", "e", "y"] where word.count - ending.count >= 4 && word.hasSuffix(ending) {
            let base = word.dropLast(ending.count)
            return [String(base.count > 4 && base.hasSuffix("e") ? base.dropLast() : base)]
        }
        return [word]
    }

    /// Long enough to seem telling, and never so.
    static let common = Set(words("""
        about after again also another because been before being between both call check could does doing done down each even every find first from going good \
        have here into just know last like little look made make many maybe mean more most much need next okay only other over people please point really right \
        said same say should some something still such sure take talk tell than thank thanks that their them then there these they thing things think this those \
        time today tomorrow very want week well were what when where which while will with work would yeah year your yesterday \
        אבל אולי אותו אותה אחרי איזה איך אמר אנחנו אפשר בבקשה בסדר בעצם גם הזה הזאת היה היום היתה הייתה הרבה הם זאת טוב יותר יודע יודעת יכול כדי כאן כמה \
        כמו כרגע לפני לנו לעשות למה מאוד מה מחר מישהו מתי משהו נראה עוד עכשיו עם על צריך צריכים רגע רוצה רק שלהם שלו שלי שלך שלנו תודה אתם אתמול כל
        """))
}
