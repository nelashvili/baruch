import Foundation
import Testing
@testable import Baruch

struct UpdateTests {
    private let hash = String(repeating: "a", count: 64)
    private func version(_ text: String) -> Version { Version(text)! }

    private func release(_ files: [String], digest: String? = nil, draft: Bool = false, prerelease: Bool = false) -> [String: Any] {
        ["draft": draft, "prerelease": prerelease, "assets": files.map { ["name": $0, "browser_download_url": "https://example.com/\($0)", "digest": digest ?? "sha256:\(hash)"] }]
    }
    private func newest(_ releases: [[String: Any]], above current: String = "0.3") throws -> String? {
        try Release.newest(in: JSONSerialization.data(withJSONObject: releases), above: version(current))?.version.description
    }

    @Test func officialDownloadAcceptsOnlyBaruchGitHubReleases() {
        #expect(Release.isOfficialDownload(URL(string: "https://github.com/nelashvili/baruch/releases/download/v1.0/Baruch-1.0-update.zip")!))
        #expect(!Release.isOfficialDownload(URL(string: "http://github.com/nelashvili/baruch/releases/download/v1.0/Baruch-1.0-update.zip")!))
        #expect(!Release.isOfficialDownload(URL(string: "https://evil.example/nelashvili/baruch/releases/download/v1.0/Baruch-1.0-update.zip")!))
        #expect(!Release.isOfficialDownload(URL(string: "https://github.com/other/repo/releases/download/v1.0/Baruch-1.0-update.zip")!))
    }

    @Test func versionsCompareByNumber() {
        #expect(version("0.10") > version("0.9"))
        #expect(version("0.3.1") > version("0.3"))
        #expect(version("0.3.0") == version("0.3"))
        #expect(["", "1", "0.3-beta", "1.2.3.4", "1..2"].allSatisfy { Version($0) == nil })
    }

    @Test func theHighestForTheMacIsTaken() throws {
        #expect(try newest([release(["Baruch-0.9.dmg", "Baruch-0.9-update.apk"]), release(["Baruch-0.4-update.zip"]), release(["Baruch-0.10-update.zip", "Baruch-0.10.dmg"])]) == "0.10")
    }

    @Test func whatIsNoUpdateIsSkipped() throws {
        #expect(try newest([release(["Baruch-0.3-update.zip", "Baruch-0.2-update.zip"])]) == nil)
        #expect(try newest([release(["Baruch-0.4-update.zip"], draft: true), release(["Baruch-0.4-update.zip"], prerelease: true)]) == nil)
        #expect(try newest([release(["Baruch-0.4-update.zip"], digest: "sha1:abc")]) == nil)
        #expect(try newest([]) == nil)
    }

    @Test func itNeverRestartsUnderSomeone() {
        func may(busy: Bool = false, unsaved: Bool = false, call: Bool = false, draft: Bool = false, untouched: Bool = false, window: Bool = false) -> Bool {
            Updater.mayRestart(isBusy: busy, isUnsaved: unsaved, isOnCall: call, hasDraft: draft, isUntouched: untouched, hasWindow: window)
        }
        #expect(may() && may(untouched: true, window: true))
        #expect(!may(window: true))
        #expect(!may(busy: true) && !may(busy: true, untouched: true, window: true))
        #expect(!may(unsaved: true) && !may(unsaved: true, untouched: true, window: true))
        #expect(!may(draft: true) && !may(draft: true, untouched: true, window: true))
        #expect(!may(call: true) && !may(call: true, untouched: true, window: true))
    }

    @Test @MainActor func aVersionThatTheUserHeldUpIsTriedAgain() throws {
        let name = "test-\(UUID())", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        for earlier in [nil, "0.4"] {
            defaults.set(earlier, forKey: Updater.triedKey)
            nonisolated(unsafe) var tried: String?, isOpen = false
            nonisolated(unsafe) let settings = defaults
            Updater.end(for: version("0.5"), in: defaults, terminate: { tried = settings.string(forKey: Updater.triedKey) }, stayedOpen: { isOpen = true })
            // Known before Baruch ends, or a version that fails would end it again and again.
            #expect(defaults.string(forKey: Updater.triedKey) == "0.5")
            for _ in 0..<100 where !isOpen { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
            #expect(isOpen && tried == "0.5")
            #expect(defaults.string(forKey: Updater.triedKey) == earlier)
        }
    }

    // MARK: When to look

    private func minutes(_ count: Int) -> Duration { .seconds(60 * count) }

    @Test func itLooksAtTheStartAndThenEveryHour() {
        let start = ContinuousClock.now
        var schedule = UpdateSchedule()
        #expect(schedule.isDue(at: start))
        schedule.succeeded(at: start)
        #expect(!schedule.isDue(at: start + minutes(59)) && schedule.isDue(at: start + minutes(60)))
    }

    @Test func wakingAndTheEndOfACallBringItForwardButNotInABurst() {
        let start = ContinuousClock.now
        var schedule = UpdateSchedule()
        schedule.succeeded(at: start)
        schedule.isNudged = true
        #expect(!schedule.isDue(at: start + minutes(9)) && schedule.isDue(at: start + minutes(10)))
        schedule.succeeded(at: start + minutes(10))
        #expect(!schedule.isDue(at: start + minutes(69)) && schedule.isDue(at: start + minutes(70)))
    }

    @Test func aFailureIsTriedAgainLessAndLessOften() {
        var now = ContinuousClock.now, schedule = UpdateSchedule()
        for wait in [10, 20, 40, 60, 60, 60] {
            schedule.failed(at: now)
            #expect(!schedule.isDue(at: now + minutes(wait) - .seconds(1)) && schedule.isDue(at: now + minutes(wait)))
            now += minutes(wait)
        }
        schedule.succeeded(at: now)
        #expect(schedule.failures == 0 && !schedule.isDue(at: now + minutes(59)))
    }

    @Test func itWaitsAsLongAsGitHubSays() {
        let start = ContinuousClock.now
        var schedule = UpdateSchedule()
        schedule.failed(at: start, blockedFor: minutes(45))
        schedule.isNudged = true
        #expect(schedule.isBlocked(at: start + minutes(44)) && !schedule.isDue(at: start + minutes(44)))
        #expect(!schedule.isBlocked(at: start + minutes(45)) && schedule.isDue(at: start + minutes(45)))
        schedule.failed(at: start, blockedFor: .seconds(5))
        #expect(!schedule.isDue(at: start + minutes(9)))  // A short pause doesn't make it sooner.
    }

    @Test func gitHubsPauseIsReadFromItsAnswer() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func pause(_ status: Int, _ headers: [String: String]) -> Duration? {
            UpdateSchedule.pause(asked: HTTPURLResponse(url: Release.feed, statusCode: status, httpVersion: nil, headerFields: headers)!, now: now)
        }
        let used = ["x-ratelimit-remaining": "0", "x-ratelimit-reset": "1000900"]
        #expect(pause(403, used) == .seconds(900) && pause(429, used) == .seconds(900))
        #expect(pause(429, ["retry-after": "30"]) == .seconds(30))
        #expect(pause(200, used) == nil && pause(500, used) == nil)
        #expect(pause(403, ["x-ratelimit-remaining": "12", "x-ratelimit-reset": "1000900"]) == nil)
        #expect(pause(403, ["x-ratelimit-remaining": "0", "x-ratelimit-reset": "5"]) == .zero)
        #expect(pause(429, ["retry-after": "999999999"]) == .seconds(86_400))
    }

    @Test func anotherSignerIsRefused() {
        #expect(!Release.isGenuine(URL(filePath: "/System/Applications/Calculator.app"), id: "com.apple.calculator", isNotarized: false))
        #expect(!Release.isGenuine(URL(filePath: "/nowhere.app"), id: "com.elashvili.baruch", isNotarized: false))
    }

    // MARK: Files

    /// A folder with an app in place, and an update to `version` packed as release.sh does.
    private func withUpdate(_ version: String, needing system: String = "26.0", _ work: (_ app: URL, _ zip: URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "update-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        func app(_ place: String, _ version: String) throws -> URL {
            let app = folder.appending(path: place)
            try FileManager.default.createDirectory(at: app.appending(path: "Contents"), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": version, "LSMinimumSystemVersion": system], format: .xml, options: 0).write(to: app.appending(path: "Contents/Info.plist"))
            return app
        }
        let current = try app("installed/Baruch.app", "0.3"), new = try app("new/Baruch.app", version), zip = folder.appending(path: "update.zip")
        let pack = Process()
        pack.executableURL = URL(filePath: "/usr/bin/ditto")
        pack.arguments = ["-c", "-k", "--keepParent", new.path, zip.path]
        try pack.run()
        pack.waitUntilExit()
        try await work(current, zip)
    }
    private func shown(_ app: URL) -> String? { NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String }

    @Test func aGoodUpdateTakesThePlaceOfTheApp() async throws {
        try await withUpdate("0.4") { app, zip in
            let new = try await Updater.stage(Release(version: version("0.4"), file: zip, sha256: Release.sha256(of: zip)), for: app, id: "x", isGenuine: { _, _ in true })
            #expect(shown(app) == "0.3")
            try Updater.swap(new.app, with: app)
            #expect(shown(app) == "0.4" && shown(new.app) == "0.3")
            try FileManager.default.removeItem(at: new.folder)
        }
    }

    @Test func aBadUpdateIsRefused() async throws {
        try await withUpdate("0.2") { app, zip in
            let hash = try Release.sha256(of: zip)
            func stage(_ sha256: String, genuine: Bool) async throws { _ = try await Updater.stage(Release(version: version("0.4"), file: zip, sha256: sha256), for: app, id: "x", isGenuine: { _, _ in genuine }) }
            await #expect(throws: Updater.Problem.damaged) { try await stage(self.hash, genuine: true) }
            await #expect(throws: Updater.Problem.notGenuine) { try await stage(hash, genuine: false) }
            await #expect(throws: Updater.Problem.wrongVersion) { try await stage(hash, genuine: true) }
        }
    }

    @Test func anUpdateForANewerSystemIsRefused() async throws {
        try await withUpdate("0.4", needing: "99.1") { app, zip in
            await #expect(throws: Updater.Problem.needsMacOS("99.1")) {
                _ = try await Updater.stage(Release(version: version("0.4"), file: zip, sha256: Release.sha256(of: zip)), for: app, id: "x", isGenuine: { _, _ in true })
            }
        }
    }

    @Test func theOldAppStaysWhenTheNewOneCannotGoIn() async throws {
        try await withUpdate("0.4") { app, _ in
            let folder = app.deletingLastPathComponent().deletingLastPathComponent()
            #expect(throws: (any Error).self) { try Updater.swap(folder.appending(path: "missing.app"), with: app) }
            #expect(shown(app) == "0.3")
        }
    }
}
