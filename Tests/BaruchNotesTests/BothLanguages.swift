import BaruchBlood
import Foundation
import Testing
@testable import BaruchNotes

/// Holds what moved to Blood to the Swift it was ported from, on made-up text with letters of every kind. Not on marks
/// without a letter before them, where Foundation and Blood differ in ways that no real text shows.
struct BothLanguages {
    static let alphabets = [
        "abcdefghiXYZ  ''", "éÉe\u{301}\u{308}ßıİŁøﬁ ", "אבגדהוזלמנרשתש\u{5B0}ב\u{5BC}  ", "ابتمحدم\u{64E}ب\u{651} ", "ДанаЁйї ", "田中さんハナﾊﾅカ\u{3099} ", "김민수\u{1100}\u{1161} ",
        "👩🏽\u{200D}💻👍 ", "①½²٣３1 ", "-.,:!?’׳״…\n\r\t\u{A0}\u{200B}\u{2028}\u{85} ", "हिन्दीกำ็ ", "ＤＡＮＡ ａ",
    ].map { Array($0) }

    static func text(_ random: inout some RandomNumberGenerator, _ most: Int = 24) -> String {
        var text = "", letters = alphabets.randomElement(using: &random)!
        for _ in 0..<Int.random(in: 0...most, using: &random) {
            if Int.random(in: 0..<6, using: &random) == 0 { letters = alphabets.randomElement(using: &random)! }
            text.append(letters.randomElement(using: &random)!)
        }
        return text
    }

    /// The same bytes, not only equal texts.
    static func same(_ a: [String], _ b: [String]) -> Bool { a.map { Array($0.utf8) } == b.map { Array($0.utf8) } }

    @Test func wordsAreTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<3_000 {
            let text = Self.text(&random), blood = SpeakerNamer.words(text), swift = SpeakerNamesInSwift.words(text)
            // How accents that stay are written may differ, for example in another order.
            #expect(blood == swift, "\(text.unicodeScalars.map { String($0.value, radix: 16) })")
        }
    }

    @Test func namesMatchTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<3_000 {
            let (a, b, others) = (Self.text(&random, 8), Self.text(&random, 8), Bool.random())
            #expect(SpeakerNamer.matches(a, b, otherScripts: others) == SpeakerNamesInSwift.matches(a, b, otherScripts: others), "\(a.debugDescription) \(b.debugDescription)")
        }
    }

    @Test func renamingIsTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<3_000 {
            let was = Self.text(&random, 4), more = [Self.text(&random, 3) + was, was + Self.text(&random, 3), Self.text(&random, 5)]
            let text = (0..<Int.random(in: 1...6, using: &random)).map { _ in Bool.random() ? was : Bool.random() ? more.randomElement()! : Self.text(&random, 4) }.joined()
            let renaming = Renaming(was: was, name: Bool.random() ? was + "x" : Self.text(&random, 5), others: more)
            #expect(Self.same([renaming.applied(to: text)], [RenamingInSwift(renaming).applied(to: text)]), "\(renaming) \(text.debugDescription)")
        }
    }

    @Test func repliesAreReadTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<3_000 {
            let text = Self.text(&random, 40), marked = Self.text(&random, 6) + ["- ", "+ ", "\n- ", "\n + ", "<line>", "</line>", "“", "”", "\"", "\n\n", " ["].randomElement(using: &random)! + text
            #expect(TranscriptLine(speaker: .me, time: .now, text: text).wordCount == RepliesInSwift.wordCount(of: text), "\(text.debugDescription)")
            #expect(Hint.parse(marked) == RepliesInSwift.hints(in: marked), "\(marked.debugDescription)")
            let quoted = [("\"", "\""), ("“", "”"), ("„", "”"), ("", "”")].map { $0 + text + $1 }.randomElement(using: &random)!
            for reply in [marked, quoted] {
                #expect(Self.same([LineTranslation.cleaned(reply, of: text)], [LineTranslationInSwift.cleaned(reply, of: text)]), "\(reply.debugDescription)")
                #expect(LineTranslation.saysMore(reply, than: text) == LineTranslationInSwift.saysMore(reply, than: text), "\(reply.debugDescription)")
            }
            #expect(Self.same([Briefing.merge(text, into: marked)], [RepliesInSwift.mergedBriefing(text, into: marked)]))
        }
    }

    @Test func correctionsAreTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<3_000 {
            let heard = Self.text(&random, 3), meant = Self.text(&random, 4)
            let text = (0..<Int.random(in: 1...6, using: &random)).map { _ in [heard, heard.uppercased(), heard.lowercased(), " ", Self.text(&random, 3)].randomElement(using: &random)! }.joined()
            #expect(Correction.isHeard(heard, in: text) == (CorrectionInSwift.range(of: heard, in: text) != nil), "\(heard.debugDescription) \(text.debugDescription)")
            #expect(Self.same([Correction(heard: heard, meant: meant).applied(to: text)], [CorrectionInSwift(heard: heard, meant: meant).applied(to: text)]),
                    "\(heard.debugDescription) \(meant.debugDescription) \(text.debugDescription)")
        }
    }

    @Test func memoryIsTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            var memory = CallMemory(), swift = CallMemoryInSwift(facts: [])
            for _ in 0..<8 {
                let facts = (0..<Int.random(in: 0...12, using: &random)).map { _ in
                    ["", "- "].randomElement(using: &random)! + String(repeating: Self.text(&random, 30), count: Int.random(in: 1...14, using: &random))
                } + memory.facts.prefix(2)
                let isWhole = Bool.random(using: &random)
                memory.update(with: facts, isWhole: isWhole)
                swift.update(with: facts, isWhole: isWhole)
                #expect(Self.same(memory.facts, swift.facts) && memory.length == swift.length)
            }
        }
    }

    @Test func jsonIsFoundTheSame() {
        var random = SystemRandomNumberGenerator()
        let pieces = ["{", "}", "{", "}", "[", "]", ",", ":", "\"a\"", "\"", "\\", "\\\"", " ", "\n", "1", "-2.5e3", "0", "true", "null", "\"\\u05d0\"", "é", "{\"a\":", "\"b\":[", "x"]
        for _ in 0..<20_000 {
            let text = (0..<Int.random(in: 1...24, using: &random)).map { _ in pieces.randomElement(using: &random)! }.joined()
            #expect(JSONFinder.object(in: text) == JSONFinderInSwift.object(in: text), "\(text.debugDescription)")
        }
    }

    @Test func promptsAreTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<1_000 {
            let texts = (0..<8).map { _ in Self.text(&random, 40) }, name = Bool.random() ? texts[0] : nil
            var notes = LiveNotes(), memory = CallMemory()
            (notes.summary, notes.decisions) = (texts[1], [texts[2], texts[3]])
            memory.update(with: [texts[4]], isWhole: false)
            let lines = texts.map { TranscriptLine(speaker: Bool.random() ? .me : .them, time: .now, text: $0, name: name) }
            let blood = Prompts.notesPrompt(background: texts[5], userName: texts[6], participants: [texts[7]], previous: notes, memory: memory, context: [], new: lines, slide: Slide(text: texts[0]))
            let swift = PromptsInSwift.notesPrompt(background: texts[5], userName: texts[6], participants: [texts[7]], previous: notes, memory: memory, context: [], new: lines, slide: Slide(text: texts[0]))
            #expect(Self.same([blood], [swift]), "\(texts)")
        }
    }
}
