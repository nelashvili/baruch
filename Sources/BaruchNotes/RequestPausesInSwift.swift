import Foundation

/// How `RequestPauses` counted before it moved to Blood (pauses.blood). It goes on from the same state when the core fails, and stays for one
/// release.
extension RequestPauses {
    static let failuresInARow = 3
    static let waits: [TimeInterval] = [30, 60, 120, 300]
    /// For a limit that didn't say when it resets.
    static let limitWaits: [TimeInterval] = [60, 300, 900, 1800]

    private static func until(after error: ClaudeError, wait: Int, now: Date) -> Date {
        guard case .usageLimit(let reset, _) = error else { return now + waits[min(wait, waits.count - 1)] }
        if let reset, reset > now { return reset + 5 }  // The clocks may differ a little.
        return now + limitWaits[min(wait, limitWaits.count - 1)]
    }

    private func holdsUp(_ outage: Outage, _ key: Key) -> Bool {
        if case .usageLimit(_, let limit) = outage.pause.error {
            guard let limit, limit.kind == .model else { return true }
            return key.model == outage.key.model || limit.model.map { key.model.localizedCaseInsensitiveContains($0) } ?? false
        }
        if key == outage.key { return true }
        if outage.isOfOneModel { return false }
        // Another model that has worked meanwhile shows that it isn't the connection.
        return !outage.key.usesTools && lastWorked[key].map { $0 < outage.since } ?? true
    }

    func isPausedInSwift(_ key: Key, now: Date) -> Bool {
        outages.contains { holdsUp($0, key) && $0.waits(key, now: now) }
    }

    /// Nil if it must wait. `end` has to follow.
    mutating func beginInSwift(_ key: Key, job: RequestJob, isByHand: Bool, now: Date) -> Ticket? {
        if [.answer, .notes, .hints].contains(job) { main = key }
        if isByHand { return Ticket(key: key, job: job, began: now, tries: []) }
        guard !isPausedInSwift(key, now: now) else { return nil }
        var tries: [Key] = []
        for index in outages.indices where holdsUp(outages[index], key) {
            outages[index].trying.insert(key)
            tries.append(outages[index].key)
        }
        return Ticket(key: key, job: job, began: now, tries: tries)
    }

    mutating func endInSwift(_ ticket: Ticket, _ outcome: Outcome, now: Date) {
        let key = ticket.key
        let tried = outages.indices.filter { ticket.tries.contains(outages[$0].key) }
        for index in tried { outages[index].trying.remove(key) }
        switch outcome {
        case .unknown: return
        case .worked:
            failures[key] = nil
            // One that was already on its way when the limit was reached says nothing about it.
            outages = outages.filter { outage in
                outage.pause.isLimit ? !holdsUp(outage, key) || ticket.began < outage.since : outage.key != key
            }
            lastWorked[key] = now
        case .failed(let error):
            if case .usageLimit = error {
                failures[key] = nil
                if let index = outages.firstIndex(where: { $0.pause.isLimit && $0.key == key }) ?? tried.first(where: { outages[$0].pause.isLimit }) {
                    // Those that were on their way with the first one make it no worse.
                    if tried.contains(index) { outages[index].goOn(error, now: now) }
                } else {
                    outages.append(Outage(key: key, since: now, pause: .init(error: error, until: Self.until(after: error, wait: 0, now: now), job: ticket.job)))
                }
                return
            }
            guard tried.isEmpty else {
                for index in tried {
                    if outages[index].pause.isLimit { outages[index].pause.until = now + Self.waits[0]; continue }
                    if key != outages[index].key { outages[index].alsoFailed.insert(key) }
                    // Two that fail at the same time make it no longer.
                    if now >= outages[index].pause.until { outages[index].goOn(error, now: now) }
                }
                return
            }
            guard !outages.contains(where: { holdsUp($0, key) }) else { return }
            let count = (failures[key]?.count ?? 0) + 1, since = failures[key]?.since ?? ticket.began
            failures[key] = (count, since)
            guard count >= Self.failuresInARow else { return }
            failures[key] = nil
            outages.append(Outage(key: key, since: since, pause: .init(error: error, until: Self.until(after: error, wait: 0, now: now), job: ticket.job)))
        }
    }

    /// The one to tell the user about: what holds up the most.
    var pauseInSwift: AssistantPause? {
        let all = outages.map { outage in
            var pause = outage.pause
            // The small model chooses what to look up. It also translates, but macOS takes that over.
            pause.isOnlyLookups = !pause.isLimit && !holdsUp(outage, main)
            return pause
        }
        return all.first { $0.isLimit && $0.limit?.kind != .model } ?? all.first { !$0.isLimit && !$0.isOnlyLookups } ?? all.first { $0.isLimit } ?? all.first
    }
}

extension RequestPauses.Outage {
    fileprivate typealias Key = RequestPauses.Key

    fileprivate func waits(_ key: Key, now: Date) -> Bool {
        if pause.isLimit { return !trying.isEmpty || now < pause.until }
        return trying.contains(key) || now < (key == self.key || alsoFailed.contains(key) ? pause.until : firstTry)
    }

    /// Another may well work, so only this one waits.
    fileprivate var isOfOneModel: Bool {
        guard case .failed(_, let reason) = pause.error else { return false }
        return [.overloaded, .noModel, .requestRefused, .tooLong].contains(reason)
    }

    fileprivate mutating func goOn(_ error: ClaudeError, now: Date) {
        wait += 1
        pause.error = error
        pause.until = RequestPauses.until(after: error, wait: wait, now: now)
    }
}

extension RequestPauses {
    /// What this error says about the AI. Nil for nothing.
    static func works(after error: ClaudeError, within seconds: Double) -> Bool? {
        if error == .wrongFormat { return true }  // It answered.
        // A line to translate gets five seconds, which says little about the others.
        if error == .timedOut, seconds < 10 { return nil }
        return false
    }
}
