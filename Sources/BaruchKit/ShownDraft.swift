import BaruchBlood
import BaruchCore
import Foundation
import Synchronization

/// Hebrew that is still being spoken, for the transcript tab to show until its line is there.
///
/// **It must never become part of the call.** It is no `Line` and `CallSession.lines` never has it, so it can't reach the notes,
/// answers, lookups, translations, names, saved calls or logs, which all know only lines. Only `AppModel.liveCall` reads it.
struct ShownDraft: Equatable {
    let draft: LiveDraft
    /// Its line will have about this time.
    let began: Date
}

/// The newest draft of one side, on its way from the engine's thread to the screen.
final class DraftSlot: Sendable {
    private let newest = Mutex<ShownDraft?>(nil)
    var value: ShownDraft? { newest.withLock { $0 } }

    /// Whether the screen should look now. Not when a line comes next: that looks too, so both change at once and nothing jumps.
    func take(_ change: DraftChange) -> Bool {
        newest.withLock { $0 = change.draft.map { ShownDraft(draft: $0, began: change.began ?? Date()) } }
        return !change.isLineNext
    }
}
