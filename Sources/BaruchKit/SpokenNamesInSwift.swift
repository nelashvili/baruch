import BaruchNotes
import Foundation

/// The rules of `SpokenNames` before they moved to Blood (names.blood). They answer when the core fails, and stay for one release.
enum SpokenNamesInSwift {
    static func givenMost(_ counts: [(key: String, value: Int)]) -> String? {
        let total = counts.reduce(0) { $0 + $1.value }
        return counts.max { $0.value < $1.value }.flatMap { 2 * $0.value > total ? $0.key : nil }
    }

    static func mayName(_ texts: [String], participants: [String]) -> Bool {
        let names = Set(participants.flatMap(SpeakerNamesInSwift.words).filter { $0.count > 2 || $0.utf8.count > 3 })  // Such as טל.
        let cues = ["my name", "this is ", "i'm ", "i’m ", "i am ", " here", "thanks", "thank you", "hey ", "hi ",
                    "שמי", "קוראים לי", "אני ", "כאן ", " כאן", "תודה", "היי", "שלום ", "מדבר"]
        return texts.contains { text in
            let lower = text.lowercased()
            if cues.contains(where: lower.contains) || SpeakerNamesInSwift.words(text).contains(where: { word in names.contains { NameSoundsInSwift.isSame(word, $0) } }) { return true }
            let words = text.split(separator: " ")
            return zip(words, words.dropFirst()).contains { before, word in
                word.first?.isUppercase == true && word.count > 2 && word != "I" && !".?!…".contains(before.last ?? " ")
            }
        }
    }
}
