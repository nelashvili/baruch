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
package struct CallWords {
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

    /// Above notes by Apple's model. The report on the screen says the same in the interface's language.
    package static func byApple(_ language: NotesLanguage) -> String {
        switch language {
        case .english: "Apple's model on this Mac wrote these notes. They may contain mistakes, so check the transcript."
        case .hebrew: "המודל של Apple ב-Mac הזה כתב את הסיכום. ייתכן שיש בו טעויות, לכן כדאי לבדוק בתמלול."
        case .german: "Das Modell von Apple auf diesem Mac hat diese Notizen geschrieben. Sie können Fehler enthalten, also prüfe sie am Transkript."
        case .french: "Le modèle d'Apple sur ce Mac a rédigé ces notes. Elles peuvent contenir des erreurs : vérifiez-les dans la transcription."
        case .spanish: "El modelo de Apple en este Mac escribió estas notas. Pueden contener errores, así que conviene comprobarlas en la transcripción."
        case .russian: "Эти заметки написала модель Apple на этом Mac. В них могут быть ошибки, поэтому сверьтесь с расшифровкой."
        case .portuguese: "O modelo da Apple neste Mac escreveu estas notas. Elas podem conter erros, então confira na transcrição."
        case .japanese: "このメモは、このMac上のAppleのモデルが書きました。間違いが含まれることがあるため、文字起こしで確認してください。"
        case .korean: "이 메모는 이 Mac에 있는 Apple 모델이 작성했습니다. 오류가 있을 수 있으니 녹취록에서 확인하세요."
        case .chinese: "這份筆記由這部 Mac 上的 Apple 模型撰寫，可能有誤，請對照逐字稿確認。"
        case .simplifiedChinese: "这份笔记由这台 Mac 上的 Apple 模型撰写，可能有误，请对照文字记录确认。"
        case .italian: "Il modello di Apple su questo Mac ha scritto queste note. Possono contenere errori, quindi controlla nella trascrizione."
        }
    }
}
