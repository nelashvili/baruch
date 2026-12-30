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
        for _ in 0..<20_000 {
            let text = Self.text(&random), blood = SpeakerNamer.words(text), swift = SpeakerNamesInSwift.words(text)
            // How accents that stay are written may differ, for example in another order.
            #expect(blood == swift, "\(text.unicodeScalars.map { String($0.value, radix: 16) })")
        }
    }

    @Test func namesMatchTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<20_000 {
            let (a, b, others) = (Self.text(&random, 8), Self.text(&random, 8), Bool.random())
            #expect(SpeakerNamer.matches(a, b, otherScripts: others) == SpeakerNamesInSwift.matches(a, b, otherScripts: others), "\(a.debugDescription) \(b.debugDescription)")
        }
    }

    @Test func renamingIsTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<20_000 {
            let was = Self.text(&random, 4), more = [Self.text(&random, 3) + was, was + Self.text(&random, 3), Self.text(&random, 5)]
            let text = (0..<Int.random(in: 1...6, using: &random)).map { _ in Bool.random() ? was : Bool.random() ? more.randomElement()! : Self.text(&random, 4) }.joined()
            let renaming = Renaming(was: was, name: Bool.random() ? was + "x" : Self.text(&random, 5), others: more)
            #expect(Self.same([renaming.applied(to: text)], [RenamingInSwift(renaming).applied(to: text)]), "\(renaming) \(text.debugDescription)")
        }
    }
}
