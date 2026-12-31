import BaruchKit
import Foundation
import NaturalLanguage
import Synchronization

/// Finds calls by separate words, where the app's own search looks for the exact text. Calls with more of the words, and with rarer ones, come first.
struct CallSearch {
    /// A piece of a call: where it is, and what it says.
    struct Passage {
        var place: String
        var text: String
    }

    var words = ""
    var person = ""
    /// Calls that began in this time.
    var after: Date?, before: Date?

    /// Every call that fits, best first. `passages` says where the words are; it takes longer, so only what is shown needs it.
    func hits(in calls: [CallReader.Call]) -> [CallReader.Call] {
        let calls = calls.filter { call in
            (after.map { call.call.began >= $0 } ?? true) && (before.map { call.call.began < $0 } ?? true) && has(person, in: call.call)
        }
        let terms = Self.terms(words)
        guard !terms.isEmpty else { return words.contains(where: { !$0.isWhitespace }) ? [] : calls }

        // Which of the words each call has at all, and which in its title or notes: that is what it was about.
        let found = Self.each(calls) { call -> (all: Set<Int>, noted: Set<Int>) in
            let noted = Self.matches(terms, in: Self.noted(of: call.call).map(\.text).joined(separator: "\n"))
            // As it was heard, with the corrections beside it: putting them in place takes long.
            let said = call.call.transcript.map(\.text) + (call.call.final?.corrections ?? []).map(\.meant)
            return (noted.union(Self.matches(terms, in: said.joined(separator: "\n"))), noted)
        }
        let weights = terms.indices.map { term in log(1 + Double(calls.count) / Double(max(1, found.count { $0.all.contains(term) }))) }
        func weight(_ matched: Set<Int>) -> Double { matched.sorted().reduce(0) { $0 + weights[$1] } }
        return zip(calls, found).filter { !$1.all.isEmpty }.map { ($0, weight($1.all) + weight($1.noted) / 4) }
            .sorted { ($0.1, $0.0.call.began) > ($1.1, $1.0.call.began) }.map(\.0)
    }

    /// The up to three pieces of the call that have most of the words.
    func passages(of call: SavedCall) -> [Passage] {
        let terms = Self.terms(words)
        guard !terms.isEmpty else { return [] }
        let all = Self.noted(of: call) + call.readable.enumerated().map { Passage(place: "line \($0 + 1), \(CallText.speaker($1, in: call))", text: $1.text) }
        return all.enumerated().map { ($0.offset, $0.element, Self.matches(terms, in: $0.element.text).count) }.filter { $0.2 > 0 }
            .sorted { ($0.2, $1.0) > ($1.2, $0.0) }.prefix(3).sorted { $0.0 < $1.0 }
            .map { Passage(place: $0.1.place, text: Self.excerpt($0.1.text, terms)) }
    }

    /// On all cores.
    private static func each<In: Sendable, Out: Sendable>(_ items: [In], _ work: @Sendable (In) -> Out) -> [Out] {
        let results = Mutex<[Out?]>(Array(repeating: nil, count: items.count))
        DispatchQueue.concurrentPerform(iterations: items.count) { index in
            let result = autoreleasepool { work(items[index]) }
            results.withLock { $0[index] = result }
        }
        return results.withLock { $0.map { $0! } }
    }

    private func has(_ person: String, in call: SavedCall) -> Bool {
        let terms = Self.terms(person)
        guard !terms.isEmpty else { return !person.contains { !$0.isWhitespace } }
        return Self.people(in: call).contains { Self.matches(terms, in: $0).count == terms.count }
    }

    static func people(in call: SavedCall) -> [String] {
        var people = call.participants
        for name in call.transcript.compactMap(\.name) where !people.contains(name) { people.append(name) }
        return people
    }

    private static func noted(of call: SavedCall) -> [Passage] {
        var all = [Passage(place: "title", text: call.title), Passage(place: "app", text: call.appName),
                   Passage(place: "people", text: people(in: call).joined(separator: ", ")),
                   Passage(place: "summary", text: call.final?.summary ?? call.notes.summary)]
        all += (call.final?.decisions ?? call.notes.decisions).map { Passage(place: "decision", text: $0) }
        all += call.final?.actionItems.map { Passage(place: "action item", text: CallText.item($0)) } ?? call.notes.followUps.map { Passage(place: "follow-up", text: $0) }
        all += (call.lookups ?? []).flatMap { lookup in [lookup.query] + lookup.facts.map(\.text) }.map { Passage(place: "looked up", text: $0) }
        all += (call.files ?? []).map { Passage(place: "file", text: $0) }
        all.append(Passage(place: "background", text: call.background))
        return all
    }

    // MARK: Words

    /// One word that was asked for, in the forms that count as it.
    struct Term { var forms: [[UInt8]]; var isPartOfWord = false }

    /// What may stand before a Hebrew word and be written with it: and, the, in, as, to, from, that. The second byte of each; the first is 0xD7.
    private static let hebrewPrefixes = Set("והבכלמש".utf8.enumerated().filter { $0.offset % 2 == 1 }.map(\.element))
    private static let space = UInt8(ascii: " ")

    /// Thai and Lao, Burmese, Khmer, Japanese, Chinese, and Korean, which adds its endings to Latin words.
    private static let unspaced: [ClosedRange<UInt32>] = [0xE00...0xEFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3005...0x3007, 0x3040...0x30FF, 0x3400...0x9FFF, 0xAC00...0xD7A3, 0x20000...0x3FFFF]

    /// Small letters without accents, vowel signs and quotes, and one space for everything that is no letter or number. It begins and ends with one.
    static func fold(_ text: String) -> [UInt8] {
        var bytes = [space]
        bytes.reserveCapacity(text.utf8.count + 2)
        if !fold(text.unicodeScalars, into: &bytes, isFolded: false) {
            bytes = [space]
            let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            _ = fold(folded.unicodeScalars, into: &bytes, isFolded: true)
        }
        if bytes.last != space { bytes.append(space) }
        return bytes
    }

    /// False if there is a letter that Foundation has to fold first, which is slow. English and Hebrew need none of that.
    private static func fold(_ scalars: String.UnicodeScalarView, into bytes: inout [UInt8], isFolded: Bool) -> Bool {
        var wasLatin = false, wasUnspaced = false
        for scalar in scalars {
            // Latin words and numbers stand right beside these letters, and are words of their own.
            let isLatin = scalar.value < 0x80, isUnspaced = scalar.value >= 0xE00 && unspaced.contains { $0.contains(scalar.value) }
            if isLatin && wasUnspaced || isUnspaced && wasLatin, bytes.last != space { bytes.append(space) }
            (wasLatin, wasUnspaced) = (isLatin, isUnspaced)
            switch scalar.value {
            case 0x61...0x7A, 0x30...0x39: bytes.append(UInt8(scalar.value))
            case 0x41...0x5A: bytes.append(UInt8(scalar.value) + 32)
            case 0x5D0...0x5EA: bytes.append(contentsOf: UTF8.encode(scalar)!)
            // Quotes, in Hebrew abbreviations too, and Hebrew's vowel signs. The one like a hyphen, 0x5BE, parts words.
            case 0x22, 0x27, 0x60, 0xB4, 0x2018...0x201F, 0x5F3, 0x5F4, 0x591...0x5BD, 0x5BF, 0x5C1, 0x5C2, 0x5C4, 0x5C5, 0x5C7: break
            case 0..<0x80, 0x2000...0x206F, 0x5BE: if bytes.last != space { bytes.append(space) }
            default:
                guard isFolded else { return false }
                let kind = scalar.properties.generalCategory
                if scalar.properties.isAlphabetic || scalar.properties.numericType != nil || [.nonspacingMark, .spacingMark].contains(kind) {
                    bytes.append(contentsOf: UTF8.encode(scalar)!)
                } else if bytes.last != space { bytes.append(space) }
            }
        }
        return true
    }

    /// Chinese, Japanese, Thai, Lao, Burmese and Khmer have no spaces between words, so a search for two would find only both together.
    private static func apart(_ text: String) -> String {
        func isUnspaced(_ letter: Character) -> Bool { letter.unicodeScalars.first.map { scalar in !(0xAC00...0xD7A3).contains(scalar.value) && unspaced.contains { $0.contains(scalar.value) } } ?? false }
        guard text.contains(where: isUnspaced) else { return text }
        var words: [String] = [], rest = text[...]
        while let first = rest.first {
            let kind = isUnspaced(first), piece = String(rest.prefix { isUnspaced($0) == kind })
            rest = rest.dropFirst(piece.count)
            // What is between them stays as it is, or Q3 would become two words.
            guard kind else {
                if piece.contains(where: { $0.isLetter || $0.isNumber }) { words.append(piece) }
                continue
            }
            let tokenizer = NLTokenizer(unit: .word)
            tokenizer.string = piece
            words += tokenizer.tokens(for: piece.startIndex..<piece.endIndex).map { String(piece[$0]) }
        }
        // Short words in Hiragana, such as の, are in nearly every line.
        let telling = words.filter { $0.count > 2 || !$0.unicodeScalars.allSatisfy { (0x3040...0x309F).contains($0.value) } }
        return (telling.isEmpty ? words : telling).joined(separator: " ")
    }

    static func terms(_ text: String) -> [Term] {
        var seen: Set<[UInt8]> = []
        return fold(apart(text)).split(separator: space).map(Array.init).filter { seen.insert($0).inserted }.map { word in
            if word.allSatisfy({ $0 < 0x80 }) {
                let isPlural = word.count > 2 && word.last == UInt8(ascii: "s") && word.dropLast().last != UInt8(ascii: "s")
                return Term(forms: [word] + (isPlural ? [word.dropLast()] : []))
            }
            guard isHebrew(word) else { return Term(forms: [word], isPartOfWord: true) }  // Other scripts may not have spaces between words.
            return Term(forms: [word] + (word.count > 8 && hebrewPrefixes.contains(word[1]) ? [Array(word.dropFirst(2))] : []))
        }
    }

    private static func isHebrew(_ word: [UInt8]) -> Bool { String(decoding: word, as: UTF8.self).unicodeScalars.allSatisfy { (0x5D0...0x5EA).contains($0.value) } }

    /// The numbers of the terms that the text has.
    static func matches(_ terms: [Term], in text: String) -> Set<Int> {
        guard !text.isEmpty else { return [] }
        let bytes = fold(text)
        return Set(terms.indices.filter { index in terms[index].forms.contains { has($0, in: bytes, anywhere: terms[index].isPartOfWord) } })
    }

    /// At the beginning of a word, also after what Hebrew writes before it. One or two letters have to be the whole word, but AI is also in AIs and AI's.
    private static func has(_ form: [UInt8], in bytes: [UInt8], anywhere: Bool) -> Bool {
        let isLatin = form[0] < 0x80, isShort = form.count <= (isLatin ? 2 : 4)
        return bytes.withUnsafeBytes { all in
            var from = 0
            while from < all.count, let place = memmem(all.baseAddress! + from, all.count - from, form, form.count) {
                let start = UnsafeRawPointer(place) - all.baseAddress!
                from = start + 1
                if anywhere { return true }
                if isShort {
                    let end = start + form.count
                    guard all[end] == space || isLatin && form.count == 2 && all[end] == UInt8(ascii: "s") && all[end + 1] == space else { continue }
                    if !isLatin {
                        if all[start - 1] == space { return true }
                        continue
                    }
                }
                var before = start - 1
                for _ in 0..<3 where all[before] != space && before > 1 && all[before - 1] == 0xD7 && hebrewPrefixes.contains(all[before]) { before -= 2 }
                if all[before] == space { return true }
            }
            return false
        }
    }

    /// Long text from shortly before the first of the words.
    private static func excerpt(_ text: String, _ terms: [Term], most: Int = 240) -> String {
        let text = CallText.line(text)
        guard text.count > most else { return text }
        let words = text.split(separator: " ")
        let first = words.firstIndex { !matches(terms, in: String($0)).isEmpty } ?? 0
        var start = max(0, first - 8), rest = words[start...].joined(separator: " ")
        if matches(terms, in: String(rest.prefix(most))).isEmpty {
            // Without spaces a whole line is one word, so the place in it is looked for in steps.
            let letters = Array(words[first])
            let place = stride(from: 0, to: letters.count, by: 40).first { !matches(terms, in: String(letters[$0..<min($0 + 80, letters.count)])).isEmpty } ?? 0
            start = first + place
            rest = String(letters[place...]) + words[(first + 1)...].map { " " + $0 }.joined()
        }
        return (start > 0 ? "…" : "") + rest.prefix(most) + (rest.count > most ? "…" : "")
    }
}
