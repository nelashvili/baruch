import BaruchCore
import BaruchNotes
import BaruchUI
import Foundation
import Synchronization
import Testing
@testable import BaruchKit

/// Puts the language in front of the text. Can be told to wait, fail, or lack the languages.
actor FakeTranslator: Translating {
    private(set) var asked: [String] = []
    private var status: TranslationAvailability
    private var isHeld: Bool
    private let failing: Set<String>
    /// As a translator that goes on although nobody waits for it any more.
    private let ignoresCancellation: Bool

    init(_ status: TranslationAvailability = .installed, isHeld: Bool = false, failing: Set<String> = [], ignoresCancellation: Bool = false) {
        (self.status, self.isHeld, self.failing, self.ignoresCancellation) = (status, isHeld, failing, ignoresCancellation)
    }

    func set(_ status: TranslationAvailability) { self.status = status }
    func hold() { isHeld = true }
    func letGo() { isHeld = false }
    func availability(from: Locale.Language, to: Locale.Language) -> TranslationAvailability { status }

    func translate(_ text: String, from: Locale.Language, to: Locale.Language) async throws -> String {
        asked.append(text)
        while isHeld {
            await Task.detached { try? await Task.sleep(for: .milliseconds(5)) }.value
            if Task.isCancelled, !ignoresCancellation { throw CancellationError() }
        }
        if failing.contains(text) { throw CocoaError(.featureUnsupported) }
        return "\(to.minimalIdentifier): \(text)"
    }
}

/// Says whether it can translate only when told to, in any order.
actor SlowToAnswer: Translating {
    private(set) var asked = 0
    private(set) var translated: [String] = []
    private var waiting: [Int: CheckedContinuation<TranslationAvailability, Never>] = [:]

    func availability(from: Locale.Language, to: Locale.Language) async -> TranslationAvailability {
        await withCheckedContinuation {
            waiting[asked] = $0
            asked += 1
        }
    }
    func answer(_ ask: Int, _ status: TranslationAvailability) { waiting.removeValue(forKey: ask)?.resume(returning: status) }
    func translate(_ text: String, from: Locale.Language, to: Locale.Language) -> String {
        translated.append(text)
        return "\(to.minimalIdentifier): \(text)"
    }
}

@MainActor
final class LineTranslatorTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "baruch-tests-\(UUID().uuidString)")
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func make(_ fake: FakeTranslator, _ choice: LanguageChoice = .hebrew) -> (session: CallSession, library: CallLibrary, model: AppModel) {
        let library = CallLibrary(store: FolderStore(folder: folder)) { throw ClaudeError.notInstalled }
        let session = CallSession(library: library, translator: fake)
        session.takesNotes = false
        session.languageChoice = choice
        return (session, library, AppModel(session: session, library: library))
    }

    private func say(_ text: String, _ language: CallLanguage = .english, _ speaker: Speaker = .them, final: Bool = true, in session: CallSession) {
        session.apply(TranscriptUpdate(text: text, isFinal: final, began: Date(), language: language), from: speaker)
    }

    private func eventually(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<200 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return false
    }

    private func translations(_ session: CallSession) -> [String?] { session.transcript.map(\.translation) }

    // MARK: In a call

    @Test func onlyFinishedLinesInTheOtherLanguageAreTranslated() async {
        let fake = FakeTranslator(), (session, library, model) = make(fake)
        session.beginCall()
        say("בוקר טוב לכולם, אפשר להתחיל", .hebrew, in: session)
        say("Yeah.", in: session)
        #expect(await eventually { self.translations(session) == [nil, "he: Yeah."] })
        #expect(model.liveCall?.translation.isShown == false)  // One word may only have sounded English.
        say("We start on Monday.", in: session)
        say("And then we", final: false, in: session)
        #expect(await eventually { self.translations(session) == [nil, "he: Yeah.", "he: We start on Monday.", nil] })
        #expect(await fake.asked == ["Yeah.", "We start on Monday."])
        #expect(model.liveCall?.translation == LiveTranslation(language: .hebrew, isShown: true))
        session.save()
        #expect(library.calls.first?.transcript.map(\.translation) == [nil, "he: Yeah.", "he: We start on Monday.", nil])
        await session.stop()
    }

    @Test func itWorksTheOtherWayAroundToo() async {
        let (session, _, _) = make(FakeTranslator(), .english)
        session.beginCall()
        say("מתחילים ביום שני", .hebrew, in: session)
        #expect(await eventually { self.translations(session) == ["en: מתחילים ביום שני"] && session.showsTranslation })
        await session.stop()
    }

    @Test func onAutomaticNothingIsTranslatedUntilTheUserAsks() async {
        let fake = FakeTranslator(), (session, _, model) = make(fake, .automatic)
        session.beginCall()
        say("We start on Monday.", in: session)
        say("The beta went very well.", in: session)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await fake.asked.isEmpty)
        #expect(model.liveCall?.translation == LiveTranslation(choices: [.hebrew, .english]))

        model.liveActions.translate?(.hebrew)
        #expect(session.showsTranslation)
        #expect(await eventually { self.translations(session) == ["he: We start on Monday.", "he: The beta went very well."] })
        #expect(await fake.asked == ["The beta went very well.", "We start on Monday."])  // The latest matters most.
        say("What about the budget?", in: session)
        #expect(await eventually { self.translations(session).last == "he: What about the budget?" })

        model.liveActions.translate?(nil)
        #expect(!session.showsTranslation && translations(session).allSatisfy { $0 == nil })
        await session.stop()
        session.beginCall()  // The choice was for that call only.
        #expect(session.translator.into == nil && !session.showsTranslation)
        await session.stop()
    }

    @Test func theUsersLineIsTranslatedOnceItIsNoEcho() async {
        let fake = FakeTranslator(), (session, _, _) = make(fake)
        session.beginCall()
        say("I will send the plan on Monday.", .english, .me, in: session)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await fake.asked.isEmpty)
        await session.stop()  // Lets go of what is held back.
        #expect(translations(session) == ["he: I will send the plan on Monday."])
    }

    @Test func aCallEndsWithItsTranslationsButDoesNotWaitForeverForThem() async {
        let (session, library, _) = make(FakeTranslator())
        session.beginCall()
        for i in 0..<5 { say("This is sentence number \(i).", in: session) }
        await session.stop()
        #expect(library.calls.first?.transcript.allSatisfy { $0.translation != nil } == true)

        let (stuck, _, _) = make(FakeTranslator(isHeld: true))
        stuck.translationPatience = .milliseconds(200)
        stuck.beginCall()
        say("We start on Monday.", in: stuck)
        let began = ContinuousClock.now
        await stuck.stop()
        #expect(ContinuousClock.now - began < .seconds(3) && stuck.transcript.map(\.text) == ["We start on Monday."])
    }

    @Test func aMissingLanguageIsAskedForAndThenUsed() async {
        let fake = FakeTranslator(.needsDownload), (session, _, model) = make(fake)
        session.beginCall()
        say("We start on Monday.", in: session)
        say("The beta went very well.", in: session)
        #expect(await eventually { model.liveCall?.translation.state == .needsDownload(from: "en", to: "he") })
        #expect(model.liveCall?.translation.isShown == true)
        #expect(await fake.asked.isEmpty)
        await fake.set(.installed)
        model.liveActions.translationDownloaded?()
        #expect(await eventually { self.translations(session) == ["he: We start on Monday.", "he: The beta went very well."] })
        #expect(await fake.asked.first == "The beta went very well." && model.liveCall?.translation.state == .ready)
        await session.stop()
    }

    @Test func aPairThatCannotBeTranslatedHasNoTab() async {
        for choice in [LanguageChoice.hebrew, .automatic] {
            let fake = FakeTranslator(.unsupported), (session, _, model) = make(fake, choice)
            session.beginCall()
            if choice == .automatic { session.translate(to: .hebrew) }
            say("We start on Monday.", in: session)
            #expect(await eventually { session.translator.isUnsupported })
            #expect(model.liveCall?.translation.isShown == false)
            #expect(await fake.asked.isEmpty)
            await session.stop()
        }
    }

    @Test func whatWasTranslatedStaysWhenNobodyCanGoOnWithIt() async {
        for choice in [LanguageChoice.hebrew, .automatic] {
            let fake = FakeTranslator(), (session, _, model) = make(fake, choice)
            session.beginCall()
            if choice == .automatic { session.translate(to: .hebrew) }
            say("We start on Monday.", in: session)
            #expect(await eventually { self.translations(session) == ["he: We start on Monday."] })
            await fake.set(.unsupported)
            session.translator.recheck()
            #expect(await eventually { session.translator.isUnsupported })
            #expect(model.liveCall?.translation.isShown == true)
            await session.stop()
        }
    }

    @Test func nothingIsTranslatedOnceTheCallIsSaved() async {
        let fake = FakeTranslator(), (session, library, _) = make(fake)
        session.translationPatience = .milliseconds(200)
        session.beginCall()
        say("We start on Monday.", in: session)
        #expect(await eventually { self.translations(session) == ["he: We start on Monday."] })
        await fake.hold()
        for text in ["The beta went very well.", "What about the budget?", "Let's talk on Friday."] { say(text, in: session) }
        await session.stop()
        await fake.letGo()
        session.translator.setQuestions(["Who signs off on this?"])  // The final notes can still change them.
        try? await Task.sleep(for: .milliseconds(200))
        #expect(await fake.asked == ["We start on Monday.", "The beta went very well."])
        #expect(translations(session) == ["he: We start on Monday.", nil, nil, nil])
        #expect(library.calls.first?.transcript.map(\.translation) == translations(session))
        session.beginCall()
        say("This is the next call.", in: session)
        #expect(await eventually { self.translations(session).last == "he: This is the next call." })
        await session.stop()
    }

    @Test func aWordThatOnlySoundedLikeAnotherLanguageMakesNoTab() throws {
        let (_, library, model) = make(FakeTranslator())
        func translations(_ text: String) throws -> [String?] {
            var call = SavedCall(id: UUID(), title: "Daily", appName: "Zoom", began: .now, duration: 60, isHebrew: true)
            call.transcript = (0..<3).map { _ in .init(id: UUID(), isMe: false, time: .now, text: text, translation: "כן.") }
            library.save(call)
            return try #require(model.report(call.id)).transcript.map(\.translation)
        }
        #expect(try translations("Yeah.") == [nil])  // Joined, they would look like more.
        #expect(try translations("Yes we can.") == ["כן. כן. כן."])
    }

    // MARK: The queue

    @Test func questionsGoAheadOfLinesAndLinesStayInOrder() async {
        let fake = FakeTranslator(isHeld: true), translator = LineTranslator(fake)
        translator.start(into: .hebrew)
        let ids = (0..<3).map { _ in UUID() }
        translator.add(ids[0], "one", in: .english)
        #expect(await eventually { await fake.asked == ["one"] })
        translator.add(ids[1], "two", in: .english)
        translator.add(ids[2], "three", in: .english)
        translator.setQuestions(["Who has the old plan?"])
        translator.setQuestions(["Who signs off on this?", "מי חותם על זה בסוף?"])  // The first is off the screen again.
        await fake.letGo()
        #expect(await eventually { translator.lines.count == 3 })
        #expect(await fake.asked == ["one", "Who signs off on this?", "two", "three"])
        #expect(translator.questions == ["Who signs off on this?": "he: Who signs off on this?"])
    }

    @Test func aFailureLeavesTheOriginalAndGoesOn() async {
        let fake = FakeTranslator(failing: ["one", "Who signs off on this?"]), translator = LineTranslator(fake)
        translator.start(into: .hebrew)
        let first = UUID(), second = UUID()
        translator.setQuestions(["Who signs off on this?"])
        translator.add(first, "one", in: .english)
        translator.add(second, "two", in: .english)
        #expect(await eventually { translator.lines[second]?.text == "he: two" })
        #expect(translator.lines[first] == nil && translator.questions.isEmpty)
        translator.setQuestions(["Who signs off on this?"])
        try? await Task.sleep(for: .milliseconds(100))
        // Each gets a second try, a line after the new ones, and then not again and again.
        #expect(await fake.asked == ["Who signs off on this?", "Who signs off on this?", "one", "two", "one"])
    }

    @Test func aTranslationThatNeverComesBackDoesNotHoldUpTheRest() async {
        let fake = FakeTranslator(isHeld: true), translator = LineTranslator(fake)
        translator.patience = .milliseconds(200)
        translator.start(into: .hebrew)
        let stuck = UUID(), next = UUID()
        translator.add(stuck, "one", in: .english)
        #expect(await eventually { await fake.asked == ["one"] })
        translator.add(next, "two", in: .english)
        #expect(await eventually { await fake.asked == ["one", "two"] })
        await fake.letGo()
        #expect(await eventually { translator.lines[next]?.text == "he: two" })
        #expect(await eventually { translator.lines[stuck]?.text == "he: one" })  // Its second try.
        #expect(await fake.asked.prefix(2) == ["one", "two"])
    }

    @Test func finishDoesNotWaitForADownload() async {
        let fake = FakeTranslator(.needsDownload), time = TestClock(), translator = LineTranslator(fake)
        translator.clock = time.clock
        translator.start(into: .hebrew)
        translator.add(UUID(), "one", in: .english)
        #expect(await eventually { translator.neededDownload != nil })
        await translator.finish(within: .seconds(5))  // The clock stands still, so it would never come back.
        #expect(time.now == .zero && translator.lines.isEmpty)
    }

    @Test func finishWaitsForTheLinesAndNoLongerThanItMay() async {
        let fake = FakeTranslator(isHeld: true), time = TestClock(), translator = LineTranslator(fake)
        translator.clock = time.clock
        translator.patience = .seconds(60)
        translator.start(into: .hebrew)
        translator.add(UUID(), "one", in: .english)
        #expect(await eventually { await fake.asked == ["one"] })
        let isDone = Mutex(false)
        let finish = Task {
            await translator.finish(within: .seconds(5))
            isDone.withLock { $0 = true }
        }
        for _ in 0..<99 {
            #expect(await eventually { time.next.map { $0 <= time.now + .milliseconds(50) } == true })
            time.advance(by: .milliseconds(50))
        }
        #expect(!isDone.withLock { $0 })
        #expect(await eventually { time.next.map { $0 <= time.now + .milliseconds(50) } == true })
        time.advance(by: .milliseconds(50))
        await finish.value
        #expect(time.now == .seconds(5) && translator.lines.isEmpty)
        await fake.letGo()
    }

    @Test func newTalkGoesAheadOfWhatWaitedForADownload() async {
        let fake = FakeTranslator(.needsDownload), translator = LineTranslator(fake)
        translator.start(into: .hebrew)
        for text in ["one", "two", "three"] { translator.add(UUID(), text, in: .english) }
        #expect(await eventually { translator.neededDownload != nil })
        await fake.set(.installed)
        await fake.hold()
        translator.downloaded()
        #expect(await eventually { await fake.asked == ["three"] })
        translator.add(UUID(), "new", in: .english)
        translator.add(UUID(), "newer", in: .english)
        await fake.letGo()
        #expect(await eventually { translator.lines.count == 5 })
        #expect(await fake.asked == ["three", "new", "newer", "two", "one"])
    }

    /// Only English and Hebrew are told apart, so a German question would look like an English one.
    @Test func questionsAreLeftAloneForReadersOfOtherLanguages() async {
        let fake = FakeTranslator(), translator = LineTranslator(fake), id = UUID()
        translator.start(into: .german)
        translator.setQuestions(["Wer unterschreibt das am Ende?", "Who signs off on this?"])
        translator.add(id, "We start on Monday.", in: .english)
        #expect(await eventually { translator.lines[id]?.text == "de: We start on Monday." })
        #expect(await fake.asked == ["We start on Monday."])
    }

    @Test func aQuestionIsTranslatedOnceThoughItComesAgainMeanwhile() async {
        let fake = FakeTranslator(isHeld: true), translator = LineTranslator(fake)
        translator.start(into: .hebrew)
        translator.setQuestions(["Who signs off on this?"])
        #expect(await eventually { await fake.asked.count == 1 })
        translator.setQuestions(["Who signs off on this?", "Who has the old plan?"])
        await fake.letGo()
        #expect(await eventually { translator.questions.count == 2 })
        #expect(await fake.asked == ["Who signs off on this?", "Who has the old plan?"])
    }

    @Test func aQuestionThatLeftTheScreenIsNotPutBack() async {
        let fake = SlowToAnswer(), translator = LineTranslator(fake)
        translator.start(into: .hebrew)
        translator.setQuestions(["Who signs off on this?"])
        #expect(await eventually { await fake.asked == 1 })
        translator.setQuestions(["Who has the old plan?"])
        await fake.answer(0, .needsDownload)
        #expect(await eventually { translator.neededDownload != nil })
        translator.downloaded()
        #expect(await eventually { await fake.asked == 2 })
        await fake.answer(1, .installed)
        #expect(await eventually { translator.questions["Who has the old plan?"] != nil })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await fake.translated == ["Who has the old plan?"])
    }

    @Test func theLastAnswerAboutALanguageCounts() async throws {
        let fake = SlowToAnswer(), translator = LineTranslator(fake), id = UUID()
        translator.start(into: .hebrew)
        translator.add(id, "one", in: .english)
        #expect(await eventually { await fake.asked == 1 })
        translator.recheck()  // While the first answer is still to come.
        try #require(await eventually { await fake.asked == 2 })
        await fake.answer(1, .installed)
        #expect(await eventually { translator.translates(.english) })
        await fake.answer(0, .needsDownload)
        #expect(await eventually { translator.lines[id]?.text == "he: one" })
        #expect(translator.neededDownload == nil)

        let older = translator.recheck()
        #expect(await eventually { await fake.asked == 3 })
        let newer = translator.recheck()
        #expect(await eventually { await fake.asked == 4 })
        await fake.answer(3, .needsDownload)
        await newer.value
        await fake.answer(2, .installed)
        await older.value
        #expect(translator.neededDownload != nil)
    }

    @Test func whatComesLateForTheLastCallIsThrownAway() async {
        let fake = FakeTranslator(isHeld: true, ignoresCancellation: true), translator = LineTranslator(fake)
        translator.start(into: .hebrew)
        let old = UUID(), new = UUID()
        translator.add(old, "one", in: .english)
        #expect(await eventually { await fake.asked == ["one"] })
        translator.start(into: .english)
        await fake.letGo()
        translator.add(new, "שתיים", in: .hebrew)
        #expect(await eventually { translator.lines[new]?.text == "en: שתיים" })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(translator.lines[old] == nil)
    }

    @Test func aLateAnswerForTheLastCallIsThrownAwayToo() async {
        let fake = SlowToAnswer(), translator = LineTranslator(fake), new = UUID()
        translator.start(into: .hebrew)
        translator.add(UUID(), "one", in: .english)
        #expect(await eventually { await fake.asked == 1 })
        translator.start(into: .german)
        translator.add(new, "two", in: .english)
        #expect(await eventually { await fake.asked == 2 })
        await fake.answer(0, .needsDownload)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(translator.neededDownload == nil)
        await fake.answer(1, .installed)
        #expect(await eventually { translator.lines[new]?.text == "de: two" })
        #expect(await fake.translated == ["two"])
    }

    @Test func linesThatAreGoneAreNotTranslated() async {
        let fake = FakeTranslator(isHeld: true), translator = LineTranslator(fake)
        translator.start(into: .hebrew)
        let echo = UUID(), last = UUID()
        translator.add(UUID(), "one", in: .english)
        #expect(await eventually { await fake.asked == ["one"] })
        translator.add(echo, "two", in: .english)
        translator.add(last, "three", in: .english)
        translator.drop([echo])
        await fake.letGo()
        #expect(await eventually { translator.lines[last] != nil })
        #expect(await fake.asked == ["one", "three"])
    }

    // MARK: Saved

    @Test func callsSavedBeforeTranslationsStillLoad() throws {
        let line = SavedCall.Line(id: UUID(), isMe: true, time: Date(timeIntervalSince1970: 1), text: "Hello.")
        let data = try JSONEncoder().encode(line)
        #expect(!String(decoding: data, as: UTF8.self).contains("translation"))
        #expect(try JSONDecoder().decode(SavedCall.Line.self, from: data) == line)
    }

    @Test func onlyLinesInOneLanguageAreJoined() {
        var call = SavedCall(id: UUID(), title: "Daily", appName: "Zoom", began: .now, duration: 60, isHebrew: true)
        func line(_ text: String, _ translation: String?, isMe: Bool = false) -> SavedCall.Line {
            .init(id: UUID(), isMe: isMe, time: .now, text: text, translation: translation)
        }
        call.transcript = [line("One.", "אחת."), line("Two.", "שתיים."), line("שלוש.", nil), line("ארבע.", nil), line("Five.", "חמש."), line("שש.", nil, isMe: true)]
        #expect(call.readable.map(\.translation) == ["אחת. שתיים.", nil, "חמש.", nil])
        #expect(call.readable.map(\.text) == ["One. Two.", "שלוש. ארבע.", "Five.", "שש."])
        #expect(!call.markdown.contains("אחת") && call.markdown.contains("One. Two."))
        for i in call.transcript.indices { call.transcript[i].translation = nil }  // As without a translation, or saved before there was one.
        #expect(call.readable.map(\.text) == ["One. Two. שלוש. ארבע. Five.", "שש."])
    }

    // MARK: Apple's

    @Test func aSessionThatHangsIsNotUsedAgain() async throws {
        let made = Mutex(0), isStuck = Mutex(true)
        let translator = AppleTranslator { _ in
            let number = made.withLock { $0 += 1; return $0 }
            return { text in
                // As one that doesn't notice that it was cancelled.
                while number == 1, isStuck.withLock({ $0 }) { await Task.detached { try? await Task.sleep(for: .milliseconds(5)) }.value }
                return "\(number): \(text)"
            }
        }
        let (en, he) = (Locale.Language(identifier: "en"), Locale.Language(identifier: "he"))
        let stuck = Task { try await translator.translate("one", from: en, to: he) }
        #expect(await eventually { made.withLock { $0 } == 1 })
        stuck.cancel()
        defer { isStuck.withLock { $0 = false } }
        let next = Task { try await translator.translate("two", from: en, to: he) }
        try #require(await eventually { made.withLock { $0 } == 2 })
        #expect(try await next.value == "2: two")
        #expect(try await translator.translate("three", from: en, to: he) == "2: three")
    }

    /// Uses the real one, so only where asked: BARUCH_APPLE_TRANSLATION=1.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BARUCH_APPLE_TRANSLATION"] != nil))
    func appleTranslatesBothWays() async {
        let translator = LineTranslator(AppleTranslator()), english = UUID(), hebrew = UUID()
        translator.start(into: .hebrew)
        translator.add(english, "Can you take that by Thursday?", in: .english)
        await translator.finish(within: .seconds(30))
        print("APPLE", translator.lines[english]?.text ?? "nothing")
        #expect(translator.lines[english]?.text.contains("חמישי") == true)
        translator.start(into: .english)
        translator.add(hebrew, "מה דעתך על המחיר החדש?", in: .hebrew)
        await translator.finish(within: .seconds(30))
        print("APPLE", translator.lines[hebrew]?.text ?? "nothing")
        #expect(translator.lines[hebrew]?.text.lowercased().contains("price") == true)
    }
}
