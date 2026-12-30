// The little that QuestionDetector uses of the rest of BaruchNotes, and a way in for the bench.

public enum NotesLanguage: String, Sendable, Codable {
    case english, hebrew, german, french, spanish, russian, portuguese, japanese, korean, chinese, simplifiedChinese, italian
}

extension QuestionDetector {
    public static func find(_ text: String, _ language: NotesLanguage, _ userName: String) -> String? {
        question(in: text, language: language, userName: userName)
    }
}
