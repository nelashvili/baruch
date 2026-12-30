import BaruchBlood
import CBaruchCore
import Synchronization
import Testing
@testable import BaruchNotes

struct QuestionFinderTests {
    @Test func aTrapHandsTheRestOfTheCallToSwift() throws {
        let trapping = try Trapping(), finder = QuestionFinder(trapping)
        #expect(finder.isOnBlood)
        #expect(finder.question(in: "Fine. What does it cost?", language: .english) == "What does it cost?")
        #expect(!finder.isOnBlood)
        #expect(finder.question(in: "כמה זה עולה", language: .hebrew) == "כמה זה עולה")
        #expect(trapping.asked.withLock { $0 } == 1)
        // Another call has a new one.
        #expect(QuestionFinder().isOnBlood == usesBlood)
    }

    private final class Trapping: BloodQuestions, @unchecked Sendable {
        let asked = Mutex(0)
        override func question(in text: String, isHebrew: Bool, userName: String) throws -> String? {
            asked.withLock { $0 += 1 }
            // A real one: the core refuses a text that is nowhere but isn't empty.
            _ = try checked { baruch_questions_find(0, nil, 5, false, nil, 0, nil, 0) }
            return "from Blood"
        }
    }

    @Test func aTextThatIsTooMuchGoesToSwiftAlone() throws {
        let finder = QuestionFinder(try GivingUp())
        #expect(finder.question(in: "It is late. What does it cost?", language: .english) == "What does it cost?")
        #expect(finder.question(in: "What?", language: .english) == "from Blood")
    }

    private final class GivingUp: BloodQuestions, @unchecked Sendable {
        override func question(in text: String, isHebrew: Bool, userName: String) throws -> String? {
            if text.count > 20 { throw CoreError.gaveUp }
            return "from Blood"
        }
    }

    /// The core lets only one call at a time use a handle.
    @Test func manyThreadsCanAskAtOnce() async {
        let finder = QuestionFinder()
        await withTaskGroup(of: Void.self) { group in
            for number in 0..<8 {
                group.addTask {
                    for index in 0..<50 { #expect(finder.question(in: "Fine. What is \(number) and \(index)?", language: .english) == "What is \(number) and \(index)?") }
                }
            }
        }
        #expect(finder.isOnBlood == usesBlood)
    }
}
