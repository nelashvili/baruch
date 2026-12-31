import BaruchKit
import Foundation
import Observation
import os

private let log = Logger(subsystem: "com.elashvili.baruch", category: "usage")

/// Keeps what `Usage` tells on this Mac, and sends it to PostHog about once a day, never during a call. The events can't hold
/// anything that was said or written: see `UsageValue`. docs/details.md lists them.
@MainActor @Observable
final class UsageLog {
    static let shared = UsageLog()

    /// Only once the user said so. Turned off, what wasn't sent is deleted, and so is the ID.
    var isOn: Bool {
        get { answer ?? false }
        set {
            guard newValue != answer else { return }
            answer = newValue
            defaults.set(newValue, forKey: Self.onKey)
            guard newValue else { return forget() }
            waiting = readFile()  // What an earlier version left goes too, now that the user said yes.
            if defaults.string(forKey: Self.idKey) == nil { startAnew() }
            defaults.set(isInCall ? "call" : "open", forKey: Self.runningKey)
        }
    }
    /// Nil until the user answered. Nothing is kept or sent then, and what an earlier version left stays as it is.
    private var answer: Bool?
    var isUnanswered: Bool { isActive && answer == nil }
    /// False in a build that isn't published, and in test runs: nothing is kept or sent, and there is no question and no switch.
    let isActive: Bool
    static let details = URL(string: "https://github.com/nelashvili/baruch/blob/main/docs/details.md#usage")!

    /// Lets the project take in events, and nothing else. It is meant to be public.
    private static let key = "phc_ui8UqEy9wmRv3CW28zheBda95txc5ry2o2x2af68fFqw"
    private static let server = URL(string: "https://eu.i.posthog.com/batch/")!
    static let onKey = "sharesUsage", idKey = "usageID", sentKey = "usageSentAt", runningKey = "usageRunning", versionKey = "usageVersion"
    static let day: TimeInterval = 86_400
    static let most = 500

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let common: [String: Any]
    /// Sends one batch and gives the server's status, nil when it wasn't reached.
    @ObservationIgnored private let post: @Sendable (Data) async -> Int?
    @ObservationIgnored private(set) var waiting: [[String: Any]] = []
    /// Known also while it is off, in case it is turned on during a call.
    @ObservationIgnored private var isInCall = false
    @ObservationIgnored private var nextTry = Date.distantPast
    /// For trying it in a build that isn't published: -test-usage-url <URL> sends there, and right away. The question comes too.
    private static let testServer = isPublished ? nil : UserDefaults.standard.string(forKey: "test-usage-url").flatMap(URL.init)
    /// A trial copy with an ID of its own can be signed like the published app, but isn't it.
    private static let isPublished = Updater.shared.current != nil && Bundle.main.bundleIdentifier == "com.elashvili.baruch"

    /// Followed, a redirect would end at a page that says 200 without having taken anything in.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    /// Keeps no cookies, which could tell this Mac from others.
    private static let connection = {
        let settings = URLSessionConfiguration.ephemeral
        (settings.httpCookieStorage, settings.httpShouldSetCookies) = (nil, false)
        return URLSession(configuration: settings, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private convenience init() {
        let isTest = Self.testServer != nil, server = Self.testServer ?? Self.server
        self.init(isActive: !AutomatedRun.isRequested && (isTest || Self.isPublished), defaults: .standard,
                  file: .applicationSupportDirectory.appending(path: "Baruch/usage.json")) { body in
            var request = URLRequest(url: server, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Baruch", forHTTPHeaderField: "User-Agent")  // By default macOS adds its version.
            request.setValue("en", forHTTPHeaderField: "Accept-Language")  // And every language of the user.
            guard let (_, response) = try? await Self.connection.upload(for: request, from: body) else { return nil }
            return (response as? HTTPURLResponse)?.statusCode
        }
    }

    init(isActive: Bool, defaults: UserDefaults, file: URL, post: @escaping @Sendable (Data) async -> Int?) {
        (self.isActive, self.defaults, self.file, self.post) = (isActive, defaults, file, post)
        answer = defaults.object(forKey: Self.onKey) as? Bool
        common = Self.aboutThisMac
        guard isActive, isOn else { return }
        waiting = readFile()
        if defaults.string(forKey: Self.idKey) == nil { startAnew() }
    }

    /// Before anything is told.
    func begin() {
        guard isActive else { return }
        Usage.report = { [weak self] in self?.add($0) }
        guard isOn else { return }
        if let last = defaults.string(forKey: Self.runningKey) { Usage.tell(.endedBadly, [.duringCall: .flag(last == "call")]) }
        defaults.set("open", forKey: Self.runningKey)
        let version = common["app_version"] as? String
        if let last = defaults.string(forKey: Self.versionKey), last != version { Usage.tell(.update, [.step: .name(UsageStep.installed)]) }
        defaults.set(version, forKey: Self.versionKey)
    }

    /// As the last thing before Baruch ends, so the next start knows that it ended well.
    func end() { if isActive { defaults.removeObject(forKey: Self.runningKey) } }

    func add(_ event: UsageEvent, at time: Date = Date()) {
        guard isActive else { return }
        if [.callStarted, .callEnded].contains(event.name) { isInCall = event.name == .callStarted }
        guard isOn else { return }
        if [.callStarted, .callEnded].contains(event.name) { defaults.set(isInCall ? "call" : "open", forKey: Self.runningKey) }
        waiting = (waiting + [Self.entry(event, about: common, at: time)]).suffix(Self.most)
        save()
    }

    /// What is sent of one event, without the ID, which is added when it goes.
    static func entry(_ event: UsageEvent, about common: [String: Any], at time: Date) -> [String: Any] {
        var properties = common
        for (key, value) in event.values {
            switch value.kind {
            case .flag(let flag): properties[key.rawValue] = flag
            case .number(let number): properties[key.rawValue] = number
            case .name(let name): properties[key.rawValue] = name
            }
        }
        // No profile of a person, and no looking up where the IP address is.
        (properties["$process_person_profile"], properties["$geoip_disable"]) = (false, true)
        return ["uuid": UUID().uuidString, "event": event.name.rawValue, "timestamp": day(time), "properties": properties]
    }

    /// Only the date: the times of someone's calls could be matched with a calendar.
    static func day(_ time: Date) -> String { time.formatted(.iso8601.year().month().day()) + "T00:00:00Z" }

    // MARK: Sending

    /// Goes on for as long as Baruch runs.
    func run(_ model: AppModel) async {
        guard isActive else { return }
        let isTest = Self.testServer != nil
        while !Task.isCancelled {
            if !model.isBusy { await sendIfDue(always: isTest) }
            try? await Task.sleep(for: .seconds(isTest ? 5 : 600))
        }
    }

    func sendIfDue(now: Date = Date(), always: Bool = false) async {
        guard isActive, isOn, !waiting.isEmpty, let id = defaults.string(forKey: Self.idKey), now >= nextTry || nextTry.timeIntervalSince(now) > 3_600 else { return }  // The clock may have been set back.
        // A clock that was wrong must not keep it from ever being due.
        let since = now.timeIntervalSince(defaults.object(forKey: Self.sentKey) as? Date ?? .distantPast)
        guard always || since >= Self.day || since < 0 else { return }
        let batch = waiting.map { event in event.merging(["distinct_id": id]) { $1 } }
        guard let body = try? JSONSerialization.data(withJSONObject: ["api_key": Self.key, "batch": batch] as [String: Any]) else { return }
        let status = await post(body)
        // One that is refused would be refused again, and nothing after it would get through.
        guard let status, 200..<300 ~= status || 400..<500 ~= status, status != 408, status != 429 else {
            log.notice("Usage couldn't be sent, status \(status ?? 0)")
            return nextTry = now + 3_600
        }
        let sent = Set(batch.compactMap { $0["uuid"] as? String })
        waiting.removeAll { sent.contains($0["uuid"] as? String ?? "") }
        // Turned off and on meanwhile, it has another ID, whose first batch goes after an hour.
        if isOn, defaults.string(forKey: Self.idKey) == id { defaults.set(now, forKey: Self.sentKey) }
        save()
    }

    /// Without what a damaged file has.
    private func readFile() -> [[String: Any]] {
        let events = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
        return events.filter { $0["uuid"] is String && $0["event"] is String && $0["properties"] is [String: Any] }
    }

    private func save() {
        guard !waiting.isEmpty, let data = try? JSONSerialization.data(withJSONObject: waiting) else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    private func startAnew() {
        defaults.set(UUID().uuidString, forKey: Self.idKey)
        // The first batch goes after an hour, so those who try Baruch only once count too.
        defaults.set(Date(timeIntervalSinceNow: 3_600 - Self.day), forKey: Self.sentKey)
    }

    private func forget() {
        waiting = []
        save()
        for key in [Self.idKey, Self.sentKey, Self.runningKey, Self.versionKey] { defaults.removeObject(forKey: key) }
    }

    // MARK: About this Mac

    /// The same for very many Macs, so it doesn't tell one from another.
    private static var aboutThisMac: [String: Any] {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        return ["app_version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0", "platform": "mac",
                "macos": "\(system.majorVersion).\(system.minorVersion)", "chip": chip]
    }

    /// Such as "Apple M4". Whether it is a Pro, Max or Ultra is left out: few have some of those.
    private static var chip: String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var bytes = [UInt8](repeating: 0, count: size)
        sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0)
        return known(chip: String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self))
    }

    static func known(chip: String) -> String {
        chip.wholeMatch(of: /(Apple [AM]\d{1,2})( Pro| Max| Ultra)?/).map { String($0.1) } ?? "other"
    }
}
