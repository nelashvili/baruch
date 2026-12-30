import BaruchBlood

/// `NotesFlow` for a whole call, in Blood, and in Swift when the core fails.
///
/// The state is saved after every event, in memory only. When the core traps, a new one goes on from there and gets the same event again, which it
/// has never seen: nothing that was asked for, shown or taken is lost, and nothing happens twice. If that fails too, Swift goes on from the same place for
/// the rest of the call.
@MainActor
final class KeptNotesFlow {
    /// Makes the core from its settings, or from what was saved. Tests have one that fails.
    typealias Make = (_ settings: [UInt8], _ saved: [UInt8]?) throws -> BloodFlow
    static let core: Make = { settings, saved in try saved.map { try BloodFlow(.notes, saved: $0) } ?? BloodFlow(.notes, settings: settings) }

    private let settings: NotesFlow.Settings, make: Make
    private var blood: BloodFlow?
    private var swift: NotesFlow?
    private(set) var saved: [UInt8]?
    private(set) var wakeAt: Int?
    private(set) var hints = NotesFlow.Hints.none
    /// Not even Swift could go on from what was saved, so this no longer knows what was said before.
    private(set) var hasLostLines = false
    /// For tests: Swift had to go on.
    var isInSwift: Bool { swift != nil }

    init(_ settings: NotesFlow.Settings, make: @escaping Make = core) { (self.settings, self.make) = (settings, make) }

    func step(_ event: NotesFlow.Event, at now: NotesFlow.Moment) -> [NotesFlow.Action] {
        let came = (swift == nil ? inBlood(event, now) ?? inBlood(event, now) : nil) ?? inSwift(event, now)
        (wakeAt, hints) = (came.wakeAt, came.hints)
        return came.actions
    }

    private func inBlood(_ event: NotesFlow.Event, _ now: NotesFlow.Moment) -> NotesFlow.Came? {
        CoreFunction.keeping("notes and answers") {
            let core = try blood ?? make(Packer.bytes(of: settings), saved)
            blood = core
            let came = try Unpacker.read(try core.step(Packer.bytes(of: NotesFlowTold(event, at: now)))) { try NotesFlow.Came(from: &$0) }
            saved = try core.saved()
            return came
        } onFailure: { blood = nil }
    }

    private func inSwift(_ event: NotesFlow.Event, _ now: NotesFlow.Moment) -> NotesFlow.Came {
        let known = swift.take() ?? saved.flatMap { try? Unpacker.read($0) { try NotesFlow(from: &$0) } }
        if known == nil, saved != nil { hasLostLines = true }
        var flow = known ?? NotesFlow(settings)
        let actions = flow.step(event, at: now)
        (swift, blood, saved) = (flow, nil, nil)
        return .init(actions: actions, wakeAt: flow.wakeAt, hints: flow.hints)
    }
}
