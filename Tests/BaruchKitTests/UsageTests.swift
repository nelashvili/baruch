@testable import BaruchCore
import BaruchNotes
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
            names(UsageSetting.self), names(UsageAction.self), names(CallTally.Ending.self), names(CallTally.Length.self), names(UsageAmount.self), names(UsageSystem.self),
            names(UsageLimit.Kind.self), names(UsageLimit.Phrase.self),
            AssistantProvider.allCases.filter { $0 != .host }.map(\.rawValue), LanguageSetting.own.map(\.rawValue), ["macos", "chip", "platform", "app_version"],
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
                                names(UsageLimit.Kind.self), names(UsageLimit.Phrase.self), names(UsageSystem.self), names(CallTally.Ending.self), names(CallTally.Length.self)]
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
