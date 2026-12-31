import Foundation
import Testing
@testable import BaruchKit

struct MeetingOfferTests {
    private typealias Use = MeetingAppFinder.Use
    private static let zoom = "us.zoom.xos", chrome = "com.google.Chrome", slack = "com.tinyspeck.slack"
    private static let onCall = Use(microphone: true, sound: true), muted = Use(sound: true)

    /// Looks every second, on a clock of its own.
    private struct Run {
        var offer = MeetingOffer()
        var now = ContinuousClock.now

        /// The steps in that time.
        mutating func pass(_ seconds: Int, _ uses: [String: MeetingAppFinder.Use] = [:], meetings: Set<String> = []) -> [MeetingOffer.Step] {
            (0..<seconds).compactMap { _ in
                now += .seconds(1)
                return offer.update(uses, meetings: meetings, now: now)
            }
        }
    }
    /// One that found nothing going on so far.
    private func begin() -> Run {
        var run = Run()
        _ = run.pass(1)
        return run
    }

    @Test func offersOncePerCall() {
        var run = begin()
        #expect(run.pass(5, [Self.zoom: Self.onCall]) == [])
        #expect(run.pass(3_600, [Self.zoom: Self.onCall]) == [.offer(Self.zoom)])
        #expect(run.pass(9) == [])
        #expect(run.pass(30) == [.withdraw])
        #expect(run.pass(10, [Self.zoom: Self.onCall]) == [.offer(Self.zoom)])
    }

    @Test func shortUseIsNoCall() {
        var run = begin()
        for _ in 0..<5 { #expect(run.pass(4, [Self.zoom: Self.onCall]) + run.pass(1) == []) }
        #expect(run.offer.pause == nil)
    }

    @Test func aMuteOrADropBringsNoSecondOffer() {
        var run = begin()
        #expect(run.pass(10, [Self.zoom: Self.onCall]) == [.offer(Self.zoom)])
        #expect(run.pass(600, [Self.zoom: Self.muted]) == [])
        #expect(run.pass(60, [Self.zoom: Self.onCall]) == [])
        for _ in 0..<5 { #expect(run.pass(8) + run.pass(8, [Self.zoom: Self.onCall]) == []) }
    }

    @Test func nothingWhileBaruchListensOrForThatCallAfterwards() {
        var run = begin()
        #expect(run.pass(10, [Self.zoom: Self.onCall]) == [.offer(Self.zoom)])
        #expect(run.offer.hold() == .withdraw)
        #expect(run.offer.hold() == nil)
        run.now += .seconds(1_800)
        #expect(run.pass(60, [Self.zoom: Self.onCall]) == [])
        #expect(run.pass(20) == [])
        #expect(run.pass(10, [Self.zoom: Self.onCall]) == [.offer(Self.zoom)])
    }

    /// As when the setting was off, or Baruch was started during a call.
    @Test func aCallThatWasGoingOnAlreadyIsNotOffered() {
        for use in [Self.onCall, Self.muted] {
            var run = Run()
            #expect(run.pass(5, [Self.zoom: use]) + run.pass(60, [Self.zoom: Self.onCall]) == [])
        }
    }

    @Test func browsersNeedAMeeting() {
        var run = begin()
        let use = [Self.chrome: Self.onCall]
        #expect(run.offer.browsersToCheck(use) == [Self.chrome])
        #expect(run.pass(60, use) == [])
        #expect(run.pass(10, use, meetings: [Self.chrome]) == [.offer(Self.chrome)])
        // Another tab in front, and the title needn't be read again.
        #expect(run.offer.browsersToCheck(use) == [])
        #expect(run.pass(60, use) == [])
        // Music in another tab doesn't keep a call going.
        #expect(run.offer.browsersToCheck([Self.chrome: Self.muted]) == [Self.chrome])
        #expect(run.pass(15, [Self.chrome: Self.muted]) == [.withdraw])
        #expect(run.offer.browsersToCheck([Self.chrome: Self.muted, Self.zoom: Self.onCall]) == [])
    }

    @Test func dictationAndVoiceMessagesAreNoCalls() {
        var run = begin()
        #expect(run.pass(60, ["com.dictation.app": Self.onCall, Self.slack: Use(microphone: true)]) == [])
        #expect(run.pass(10, [Self.slack: Self.onCall]) == [.offer(Self.slack)])
        #expect(run.pass(10, [Self.slack: Self.muted, Self.zoom: Use(microphone: true)]) == [.offer(Self.zoom)])
        // The offer that is out is the other one.
        #expect(run.pass(20, [Self.zoom: Self.onCall]) == [])
    }

    @Test func promisesOnlyWhatHolds() {
        #expect(!MeetingOfferText(app: "Zoom", isPrivate: false, agentsReadPrivate: false).body.contains("rivate"))
        #expect(MeetingOfferText(app: "Zoom", isPrivate: true, agentsReadPrivate: false).body.contains("nothing said leaves"))
        #expect(!MeetingOfferText(app: "Zoom", isPrivate: true, agentsReadPrivate: true).body.contains("nothing said leaves"))
    }
}
