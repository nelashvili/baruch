import Foundation

/// When to look for an update again. It asks nobody for the time, so tests don't have to wait.
struct UpdateSchedule {
    typealias Instant = ContinuousClock.Instant  // Goes on while the Mac sleeps.
    static let usual = Duration.seconds(3600), least = Duration.seconds(600)

    private(set) var checked: Instant?
    /// In a row.
    private(set) var failures = 0
    private var blockedUntil: Instant?
    /// The Mac woke or a call ended, so an update can come sooner than usual, but still not right after the last look.
    var isNudged = false

    func isDue(at now: Instant) -> Bool {
        guard !isBlocked(at: now) else { return false }
        guard let checked else { return true }
        let retry = failures == 0 ? Self.usual : min(Self.usual, Self.least * (1 << min(failures - 1, 3)))  // 10, 20, 40, 60 minutes.
        return now - checked >= (isNudged ? Self.least : retry)
    }

    /// GitHub asked to be left alone. That holds for the user too.
    func isBlocked(at now: Instant) -> Bool { blockedUntil.map { now < $0 } ?? false }

    mutating func succeeded(at now: Instant) { self = Self(); checked = now }
    mutating func failed(at now: Instant, blockedFor pause: Duration? = nil) {
        (checked, failures, isNudged) = (now, failures + 1, false)
        blockedUntil = pause.map { now + $0 }
    }

    /// How long GitHub wants to be left alone, when it refused because of too many requests. An office shares one limit.
    static func pause(asked response: HTTPURLResponse, now: Date = .now) -> Duration? {
        guard [403, 429].contains(response.statusCode) else { return nil }
        func number(_ header: String) -> Int? { response.value(forHTTPHeaderField: header).flatMap { Int($0) } }
        var seconds = number("Retry-After")
        if seconds == nil, number("X-RateLimit-Remaining") == 0 {
            seconds = number("X-RateLimit-Reset").map { $0.subtractingReportingOverflow(Int(now.timeIntervalSince1970)).partialValue }
        }
        return seconds.map { .seconds(min(max($0, 0), 86_400)) }  // A Mac's clock can be wrong.
    }
}
