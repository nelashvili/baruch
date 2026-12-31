import Foundation

/// Decides when to offer notes for a call that begins, from who uses the microphone and plays sound. It asks nobody itself.
struct MeetingOffer {
    /// How long a call must have the microphone before it counts, and how long it must be gone from an app to be over.
    static let start = Duration.seconds(5), end = Duration.seconds(10)

    enum Step: Equatable { case offer(String), withdraw }

    private struct Call {
        let began: ContinuousClock.Instant
        /// Offered, or never to be.
        var isSettled = false
        var quietSince: ContinuousClock.Instant?
    }
    /// By the app they are in.
    private var calls: [String: Call] = [:]
    /// The app of the offer that is out.
    private var offered: String?
    /// What goes on at the first look didn't begin now.
    private var isFirstLook = true

    /// How soon to look again. Nil while no call is known.
    var pause: Duration? { calls.isEmpty ? nil : calls.values.contains { !$0.isSettled } ? .seconds(2) : .seconds(5) }

    /// The browsers of which it matters now whether a window looks like a meeting.
    func browsersToCheck(_ uses: [String: MeetingAppFinder.Use]) -> Set<String> {
        Set(uses.filter { id, use in
            guard MeetingAppFinder.isBrowser(id) else { return false }
            return use.microphone ? calls[id]?.isSettled != true : use.sound && (isFirstLook || calls[id] != nil)
        }.keys)
    }

    /// While Baruch has a call of its own, or may not offer anything. What goes on when that is over isn't offered either.
    mutating func hold() -> Step? {
        calls = calls.mapValues { Call(began: $0.began, isSettled: true) }
        isFirstLook = true
        defer { offered = nil }
        return offered == nil ? nil : .withdraw
    }

    /// `meetings` are the browsers with a window that looks like a meeting.
    mutating func update(_ uses: [String: MeetingAppFinder.Use], meetings: Set<String>, now: ContinuousClock.Instant) -> Step? {
        var step: Step?, going: Set<String> = []
        for (id, use) in uses where MeetingAppFinder.isUsedForCalls(id) {
            let looksLikeCall = !MeetingAppFinder.isBrowser(id) || meetings.contains(id)
            // Whoever is muted may have no microphone, but still hears the others. A browser can play anything.
            let goesOn = use.microphone || use.sound && looksLikeCall
            if goesOn { going.insert(id) }
            if calls[id]?.isSettled == true {
                if goesOn { calls[id]?.quietSince = nil }
            } else if isFirstLook {
                if goesOn { calls[id] = Call(began: now, isSettled: true) }
            } else if use.microphone, looksLikeCall, use.sound || !MeetingAppFinder.hasVoiceMessages(id) {
                let began = calls[id]?.began ?? now
                calls[id] = Call(began: began, isSettled: now - began >= Self.start)
                if calls[id]?.isSettled == true { (offered, step) = (id, .offer(id)) }
            } else {
                calls[id] = nil
            }
        }
        for (id, call) in calls where !going.contains(id) {
            let since = call.quietSince ?? now
            calls[id]?.quietSince = since
            guard !call.isSettled || now - since >= Self.end else { continue }
            calls[id] = nil
            if offered == id { (offered, step) = (nil, .withdraw) }
        }
        isFirstLook = false
        return step
    }
}

/// What the notification says.
package struct MeetingOfferText: Equatable {
    package let title, body: String

    /// `agentsReadPrivate` as in `AgentConnections`: then a private call isn't sure to stay on this Mac.
    package init(app: String, isPrivate: Bool, agentsReadPrivate: Bool) {
        title = isPrivate ? String(localized: "Take private notes?") : String(localized: "Take notes?")
        let click = String(localized: "Click, and \(productName) listens to this call in \(app).")
        body = !isPrivate ? click : (agentsReadPrivate ? String(localized: "Private, but AI agents you connected can read it.") : String(localized: "Private: nothing said leaves this Mac.")) + " " + click
    }
}
