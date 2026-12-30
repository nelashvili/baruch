import BaruchBlood
import BaruchNotes
import Foundation

extension NotesLanguage {
    var locale: Locale {
        let identifier = switch self {
        case .english: "en_US"
        case .hebrew: "he_IL"
        case .german: "de_DE"
        case .french: "fr_FR"
        case .spanish: "es_ES"
        case .russian: "ru_RU"
        case .portuguese: "pt_BR"
        case .japanese: "ja_JP"
        case .korean: "ko_KR"
        case .chinese: "zh_Hant_TW"
        case .simplifiedChinese: "zh_Hans_CN"
        case .italian: "it_IT"
        }
        return Locale(identifier: identifier)
    }
}

/// The words around a call's notes in a file, a message or an email. They are in the language of the notes, which need not be the
/// interface's, so they aren't among its strings: they are in call_words.blood.
struct CallWords {
    let summary, liveSummary, decisions, actionItems, transcript, with, me, them, inTheRoom, notEnough, noDecisions, noActionItems, lookedUp, files: String

    init(_ language: NotesLanguage) {
        let words = CoreFunction.callWords.ask { $0.put(language) } read: { list in
            let words = try list.texts()
            guard words.count == 14 else { throw CoreError.unreadable }
            return words
        } orSwift: { CallWordsInSwift.table[language] ?? CallWordsInSwift.table[.english]! }
        (summary, liveSummary, decisions, actionItems, transcript, with) = (words[0], words[1], words[2], words[3], words[4], words[5])
        (lookedUp, files) = (words[12], words[13])
        (me, them, inTheRoom, notEnough, noDecisions, noActionItems) = (words[6], words[7], words[8], words[9], words[10], words[11])
    }
}
