import Foundation

/// Whether two words are one name, also when one is in Hebrew letters and the other in Latin ones: name_sounds.blood in Swift, for when the
/// core fails. Both take words as `SpeakerNamesInSwift.words` gives them.
///
/// Hebrew leaves most vowels out, so a Hebrew letter has a few ways to be written, and between two letters there may be an "a" or an "e" that
/// Hebrew doesn't show. Any other vowel has to be in the Hebrew word: דנה is Dana and not Dina, and דינה is Dina and not Dana. Names that
/// don't follow this are in a list. When in doubt two words are two names.
package enum NameSoundsInSwift {
    package static func isSame(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let first = scalars(a), second = scalars(b)
        guard !first.isEmpty, !second.isEmpty else { return false }
        switch (first.allSatisfy(isHebrew), second.allSatisfy(isHebrew)) {
        case (true, true): return forms(first).contains { one in forms(second).contains { spelled(one) == spelled($0) } }
        case (true, false): return second.allSatisfy(isPlain) && forms(first).contains { isSame(hebrew: $0, latin: second) }
        case (false, true): return first.allSatisfy(isPlain) && forms(second).contains { isSame(hebrew: $0, latin: first) }
        case (false, false): return first.allSatisfy(isPlain) && second.allSatisfy(isPlain) && sound(first) == sound(second)
        }
    }

    /// Without the points of Hebrew.
    private static func scalars(_ word: String) -> [UInt32] { word.unicodeScalars.map(\.value).filter { !(0x591...0x5C7).contains($0) } }
    private static func isHebrew(_ c: UInt32) -> Bool { (0x5D0...0x5EA).contains(c) || c == 0x27 }
    private static func isPlain(_ c: UInt32) -> Bool { (0x61...0x7A).contains(c) || c == 0x27 }
    private static func text(_ scalars: some Sequence<UInt32>) -> String { String(String.UnicodeScalarView(scalars.compactMap(Unicode.Scalar.init))) }
    private static func codes(_ text: String) -> [UInt32] { text.unicodeScalars.map(\.value) }

    /// The word, and without the "and" that Hebrew writes together with it.
    private static func forms(_ word: [UInt32]) -> [[UInt32]] {
        word.count >= 4 && word[0] == vav ? [word, Array(word.dropFirst())] : [word]
    }

    private static let alef: UInt32 = 0x5D0, he: UInt32 = 0x5D4, vav: UInt32 = 0x5D5, yod: UInt32 = 0x5D9, ayin: UInt32 = 0x5E2, geresh: UInt32 = 0x27

    /// Hebrew with the spellings that vary written in one way: דוויד and דויד, עומרי and עמרי.
    private static func spelled(_ word: [UInt32]) -> [UInt32] {
        var result: [UInt32] = []
        for c in word where !(c == result.last && (c == vav || c == yod)) { result.append(c) }
        if result.count >= 5, result[0] == ayin, result[1] == vav { result.remove(at: 1) }
        return result
    }

    /// Latin with the spellings that sound alike written in one way: Rafy and Raffi, Sarah and Sara, John and Jon.
    private static func sound(_ word: [UInt32]) -> [UInt32] {
        let c = codes("c")[0], h = codes("h")[0], k = codes("k")[0], y = codes("y")[0], i = codes("i")[0]
        var result: [UInt32] = []
        for (place, letter) in word.enumerated() where letter != geresh {
            let next = place + 1 < word.count ? word[place + 1] : 0
            if letter == h, place > 0, isVowel(word[place - 1]), !isVowel(next) { continue }
            if letter == h, result.last == codes("p")[0] { result[result.count - 1] = codes("f")[0]; continue }
            let sound = letter == c && next != h ? k : letter == y && place > 1 && next == 0 ? i : letter
            if sound != result.last { result.append(sound) }
        }
        return result
    }

    private static func isVowel(_ c: UInt32) -> Bool { codes("aeiouy").contains(c) }

    // MARK: Hebrew and Latin

    private static func isSame(hebrew: [UInt32], latin: [UInt32]) -> Bool {
        guard hebrew.count >= 2, latin.count >= 2 else { return false }
        let word = text(hebrew), name = text(latin)
        if exceptions.contains(where: { $0.0 == word && $0.1.split(separator: " ").contains { $0 == name } }) { return true }
        // Doubled letters are one sound, but for two vowels that are.
        var letters: [UInt32] = []
        for c in codes(name.replacing("ee", with: "i").replacing("oo", with: "u").replacing("x", with: "ks").replacing("ck", with: "k").replacing("'", with: "")) where c != letters.last { letters.append(c) }
        return fits(hebrew, 0, 0, letters[...])
    }

    /// Whether the Latin letters left can be what the Hebrew word says from this letter on. `before` is the last one that isn't left.
    private static func fits(_ word: [UInt32], _ place: Int, _ before: UInt32, _ left: ArraySlice<UInt32>) -> Bool {
        if place == word.count { return left.isEmpty }
        guard hasVowel(word, place, before, left.first ?? 0) else { return false }
        let isMarked = place + 1 < word.count && word[place + 1] == geresh
        let next = place + (isMarked ? 2 : 1)
        for way in ways(word, place, isMarked: isMarked, isLast: next == word.count) {
            let way = codes(way)
            guard left.starts(with: way) else { continue }
            let rest = left.dropFirst(way.count), last = way.last ?? before
            if rest.first == codes("h")[0], let end = way.last, codes("ckpst").contains(end) { continue }  // One sound: כהן isn't Chen.
            if fits(word, next, last, rest) { return true }
            // A vowel that Hebrew leaves out. One after a vowel would be written.
            // One before an "o" or "u" is written too: רות isn't Reut.
            if next < word.count, way.isEmpty || !isVowel(way.last!) || isGlide(word, place, way), let c = rest.first, c == codes("a")[0] || c == codes("e")[0],
               way.isEmpty || word[next] == alef || word[next] == ayin || rest.dropFirst().first.map(codes("ou").contains) != true,
               fits(word, next, c, rest.dropFirst()) { return true }
        }
        return false
    }

    /// א and ע are there for a vowel, but at the end: אמיר isn't Meir, מאיה isn't Mia and רעות isn't Ruth. The one of אל is an "e", so מיכאל
    /// isn't Michal.
    private static func hasVowel(_ word: [UInt32], _ place: Int, _ before: UInt32, _ next: UInt32) -> Bool {
        let c = word[place], a = codes("a")[0], e = codes("e")[0]
        if place == 0 { return c != alef && c != ayin || isVowel(next) }
        guard c == alef || c == ayin, place + 1 < word.count else { return true }
        if c == alef, place + 2 == word.count, word[place + 1] == 0x5DC { return before == e || next == e }
        return isVowel(before) || next == a || next == e
    }

    /// A י that is a consonant, as in מעיין and יעל.
    private static func isGlide(_ word: [UInt32], _ place: Int, _ way: [UInt32]) -> Bool {
        way == codes("y") && (place == 0 || [alef, ayin, yod].contains(word[place - 1]))
    }

    private static func ways(_ word: [UInt32], _ place: Int, isMarked: Bool, isLast: Bool) -> [String] {
        let c = word[place]
        if isMarked { return (marked.first { $0.0 == c }?.1 ?? "").split(separator: " ").map(String.init) }
        switch c {
        case alef where isLast: return place > 0 && word[place - 1] == yod ? ["a", "ah", ""] : ["a", "ah"]  // Such as שגיא.
        case alef, ayin: return [""]
        case he where isLast: return place > 0 && word[place - 1] == yod ? ["a", "ah", "e", "eh"] : ["a", "ah"]
        case 0x5E9 where place + 1 < word.count && word[place + 1] == 0x5D7: return ["sh", "sch"]  // שחר isn't Sahar.
        case vav where place == 0: return ["v", "w"]
        case vav: return ["v", "w", "o", "u", "ou"]
        case yod where place == 0: return ["y", "j", "i", "yi"]
        case yod where place + 1 < word.count && word[place + 1] == yod: return [""]
        case yod: return ["i", "y", "yi", "ie"]
        default: return (plain.first { $0.0 == c }?.1 ?? "").split(separator: " ").map(String.init)
        }
    }

    private static let plain = table([
        "ב": "b v", "ג": "g", "ד": "d", "ה": "h", "ז": "z", "ח": "h ch kh", "ט": "t th", "כ": "k c ch kh", "ך": "k c ch kh", "ל": "l", "מ": "m", "ם": "m", "נ": "n", "ן": "n",
        "ס": "s c", "פ": "p f ph", "ף": "f ph p", "צ": "tz ts z", "ץ": "tz ts z", "ק": "k c q", "ר": "r", "ש": "sh s sch", "ת": "t th",
    ])
    /// With a geresh after them.
    private static let marked = table(["ג": "j g", "ז": "zh j", "צ": "ch", "ץ": "ch", "ת": "th"])
    private static func table(_ letters: KeyValuePairs<String, String>) -> [(UInt32, String)] { letters.map { (codes($0.key)[0], $0.value) } }

    /// Names whose Latin spelling has a vowel that the Hebrew one leaves out, or that are written as in another language.
    static let exceptions: [(String, String)] = [
        ("כהן", "cohen kohen cohn"), ("משה", "moshe"), ("שלמה", "shlomo"), ("יעקב", "yaakov yakov jacob"), ("נעמי", "naomi noemi"), ("דוד", "david"), ("מרים", "miriam"), ("רבקה", "rivka rivkah"),
        ("גדעון", "gideon"), ("אהרן", "aharon aaron"), ("אהרון", "aaron"), ("בנימין", "binyamin benjamin"), ("שמעון", "shimon"), ("יהושע", "yehoshua"), ("עמרי", "omri"), ("גיא", "guy"), ("נח", "noah noach"),
        ("יצחק", "isaac"), ("איתן", "etan"), ("נסים", "nissim"), ("מזרחי", "mizrahi mizrachi"), ("מייקל", "michael"), ("ג'ון", "john"), ("דיוויד", "david"), ("דייוויד", "david"), ("סטיב", "steve"), ("מייק", "mike"),
        ("ג'יימס", "james"), ("כריס", "chris"), ("ג'ו", "joe"), ("פיטר", "peter"), ("פול", "paul"), ("סטיבן", "steven stephen"), ("אנדרו", "andrew"), ("קווין", "kevin"), ("ג'ניפר", "jennifer"), ("לורה", "laura"),
        ("שון", "sean shawn shaun"), ("ג'ורג'", "george"), ("קייט", "kate"), ("ג'יין", "jane"), ("איאן", "ian"), ("ריצ'רד", "richard"), ("וויליאם", "william"), ("ג'סיקה", "jessica"), ("יגאל", "yigal igal"), ("דוויד", "david"),
    ]
}
