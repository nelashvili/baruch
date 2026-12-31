@testable import BaruchCore
@testable import BaruchNotes
import BaruchUI
import Foundation
import Testing
@testable import BaruchKit

@MainActor @Suite(.serialized)
struct UsageTests {
    /// Only what `work` itself tells: it doesn't wait for anything, so no other test gets in between.
    private func told(_ work: () -> Void) -> [UsageEvent] {
        var all: [UsageEvent] = []
        let before = Usage.report
        Usage.report = { all.append($0) }
        defer { Usage.report = before }
        Usage.forgetProblems()
        work()
        Usage.forgetProblems()
        return all
    }

    /// Every write fails.
    private struct FullStore: CallStore {
        struct Full: Error {}
        func load() async -> (calls: [SavedCall], problem: String?) { ([], nil) }
        func read(_ id: UUID) throws -> SavedCall? { nil }
        func save(_ call: SavedCall) throws { throw Full() }
        func delete(_ id: UUID, isPrivate: Bool) throws {}
    }

    @Test func aCallThatStaysUnsavedIsToldOnce() {
        let library = CallLibrary(store: FullStore()) { throw ClaudeError.notInstalled }
        func save(at seconds: Double) { library.save(SavedCall(id: UUID(), title: "A", appName: "Zoom", began: Date(timeIntervalSince1970: seconds), duration: 60, isHebrew: false)) }
        let events = told {
            save(at: 1)
            library.saveAgain()
            Usage.forgetProblems()  // As the next call begins.
            library.saveAgain()
            #expect(Usage.problemCount == 0)
            save(at: 2)
            library.saveAgain()
        }
        #expect(events.map { $0.values[.code] } == [.name(UsageCode.callNotSaved), .name(UsageCode.callNotSaved)])
    }

    @Test func anErrorIsItsCodeAndNotItsWords() {
        let secret = "/Users/dana/Plan for Maya.docx"
        let errors: [any Error] = [
            ClaudeError.failed(secret), ClaudeError.unavailable(secret), ClaudeError.wrongFormat, SessionError(.noDisplay, secret), TranscriberError(.noPort, secret),
            CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: secret]), NSError(domain: secret, code: 7, userInfo: [NSLocalizedDescriptionKey: secret]),
        ]
        let events = told { for error in errors { Usage.problem(.notes, error) } }
        #expect(events.map { $0.values[.code] } == [UsageCode.other, .unavailable, .wrongFormat, .noDisplay, .noPort, .system].map(UsageValue.name))
        #expect(events.last?.values[.system] == .name(FakeSystem.files) && events.last?.values[.systemCode] == .number(4))
        #expect(!String(describing: events).contains("dana") && !String(describing: events).contains("Maya"))
    }
    @Test func aFailureOfTheAIHasItsOwnCode() {
        let secret = "Dana's plan"
        let events = told { for reason in ClaudeError.Reason.allCases { Usage.problem(.answer, ClaudeError.failed(secret, reason)) } }
        // Each its own, or a failure would be left out as told already.
        #expect(events.count == ClaudeError.Reason.allCases.count && events.count { $0.values[.code] == .name(UsageCode.other) } == 1)
        #expect(!String(describing: events).contains("Dana"))
    }

    @Test func whatTheAIWasAskedIsRough() async throws {
        let tally = CallTally()
        func values() -> [UsageEvent.Key: UsageValue] { tally.values(ending: .user, began: nil, isKept: true) }
        #expect(values()[.requests] == .name(CallTally.Requests.none) && values()[.tokens] == .name(CallTally.Tokens.none) && values()[.topics] == .rough(0))
        let silent = CountingAssistant(ScriptedAssistant { _ in AsyncThrowingStream { $0.yield("Hi"); $0.finish() } }, in: tally.requests)
        _ = try await silent.run(AssistantRequest(instructions: "", prompt: "", job: .topic))
        #expect(values()[.requests] == .name(CallTally.Requests.to25) && values()[.topics] == .rough(1))
        #expect(values()[.tokens] == nil)  // It didn't tell.
        #expect([25, 26, 100, 101, 300, 301].map { CallTally.Requests($0) } == [.to25, .to100, .to100, .to300, .to300, .over300])
        #expect([1, 99_999, 100_000, 500_000, 2_000_000].map { CallTally.Tokens($0) } == [.under100k, .under100k, .to500k, .to2m, .over2m])
    }
    private enum FakeSystem: String, UsageName { case files }

    @Test func aProblemThatComesBackIsToldOnceForEachCall() {
        let events = told {
            for _ in 0..<3 { Usage.problem(.speech, .wordsLost) }
            Usage.forgetProblems()
            Usage.problem(.speech, .wordsLost, goesOn: false)
        }
        #expect(events.count == 2 && events.last?.values[.goesOn] == .flag(false))
    }

    @Test func aLimitSaysWhichAndHowItWasSeenButNotItsWords() {
        let secret = "You've hit your weekly limit, dana@example.com"
        func limit(_ kind: UsageLimit.Kind) -> ClaudeError { .usageLimit(resetsAt: Date(), .init(kind: kind, phrase: .weeklyLimit, isFlagged: true, message: secret)) }
        let events = told {
            for area in [UsageArea.answer, .liveNotes, .answer] { Usage.problem(area, limit(.weekly)) }
            Usage.problem(.answer, limit(.model))
            Usage.problem(.answer, ClaudeError.usageLimit(resetsAt: nil))
        }
        #expect(events.map { $0.values[.limit] } == [UsageLimit.Kind.weekly, .model, .unknown].map(UsageValue.name))
        #expect(events.first?.values.filter { $0.key != .provider } == [
            .area: .name(UsageArea.answer), .code: .name(UsageCode.usageLimit), .goesOn: .flag(true), .limit: .name(UsageLimit.Kind.weekly),
            .limitPhrase: .name(UsageLimit.Phrase.weeklyLimit), .isLimitFlagged: .flag(true), .knowsReset: .flag(true)])
        #expect(events.last?.values[.knowsReset] == .flag(false) && events.last?.values[.limitPhrase] == .name(UsageLimit.Phrase.none))
        #expect(!String(describing: events).contains("dana"))
    }

    @Test func everythingIsInTheDocs() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../docs/details.md").standardized
        let docs = try #require(try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n## Usage\n").last?.components(separatedBy: "\n## ").first)
        func names<T: UsageName>(_: T.Type) -> [String] { T.allCases.map(\.rawValue) }
        let lists: [[String]] = [
            names(UsageEvent.Name.self), names(UsageEvent.Key.self), names(UsageArea.self), names(UsageCode.self), names(UsageStep.self), names(UsageApp.self),
            names(UsageSetting.self), names(UsageAction.self), names(CallTally.Ending.self), names(CallTally.Length.self), names(CallTally.Requests.self), names(CallTally.Tokens.self), names(UsageAmount.self), names(UsageSystem.self),
            names(UsageLimit.Kind.self), names(UsageLimit.Phrase.self),
            AssistantProvider.allCases.map(\.rawValue), LanguageSetting.allCases.map(\.rawValue), ["macos", "chip", "platform", "app_version"],
        ]
        let all = lists.flatMap { $0 }
        #expect(all.filter { !docs.contains("`\($0)`") } == [])
    }

    /// Android lets through only names that it has too.
    @Test func androidKnowsWhatTheSharedCodeTells() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Android/app/src/main/kotlin/com/elashvili/baruch/Usage.kt").standardized
        let list = try #require(try String(contentsOf: file, encoding: .utf8).components(separatedBy: "SHARED_NAMES = \"\"\"").last?.components(separatedBy: "\"\"\"").first)
        func names<T: UsageName>(_: T.Type) -> [String] { T.allCases.map(\.rawValue) }
        let told: [[String]] = [names(UsageEvent.Name.self), names(UsageEvent.Key.self), names(UsageAmount.self), names(UsageArea.self), names(UsageCode.self),
                                names(UsageLimit.Kind.self), names(UsageLimit.Phrase.self), names(UsageSystem.self), names(CallTally.Ending.self), names(CallTally.Length.self),
                                names(CallTally.Requests.self), names(CallTally.Tokens.self)]
        #expect(Set(list.split(whereSeparator: \.isWhitespace).map(String.init)) == Set(told.flatMap { $0 }))
    }

    @Test func givingUpIsNotAFailure() {
        #expect(told { Usage.problem(.start, CancellationError()); Usage.problem(.hebrewDownload, URLError(.cancelled)) }.isEmpty)
    }

    @Test func onlyKnownAppsAreNamed() {
        #expect(UsageApp("us.zoom.xos") == .zoom && UsageApp("com.google.Chrome") == .browser && UsageApp("com.dana.secret-app") == .other)
        #expect(MeetingAppFinder.isUsedForCalls("com.google.Chrome") && MeetingAppFinder.isUsedForCalls("us.zoom.xos"))
    }

    @Test func lengthsAreRough() {
        #expect([60, 300, 1_000, 3_599, 3_600].map { CallTally.Length($0) } == [.under5, .to15, .to30, .to60, .over60])
        #expect([0, 5, 6, 21].map { UsageAmount($0) } == [.none, .few, .some, .many])
    }
}
