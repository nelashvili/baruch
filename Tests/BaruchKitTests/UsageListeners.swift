import Foundation
@testable import BaruchKit

/// For tests that wait while they listen to what is told. Several run at once, and one that replaced `Usage.report` would take
/// what is meant for another, or put back one that is gone. Those that don't wait may replace it.
@MainActor enum UsageListeners {
    private static var all: [UUID: (UsageEvent) -> Void] = [:]
    private static var isThere = false

    static func add(_ listener: @escaping (UsageEvent) -> Void) -> UUID {
        if !isThere {
            isThere = true
            let before = Usage.report
            Usage.report = { event in
                before(event)
                for listener in all.values { listener(event) }
            }
        }
        let id = UUID()
        all[id] = listener
        return id
    }

    static func remove(_ id: UUID) { all[id] = nil }
}
