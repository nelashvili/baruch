import Foundation
import Synchronization
@testable import BaruchNotes

/// A clock that only goes on when the test says so. BaruchKitTests has a link to this file.
final class TestClock: Sendable {
    private struct Sleeper { var until: Duration, wake: CheckedContinuation<Void, any Error> }
    private let state = Mutex((now: Duration.zero, sleepers: [UUID: Sleeper](), cancelled: Set<UUID>()))

    var clock: FlowClock { FlowClock(now: { self.now }, sleep: { try await self.sleep($0) }) }
    var now: Duration { state.withLock { $0.now } }
    /// When the next one that sleeps wants to be woken.
    var next: Duration? { state.withLock { $0.sleepers.values.map(\.until).min() } }

    func advance(by step: Duration) {
        let due = state.withLock { state in
            state.now += step
            let due = state.sleepers.filter { $0.value.until <= state.now }
            for id in due.keys { state.sleepers[id] = nil }
            return due.values.sorted { $0.until < $1.until }
        }
        for sleeper in due { sleeper.wake.resume() }
    }

    private func sleep(_ time: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let isOver: Bool? = state.withLock { state in
                    if state.cancelled.remove(id) != nil { return nil }
                    if time <= .zero { return true }
                    state.sleepers[id] = Sleeper(until: state.now + time, wake: continuation)
                    return false
                }
                if isOver != false { continuation.resume(with: isOver == nil ? .failure(CancellationError()) : .success(())) }
            }
        } onCancel: {
            let sleeper = state.withLock { state in
                let sleeper = state.sleepers.removeValue(forKey: id)
                if sleeper == nil { state.cancelled.insert(id) }
                return sleeper
            }
            sleeper?.wake.resume(throwing: CancellationError())
        }
    }
}
