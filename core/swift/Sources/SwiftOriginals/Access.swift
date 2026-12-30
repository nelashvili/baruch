/// As in BaruchNotes/Models.swift, which has more than the detector needs.
public enum NotesLanguage: String, Sendable, Codable {
    case english, hebrew, german, french, spanish, russian, portuguese, japanese, korean, chinese, simplifiedChinese, italian
}

extension QuestionDetector {
    public static func originalQuestion(in text: String, language: NotesLanguage, userName: String) -> String? {
        question(in: text, language: language, userName: userName)
    }
}
