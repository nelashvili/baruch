@testable import BaruchNotes
@testable import BaruchUI
import Foundation
import Testing
@testable import BaruchKit

struct PauseWordsTests {
    /// While all is paused because the user is logged out, the banner names the program to log in to.
    @Test(arguments: [(ClaudeCLI.Provider.claude, "claude auth login"), (.codex, "codex login"), (.agy, "agy login"), (.copilot, "copilot login")])
    func aPauseNamesTheProgramUsed(program: ClaudeCLI.Provider, login: String) {
        guard case .paused(let why, onlyLookups: false) = Problem(AssistantPause(error: .notLoggedIn, until: .now, job: .answer), from: program) else { return #expect(Bool(false)) }
        #expect(why.contains("\"\(login)\""))
    }
}
