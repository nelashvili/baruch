@testable import BaruchKit
import BaruchNotes
import Foundation
import Testing

/// What comes at the start: once, for those it is for, and one at a time.
@MainActor
struct WelcomeTests {
    private let suite = "baruch-welcome-\(UUID().uuidString)"
    private let defaults: UserDefaults

    init() { defaults = UserDefaults(suiteName: suite)! }

    private func make(hasIntro: Bool = true) -> AppModel {
        let library = CallLibrary(store: nil) { throw ClaudeError.notInstalled }
        let model = AppModel(session: CallSession(library: library), library: library, defaults: defaults)
        model.hasIntro = hasIntro
        return model
    }
    /// As the window does when its sheet is gone.
    private func close(_ model: AppModel) {
        model.welcome = nil
        model.welcomeNext()
    }
    private func forget() { defaults.removePersistentDomain(forName: suite) }

    @Test func theIntroComesOnceBeforeTheQuestionAboutHebrew() async {
        defer { forget() }
        let model = make()
        await model.open()
        #expect(model.welcome == .intro && !model.showsHebrewSetup && !model.isWelcomed)
        await model.open()  // The window was closed and opened again.
        #expect(model.welcome == .intro && !model.isWelcomed)
        close(model)
        #expect(model.welcome == nil && model.isWelcomed && model.showsHebrewSetup == HebrewUse.isLikely)
        let next = make()
        await next.open()
        #expect(next.welcome == nil && next.isWelcomed)
    }

    @Test(arguments: ["openedBefore", "setupDone"]) func whoeverHasBaruchDoesNotGetTheIntro(_ key: String) async {
        defer { forget() }
        defaults.set(true, forKey: key)
        let model = make()
        await model.open()
        #expect(model.welcome == nil && model.isWelcomed)
    }

    @Test func thereIsNoneInTestRunsAndOtherApps() async {
        defer { forget() }
        let model = make(hasIntro: false)
        await model.open()
        #expect(model.welcome == nil && model.isWelcomed && !model.canShowIntro)
    }

    /// Whether usage is shared, as far as the model knows.
    private final class Answer { var value: Bool? }
    private func ask(_ model: AppModel, _ answer: Answer) {
        model.usageQuestion = UsageQuestion(details: URL(string: "https://example.com")!, isOpen: { answer.value == nil }, answer: { answer.value = $0 })
    }

    @Test func theQuestionAboutUsageComesAfterTheIntroUntilItIsAnswered() async {
        defer { forget() }
        let model = make(), answer = Answer()
        ask(model, answer)
        await model.open()
        #expect(model.welcome == .intro)
        close(model)
        #expect(model.welcome == .usage && !model.showsHebrewSetup && !model.isWelcomed)
        close(model)  // Without an answer.
        #expect(model.welcome == nil && model.isWelcomed && model.showsHebrewSetup == HebrewUse.isLikely)
        await model.open()  // Not again in the same run.
        #expect(model.welcome == nil)
        let next = make()
        ask(next, answer)
        await next.open()
        #expect(next.welcome == .usage)
        next.usageQuestion?.answer(false)
        close(next)
        let last = make()
        ask(last, answer)
        await last.open()
        #expect(last.welcome == nil && last.isWelcomed)
    }

    @Test func whoeverUpdatesIsAskedWithoutTheIntro() async {
        defer { forget() }
        defaults.set(true, forKey: "openedBefore")
        let model = make()
        ask(model, Answer())
        await model.open()
        #expect(model.welcome == .usage)
    }

    @Test func theHelpMenuOpensItAgain() async {
        defer { forget() }
        defaults.set(true, forKey: "openedBefore")
        defaults.set(true, forKey: "setupDone")
        let model = make()
        await model.open()
        model.showIntro()
        #expect(model.welcome == .intro && !model.canShowIntro)
        close(model)
        #expect(model.welcome == nil && !model.showsHebrewSetup)
        model.showsHebrewSetup = true
        model.showIntro()  // Never two sheets.
        #expect(model.welcome == nil)
    }

    @Test func aCallPutsItAway() async {
        defer { forget() }
        let model = make()
        await model.open()
        model.session.takesNotes = false
        model.session.beginCall()
        #expect(model.welcome == nil)
        model.welcomeNext()
        #expect(model.isWelcomed && model.welcome == nil && !model.showsHebrewSetup)
    }
}
