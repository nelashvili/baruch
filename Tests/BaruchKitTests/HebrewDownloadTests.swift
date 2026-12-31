@testable import BaruchCore
@testable import BaruchUI
import Foundation
import Synchronization
import Testing
@testable import BaruchKit

/// The Hebrew model goes on by itself for whoever asked for it, and for nobody else. Nothing is downloaded: each try ends as the test says.
@MainActor @Suite(.serialized)
final class HebrewDownloadTests {
    private enum Try { case works, waits, fails(any Error) }
    private struct Disk { var isDownloaded = false, tries: [Try] = [], count = 0 }

    private let suite = "baruch-hebrew-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let disk = Mutex(Disk())
    private let offline = Try.fails(URLError(.notConnectedToInternet))

    init() { defaults = UserDefaults(suiteName: suite)! }
    isolated deinit { defaults.removePersistentDomain(forName: suite) }

    /// The tries come one after another, and those after them work.
    private func make(_ tries: Try..., patience: Duration = .milliseconds(20)) -> AppModel {
        disk.withLock { $0.tries = tries }
        let engine = HebrewEngine(isDownloaded: { [self] in disk.withLock { $0.isDownloaded } }, download: { [self] _ in
            switch disk.withLock({ $0.count += 1; return $0.tries.isEmpty ? .works : $0.tries.removeFirst() }) {
            case .works: disk.withLock { $0.isDownloaded = true }
            case .waits: try await Task.sleep(for: .seconds(60))
            case .fails(let error): throw error
            }
        }, warmUp: {}, patience: patience)
        let library = CallLibrary(store: nil) { ScriptedAssistant { _ in AsyncThrowingStream { $0.finish() } } }
        return AppModel(session: CallSession(library: library, translator: FakeTranslator()), library: library, hebrewEngine: engine, defaults: defaults)
    }
    private var count: Int { disk.withLock { $0.count } }
    private var isWanted: Bool { defaults.bool(forKey: "hebrewModelIsWanted") }
    private func hasFailed(_ app: AppModel) -> Bool { if case .failed = app.hebrew.download { true } else { false } }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }
    private func aWhile() async { try? await Task.sleep(for: .milliseconds(100)) }

    /// What is told about the download meanwhile. Other tests may tell of other things.
    private func told(_ work: () async throws -> Void) async rethrows -> [String] {
        var all: [String] = []
        let before = Usage.report
        Usage.report = { event in
            if event.name == .hebrewDownload {
                let step = [UsageStep.started, .finished, .cancelled, .failed].first { event.values[.step] == .name($0) }
                all.append((step?.rawValue ?? "?") + (event.values[.minutes] == nil ? "" : " with minutes"))
            } else if event.values[.area] == .name(UsageArea.hebrewDownload) {
                all.append(event.values[.goesOn] == .flag(true) ? "problem, goes on" : "problem")
            }
        }
        defer { Usage.report = before }
        Usage.forgetProblems()
        try await work()
        return all
    }

    @Test func whoeverNeverAskedGetsNoDownload() async {
        let app = make()
        app.goOnWithHebrew()
        await aWhile()
        #expect(count == 0 && app.hebrew.download == .notStarted && !isWanted)
        // Nor whoever only looked at the question.
        app.hebrewActions.close()
        make().goOnWithHebrew()
        await aWhile()
        #expect(count == 0)
    }

    @Test func itGoesOnAtTheNextStart() async {
        let first = make(.waits)
        first.hebrewActions.download()
        #expect(await eventually { count == 1 } && isWanted && first.isBusy)

        let second = make(.waits, .works)
        let events = await told {
            second.goOnWithHebrew()
            #expect(await eventually { count == 2 })
            #expect(second.hebrew.download == .running(0) && !second.isBusy)  // An update need not wait for it.
            second.goOnWithHebrew()
            await aWhile()
            #expect(count == 2)
        }
        #expect(events.isEmpty)

        let third = make()
        let last = await told {
            third.goOnWithHebrew()
            #expect(await eventually { third.hebrew.download == .done })
        }
        #expect(last == ["finished"])
        #expect(!isWanted && count == 3)
        make().goOnWithHebrew()
        await aWhile()
        #expect(count == 3)
        for app in [first, second] { app.hebrewActions.cancelDownload() }
    }

    @Test func itIsTriedAgainWhileBaruchStaysOpen() async {
        let app = make(offline, offline, .fails(TranscriberError(.modelNotDownloaded, "Busy.", mayPass: true)))
        let events = await told {
            app.hebrewActions.download()
            #expect(app.isBusy)
            #expect(await eventually { hasFailed(app) } && app.hebrew.triesAgain && !app.isBusy && isWanted)
            #expect(await eventually { app.hebrew.download == .done })
        }
        #expect(events == ["started", "problem, goes on", "finished"])
        #expect(count == 4 && !app.hebrew.triesAgain && !isWanted && !app.isBusy)
    }

    /// It would fail again, so it waits for the user, or for the next start.
    @Test func aFullDiskIsNotTriedAgain() async {
        let app = make(.fails(CocoaError(.fileWriteOutOfSpace)))
        let events = await told {
            app.hebrewActions.download()
            #expect(await eventually { hasFailed(app) })
            await aWhile()
        }
        #expect(events == ["started", "failed", "problem"])
        #expect(count == 1 && !app.hebrew.triesAgain && isWanted)
        app.hebrewActions.download()
        #expect(await eventually { app.hebrew.download == .done })
    }

    @Test func cancellingEndsIt() async {
        let app = make(.waits)
        app.hebrewActions.download()
        #expect(await eventually { count == 1 })
        app.hebrewActions.cancelDownload()
        #expect(app.hebrew.download == .notStarted && !isWanted)

        // Also between two tries.
        let other = make(offline)
        other.hebrewActions.download()
        #expect(await eventually { other.hebrew.triesAgain })
        other.hebrewActions.cancelDownload()
        await aWhile()
        #expect(count == 2 && other.hebrew.download == .notStarted && !other.hebrew.triesAgain && !isWanted)
        make().goOnWithHebrew()
        await aWhile()
        #expect(count == 2)
    }

    @Test func theUserNeedNotWaitForTheNextTry() async {
        let app = make(offline, patience: .seconds(60))
        app.hebrewActions.download()
        #expect(await eventually { app.hebrew.triesAgain })
        let events = await told {
            app.hebrewActions.download()
            #expect(await eventually { app.hebrew.download == .done })
        }
        #expect(events == ["started", "finished with minutes"] && count == 2)
    }

    @Test func itIsNotTriedDuringACall() async {
        let app = make(offline)
        app.session.takesNotes = false
        app.session.beginCall()
        app.hebrewActions.download()
        #expect(await eventually { app.hebrew.triesAgain })
        await aWhile()
        #expect(count == 1)
        await app.session.stop()
        #expect(await eventually { app.hebrew.download == .done } && count == 2)
    }
}
