/// The time for what waits, so that a test can have it in hand.
package struct FlowClock: Sendable {
    /// Since a moment that stays the same.
    package var now: @Sendable () -> Duration
    package var sleep: @Sendable (Duration) async throws -> Void

    package init(now: @escaping @Sendable () -> Duration, sleep: @escaping @Sendable (Duration) async throws -> Void) { (self.now, self.sleep) = (now, sleep) }

    private static let start = ContinuousClock.now
    package static let real = Self(now: { start.duration(to: .now) }, sleep: { try await Task.sleep(for: $0) })
}

extension Duration {
    /// As the core has times. Whole ones, so a little less than it was.
    package var inMilliseconds: Int { Int(components.seconds) * 1000 + Int(components.attoseconds / 1_000_000_000_000_000) }
}
