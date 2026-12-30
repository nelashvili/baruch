import BaruchBlood
import Synchronization

/// Finds questions during one call, with the Blood port of `QuestionDetector`. Make it before the call: that compiles the patterns.
/// Should the core fail, `QuestionDetector` itself goes on until the call is over. Any thread may use it.
public final class QuestionFinder: Sendable {
    private let blood: Mutex<BloodQuestions?>
    private let cues: Mutex<BloodCues?>

    public convenience init() {
        var blood: BloodQuestions?, cues: BloodCues?
        if usesBlood {
            do { blood = try BloodQuestions() } catch { logFailure(of: "questions", error) }
            do { cues = try BloodCues() } catch { logFailure(of: "lookup cues", error) }
        }
        self.init(blood, cues: cues)
    }

    /// Nil is only Swift.
    init(_ blood: BloodQuestions?, cues: BloodCues? = nil) {
        self.blood = Mutex(blood)
        self.cues = Mutex(cues)
    }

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

    /// Whether a line that asks nothing calls for a lookup (`LookupCue`).
    func hasCue(_ text: String, language: NotesLanguage) -> Bool {
        if let finder = cues.withLock({ $0 }) {
            let found = CoreFunction.keeping("lookup cues") { try finder.isIn(text, isHebrew: language == .hebrew) } onFailure: { cues.withLock { $0 = nil } }
            if let found { return found }
        }
        return LookupCueInSwift.isIn(text, language: language)
    }

    func mightBeQuestion(_ text: String, language: NotesLanguage, userName: String = "") -> Bool {
        question(in: text, language: language, userName: userName) != nil
    }
}
