import BaruchBlood
import Synchronization

/// Finds questions during one call, with the Blood port of `QuestionDetector`. Make it before the call: that compiles the patterns.
/// Should the core fail, `QuestionDetector` itself goes on until the call is over. Any thread may use it.
public final class QuestionFinder: Sendable {
    private let blood: Mutex<BloodQuestions?>

    public convenience init() {
        var blood: BloodQuestions?
        if usesBlood {
            do { blood = try BloodQuestions() } catch { logFailure(of: "questions", error) }
        }
        self.init(blood)
    }

    /// Nil is only Swift.
    init(_ blood: BloodQuestions?) { self.blood = Mutex(blood) }

    /// False once the core failed.
    public var isOnBlood: Bool { blood.withLock { $0 != nil } }

    /// The part of the text that asks: from the first sentence that might be a question to the last one.
    public func question(in text: String, language: NotesLanguage, userName: String = "") -> String? {
        if let questions = blood.withLock({ $0 }) {
            do { return try questions.question(in: text, isHebrew: language == .hebrew, userName: userName) } catch CoreError.gaveUp {
                // Only this text was too much for it.
            } catch {
                logFailure(of: "questions", error)
                blood.withLock { $0 = nil }
            }
        }
        return QuestionDetector.question(in: text, language: language, userName: userName)
    }

    func mightBeQuestion(_ text: String, language: NotesLanguage, userName: String = "") -> Bool {
        question(in: text, language: language, userName: userName) != nil
    }
}
