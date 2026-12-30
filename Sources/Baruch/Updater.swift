import AppKit
import BaruchKit
import BaruchUI
import Observation
import os

private let log = Logger(subsystem: "com.elashvili.baruch", category: "update")

/// Keeps Baruch up to date with its releases on GitHub: looks at every start and about once an hour, but not during a call, and puts
/// the new version in place when Baruch ends. It ends by itself for that only when nobody is using it.
@MainActor @Observable
final class Updater {
    static let shared = Updater()

    private(set) var state = UpdateState.idle
    var isAutomatic = UserDefaults.standard.object(forKey: "updatesAutomatically") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isAutomatic, forKey: "updatesAutomatically")
            if isAutomatic != oldValue { Usage.tell(.settingChanged, [.setting: .name(UsageSetting.updatesAutomatically), .isOn: .flag(isAutomatic)]) }
            if isAutomatic, !oldValue { Task { await check() } }
        }
    }
    let current: Version?
    /// The new app, checked, on the same disk as this one.
    @ObservationIgnored private var staged: (app: URL, folder: URL, version: Version)?
    @ObservationIgnored private var opensAgain: Reopening?
    /// The user asked for this version, so it goes in at the next quit even when updates aren't automatic.
    @ObservationIgnored private var isWanted = false

    private enum Reopening { case inFront, inMenuBar }
    @ObservationIgnored private var schedule = UpdateSchedule()
    @ObservationIgnored private var isChecking = false
    @ObservationIgnored private var isAsleep = false
    @ObservationIgnored private var isOnCall: () -> Bool = { false }
    /// What GitHub last answered, so it needn't send the same list every hour.
    @ObservationIgnored private var listed: (etag: String, newest: Release?)?
    /// Downloaded and no good. Getting it again every hour would be no better.
    @ObservationIgnored private var refused: (release: Release, why: Problem, at: ContinuousClock.Instant)?
    /// Told once, however often its download is tried.
    @ObservationIgnored private var found: Version?
    private static let day = Duration.seconds(86_400)
    /// True in the shipped `com.elashvili.baruch` app; a local trial copy with its own ID can still test feeds.
    private static let isOfficialRelease: Bool = {
        #if PUBLISHED
        true
        #else
        Release.isPublished && Bundle.main.bundleIdentifier == "com.elashvili.baruch"
        #endif
    }()
    /// For trying an update: -test-update-feed <URL of a list like GitHub's>. Ignored in published builds.
    private static let feed = isOfficialRelease ? Release.feed : (UserDefaults.standard.string(forKey: "test-update-feed").flatMap(URL.init) ?? Release.feed)
    /// The version Baruch last ended for. If it's still newer than this one, that failed, and ending again would go on forever.
    static let triedKey = "updateTried"

    private init() {
        // Only a published build. One built here has a low version, and would be replaced with the release.
        let isPublished = !AutomatedRun.isRequested && Release.isPublished
        current = isPublished ? (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap(Version.init) : nil
    }

    /// Started by an update that came while no window was open, so none should open now.
    static var staysInMenuBar: Bool { UserDefaults.standard.bool(forKey: "stays-in-menu-bar") }

    /// Goes on for as long as Baruch runs.
    func run(_ model: AppModel) async {
        guard current != nil else { return }
        let start = ContinuousClock.now, setup = model.setup
        let session = model.session
        isOnCall = { session.state != .idle }
        watchSleep()
        var wasOnCall = false
        while !Task.isCancelled {
            if isOnCall() { wasOnCall = true } else if wasOnCall { (wasOnCall, schedule.isNudged) = (false, true) }
            if isAutomatic, !isAsleep, schedule.isDue(at: .now) { await check() }
            let isNew = .now - start < .seconds(60)
            if isAutomatic, let staged, UserDefaults.standard.string(forKey: Self.triedKey) != staged.version.description {
                func may(isOnCall: Bool) -> Bool {
                    Self.mayRestart(isBusy: model.isBusy, isUnsaved: model.hasUnsaved, isOnCall: isOnCall, hasDraft: model.hasDraft,
                                    isUntouched: isNew && model.setup == setup && model.selection == nil, hasWindow: hasWindow)
                }
                // Asked last, because it takes a moment, in which the user can do something.
                if may(isOnCall: false) {
                    let isOnCall = await AppModel.isAnyAppUsingMicrophone()
                    if isAutomatic, may(isOnCall: isOnCall) { restart(hasWindow ? .inFront : .inMenuBar) }
                }
            }
            try? await Task.sleep(for: .seconds(isNew ? 1 : 30))
        }
    }

    private func watchSleep() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Updater.shared.isAsleep = true }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(20))  // The network takes a moment to come back.
                (Updater.shared.isAsleep, Updater.shared.schedule.isNudged) = (false, true)
            }
        }
    }

    /// Hiding Baruch leaves its windows as they were, but macOS then says they aren't visible.
    private var hasWindow: Bool { NSApp.isHidden || NSApp.windows.contains { $0.canBecomeMain && $0.isVisible || $0.isMiniaturized } }

    /// Someone on a call is about to press Start, and must find Baruch there. A draft is what was typed or added for the next call,
    /// which is lost when Baruch ends, also when its window is closed. So is a call that couldn't be saved.
    nonisolated static func mayRestart(isBusy: Bool, isUnsaved: Bool, isOnCall: Bool, hasDraft: Bool, isUntouched: Bool, hasWindow: Bool) -> Bool {
        !isBusy && !isUnsaved && !isOnCall && !hasDraft && (isUntouched || !hasWindow)
    }

    // MARK: Getting it

    func check(byUser: Bool = false) async {
        guard let current, !isChecking, !isOnCall(), !schedule.isBlocked(at: .now) else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            try await look(above: current, byUser: byUser)
            schedule.succeeded(at: .now)
        } catch {
            if schedule.failures == 0 {  // Not again for each retry, as on a Mac that is offline all day.
                Usage.tell(.update, [.step: .name(UsageStep.failed)])
                Usage.problem(.update, error)
            }
            let blocked = error as? Blocked
            schedule.failed(at: .now, blockedFor: blocked?.pause)
            log.error("Update failed: \(String(describing: error), privacy: .private)")
            state = staged.map { .ready($0.version.description) } ?? .failed((error as? Problem)?.text ?? blocked?.text ?? String(localized: "GitHub couldn't be reached."))
        }
    }

    private func look(above current: Version, byUser: Bool) async throws {
        // One that is ready stays so, or its button would go away for a moment every hour.
        func show(_ new: UpdateState) { if staged == nil { state = new } }
        show(.checking)
        guard let release = try await newest(above: current) else {
            discard()  // It was taken back.
            return state = .upToDate
        }
        if let staged, staged.version > release.version { discard() }
        if let staged, staged.version >= release.version { return state = .ready(staged.version.description) }
        let app = Bundle.main.bundleURL
        // Also false for an app opened right from its disk image or from Downloads, which macOS runs from a read-only copy.
        guard FileManager.default.isWritableFile(atPath: app.path), FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            return state = .needsDownload(release.version.description, Release.page)
        }
        if !byUser, let refused, refused.release == release, .now - refused.at < Self.day { return show(.failed(refused.why.text)) }
        guard !isOnCall() else { return show(.idle) }  // It began meanwhile. Its end brings the next look.
        show(.downloading)
        if found != release.version { Usage.tell(.update, [.step: .name(UsageStep.found)]) }
        found = release.version
        let new: (app: URL, folder: URL)
        do {
            guard Self.feed != Release.feed || Release.isOfficialDownload(release.file) else { throw Problem.notGenuine }
            new = try await Self.stage(release, for: app, id: Bundle.main.bundleIdentifier ?? "")
        }
        catch let why as Problem {
            refused = (release, why, .now)
            throw why
        }
        discard()
        staged = (new.app, new.folder, release.version)
        state = .ready(release.version.description)
    }

    private func newest(above current: Version) async throws -> Release? {
        var request = Self.request(Self.feed)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let listed { request.setValue(listed.etag, forHTTPHeaderField: "If-None-Match") }
        let (json, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        if let listed, http?.statusCode == 304 { return listed.newest }
        try Self.expectSuccess(response)
        let newest = try Release.newest(in: json, above: current)
        listed = http?.value(forHTTPHeaderField: "ETag").map { ($0, newest) }
        return newest
    }

    /// GitHub had too many requests, perhaps from others in the same office.
    struct Blocked: Error, UsageCoded {
        let pause: Duration
        var usageCode: UsageCode { .unavailable }
        var text: String { String(localized: "GitHub had too many requests from this network. Try again after \((Date.now + TimeInterval(pause.components.seconds)).formatted(date: .omitted, time: .shortened)).") }
    }

    enum Problem: Error, Equatable, UsageCoded {
        var usageCode: UsageCode {
            switch self {
            case .damaged: .damaged
            case .notGenuine: .notGenuine
            case .wrongVersion: .wrongVersion
            case .needsMacOS: .needsNewerMacOS
            }
        }
        case damaged, notGenuine, wrongVersion
        case needsMacOS(String)
        var text: String {
            switch self {
            case .damaged: String(localized: "The update arrived damaged.")
            case .notGenuine: String(localized: "The update isn't signed by Baruch's developer, so it wasn't installed.")
            case .wrongVersion: String(localized: "The update isn't the version it says it is.")
            case .needsMacOS(let version): String(localized: "The new version of Baruch needs macOS \(version).")
            }
        }
    }

    /// Says only that it's Baruch. By default macOS adds its version and the app's.
    private nonisolated static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Baruch", forHTTPHeaderField: "User-Agent")
        return request
    }

    private nonisolated static func expectSuccess(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse, response.statusCode != 200 else { return }
        if let pause = UpdateSchedule.pause(asked: response) { throw Blocked(pause: pause) }
        throw URLError(.badServerResponse)
    }

    /// Downloads the release next to `app`, on the same disk, and checks it.
    nonisolated static func stage(_ release: Release, for app: URL, id: String,
                                  isGenuine: @Sendable (URL, String) -> Bool = { Release.isGenuine($0, id: $1, isNotarized: true) }) async throws -> (app: URL, folder: URL) {
        let (download, response) = try await URLSession.shared.download(for: request(release.file))
        defer { try? FileManager.default.removeItem(at: download) }
        try expectSuccess(response)
        guard try Release.sha256(of: download) == release.sha256 else { throw Problem.damaged }
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        do {
            let unpack = Process()
            unpack.executableURL = URL(filePath: "/usr/bin/ditto")
            unpack.arguments = ["-x", "-k", download.path, folder.path]
            try unpack.run()
            unpack.waitUntilExit()
            let new = folder.appending(path: "Baruch.app")
            guard unpack.terminationStatus == 0, FileManager.default.fileExists(atPath: new.path) else { throw Problem.damaged }
            guard isGenuine(new, id) else { throw Problem.notGenuine }
            // An older one is genuine too.
            let info = NSDictionary(contentsOf: new.appending(path: "Contents/Info.plist"))
            guard (info?["CFBundleShortVersionString"] as? String).flatMap(Version.init) == release.version else { throw Problem.wrongVersion }
            // Or an app that works would be replaced with one that doesn't open.
            if let needed = info?["LSMinimumSystemVersion"] as? String, !runs(needed) { throw Problem.needsMacOS(needed) }
            return (new, folder)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    private nonisolated static func runs(_ system: String) -> Bool {
        let parts = system.split(separator: ".").map { Int($0) ?? 0 } + [0, 0, 0]
        return ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: parts[0], minorVersion: parts[1], patchVersion: parts[2]))
    }

    private func discard() {
        if let staged { try? FileManager.default.removeItem(at: staged.folder) }
        staged = nil
    }

    // MARK: Putting it in place

    /// Asked for by the user. A draft goes only if they say so, and as when quitting, so does a call that can't be saved. A call can begin while they are asked.
    func restart(_ model: AppModel) {
        isWanted = true
        guard !model.hasDraft || confirmsLoss(), !model.isBusy else { return }
        restart(.inFront)
    }

    private func confirmsLoss() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Restart and lose what you added for the next call?")
        alert.informativeText = String(localized: "Names, background notes and files for the next call aren't saved. The update also goes in when you next quit \(productName).")
        alert.addButton(withTitle: String(localized: "Not Now"))
        alert.addButton(withTitle: String(localized: "Restart and Lose Them")).hasDestructiveAction = true
        NSApplication.shared.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func restart(_ how: Reopening) {
        guard let staged else { return }
        opensAgain = how
        Self.end(for: staged.version) { Updater.shared.opensAgain = nil }
    }

    /// If something keeps Baruch open, such as the user when a call isn't saved, the version wasn't tried, and may restart Baruch later.
    static func end(for version: Version, in defaults: UserDefaults = .standard, terminate: @escaping @MainActor @Sendable () -> Void = { NSApplication.shared.terminate(nil) },
                    stayedOpen: @escaping @MainActor @Sendable () -> Void) {
        let earlier = defaults.string(forKey: triedKey)
        defaults.set(version.description, forKey: triedKey)
        nonisolated(unsafe) let defaults = defaults  // It can be used from any thread.
        CleanExit.onMain {
            terminate()
            defaults.set(earlier, forKey: triedKey)
            stayedOpen()
        }
    }

    /// As the last thing before Baruch ends.
    func finish() {
        if let staged, isAutomatic || isWanted, !Uninstall.isWanted {
            do { try Self.swap(staged.app, with: Bundle.main.bundleURL) }
            catch {
                Usage.problem(.update, .notReplaced)
                log.error("The update couldn't be put in place: \(String(describing: error), privacy: .private)")
            }
        }
        discard()
        guard let opensAgain, !Uninstall.isWanted else { return }
        // Waits for this one to end. In the menu bar only, it also stays behind what the user is doing.
        let open = Process()
        open.executableURL = URL(filePath: "/bin/sh")
        let app = Bundle.main.bundleURL.path
        open.arguments = ["-c", #"while kill -0 "$0" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open "$@""#, String(ProcessInfo.processInfo.processIdentifier)]
            + (opensAgain == .inFront ? [app] : ["-g", app, "--args", "-stays-in-menu-bar", "YES"])
        try? open.run()
    }

    /// In one step, so there is an app in place at every moment. The old one ends up where the new one was.
    nonisolated static func swap(_ new: URL, with old: URL) throws {
        guard renamex_np(new.path, old.path, UInt32(RENAME_SWAP)) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }
}
