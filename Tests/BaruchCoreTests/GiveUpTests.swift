import Foundation
import Synchronization
import Testing
@testable import BaruchCore

/// Giving up on Apple's engine while it works. Its results sometimes never end then, about once in 15 times.
struct GiveUpTests {
    @Test func whoeverIsCancelledDoesNotWaitForWhatNeverEnds() async {
        let (forever, end) = AsyncStream.makeStream(of: Void.self)
        let work = Task<Void, any Error> { for await _ in forever {} }
        let waiting = Task { try await work.valueUnlessCancelled }
        try? await Task.sleep(for: .milliseconds(20))
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
        #expect(!work.isCancelled)  // Only the waiting ends.
        end.finish()
    }

    @Test func whoeverIsNotCancelledWaitsForTheEnd() async throws {
        struct Failed: Error {}
        let isDone = Mutex(false)
        try await Task { try await Task.sleep(for: .milliseconds(50)); isDone.withLock { $0 = true } }.valueUnlessCancelled
        #expect(isDone.withLock { $0 })
        await #expect(throws: Failed.self) { try await Task<Void, any Error> { throw Failed() }.valueUnlessCancelled }
    }

    /// With Apple's own engine: GIVE_UP_ROUNDS=300 swift test --filter GiveUpTests
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GIVE_UP_ROUNDS"] != nil)) func applesEngineIsGivenUpEveryTime() async throws {
        let rounds = ProcessInfo.processInfo.environment["GIVE_UP_ROUNDS"].flatMap(Int.init) ?? 0
        var stuck = 0
        for round in 0..<rounds {
            let isDone = Mutex(false)
            let work = Task {
                _ = try? await AutomaticTranscriber.recognize([], as: round.isMultiple(of: 2) ? .english : .hebrew)
                isDone.withLock { $0 = true }
            }
            try await Task.sleep(for: .milliseconds(.random(in: 0...110)))
            work.cancel()
            let end = ContinuousClock.now + .seconds(6)
            while !isDone.withLock({ $0 }), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(2)) }
            if !isDone.withLock({ $0 }) { stuck += 1 }
        }
        #expect(stuck == 0, "\(stuck) of \(rounds) never ended")
    }
}
