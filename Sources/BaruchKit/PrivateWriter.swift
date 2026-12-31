import BaruchCore
import BaruchNotes
import Foundation
import Observation

/// Has a model on this Mac write the notes of private calls: one at a time, and never while a call goes on, which needs the Mac for itself.
///
/// A call without notes waits here for as long as it takes, also until the next start. Each is tried once while Baruch runs, and after a
/// failure only when the user asks. Other copies of Baruch with the same calls are kept out of the way with locks: while one has a call or
/// writes notes, this one waits.
@MainActor @Observable
final class PrivateWriter {
    private weak var library: CallLibrary?
    /// The model to use, or nil while there is none.
    @ObservationIgnored var findModel: @MainActor () -> (any LocalModel)? = { nil }
    /// The one whose notes are being written.
    private(set) var current: SavedCall.ID?
    @ObservationIgnored private var run: Task<Void, Never>?
    /// The user wants these now.
    @ObservationIgnored private var asked: [SavedCall.ID] = []
    @ObservationIgnored private var tried: Set<SavedCall.ID> = []
    /// How often each failed, with the runs of Baruch before this one.
    @ObservationIgnored private var failed: [SavedCall.ID: Int] = [:]
    /// The finished parts of the calls whose notes were interrupted.
    @ObservationIgnored private var parts: [SavedCall.ID: KeptParts] = [:]
    /// After so many runs of Baruch in which they failed, only the user tries them again.
    static let mostFailures = 2
    /// Nil if no other copy can have these calls.
    @ObservationIgnored private lazy var others = library?.sharedFolder.map(OtherCopies.init)
    /// For as long as a call goes on here.
    @ObservationIgnored private var callLock: FileLock?
    /// While notes are written here, until the memory of the model is free.
    @ObservationIgnored private var notesLock: FileLock?
    /// Looks again when another copy may be done.
    @ObservationIgnored private var lookingAgain: Task<Void, Never>?
    /// How often it looks. Shorter in tests.
    @ObservationIgnored var patience = Duration.seconds(5)
    /// Another copy has a call or writes notes, so these wait.
    private(set) var waitsForAnother = false
    /// Puts back what was saved in case this try never ends.
    @ObservationIgnored private var unmark: (@MainActor () -> Void)?
    /// Baruch quits.
    @ObservationIgnored private var isOver = false

    /// A call is going on.
    var isHeld = false {
        didSet {
            guard isHeld != oldValue else { return }
            callLock = isHeld ? others?.beginCall() : nil
            if isHeld { run?.cancel() } else { go() }
        }
    }

    init(_ library: CallLibrary) { self.library = library }

    /// Whether this call's notes are still to come by themselves.
    func isWaiting(_ call: SavedCall) -> Bool {
        needsNotes(call) && library?.failures[call.id] == nil && current != call.id && !hasGivenUp(call)
    }
    private func needsNotes(_ call: SavedCall) -> Bool { call.isPrivate == true && call.final == nil && !call.transcript.isEmpty }

    /// They failed in earlier runs of Baruch too.
    func hasGivenUp(_ call: SavedCall) -> Bool { (call.privateFailures ?? 0) >= Self.mostFailures && !asked.contains(call.id) }

    /// Also after a failure.
    func retry(_ id: SavedCall.ID) {
        guard let library, library.call(id).map(needsNotes) == true, current != id else { return }
        library.forgetFailure(of: id)
        if !asked.contains(id) { asked.append(id) }
        go()
    }

    func forget(_ id: SavedCall.ID) {
        asked.removeAll { $0 == id }
        if current == id { run?.cancel() }
        (parts[id], failed[id]) = (nil, nil)
    }

    /// Begins with the next one, if there is one and it can. To be called when anything of that changes.
    func go() {
        guard run == nil, !isHeld, !isOver, let library, let next = next(in: library), let model = findModel() else { return waitsForAnother = false }
        notesLock = others?.beginNotes()
        guard others == nil || notesLock != nil else { return lookAgain() }
        waitsForAnother = false
        // Another copy may have finished the call since this one read it, or written its notes.
        guard library.current(next) != nil else {
            if library.call(next) != nil {
                tried.insert(next)
                asked.removeAll { $0 == next }
                library.couldntRead(next)
            }
            notesLock = nil
            return go()
        }
        guard self.next(in: library) == next else {
            notesLock = nil
            return go()
        }
        let isRetry = asked.contains(next)
        asked.removeAll { $0 == next }
        tried.insert(next)
        current = next
        let saved = library.call(next)?.privateFailures, before = failed[next] ?? saved ?? 0, kept = parts[next] ?? KeptParts()
        parts[next] = kept
        if failed[next] == nil {  // Once for each run of Baruch. It counts from the start, because a Mac that runs out of memory may end Baruch.
            library.setPrivateFailures(of: next, to: before + 1)
            unmark = { [weak library] in library?.setPrivateFailures(of: next, to: saved) }
        }
        run = Task {
            let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Writing the notes of a private call")
            defer { ProcessInfo.processInfo.endActivity(awake) }
            let watch = watchOthers()
            let isDone = await library.writePrivately(next, using: kept.using(model), isRetry: isRetry, attempt: 2 * before)
            await model.end()
            watch?.cancel()
            if isDone {
                parts[next] = nil
                if library.failures[next] != nil { failed[next] = before + 1 }
            } else {  // Goes on after the call that is going on.
                unmark?()
                tried.remove(next)
                if isRetry, library.call(next) != nil { asked.insert(next, at: 0) }
            }
            (run, current, unmark, notesLock) = (nil, nil, nil, nil)
            go()
        }
    }

    /// A call in another copy needs the Mac for itself too.
    private func watchOthers() -> Task<Void, Never>? {
        guard let others else { return nil }
        return Task {
            while (try? await Task.sleep(for: .milliseconds(200))) != nil {
                if others.hasCall { return run?.cancel() ?? () }
            }
        }
    }

    private func lookAgain() {
        waitsForAnother = true
        guard lookingAgain == nil else { return }
        lookingAgain = Task { [weak self, patience] in
            try? await Task.sleep(for: patience)
            self?.lookingAgain = nil
            self?.go()
        }
    }

    private func next(in library: CallLibrary) -> SavedCall.ID? {
        asked.removeAll { library.call($0).map(needsNotes) != true }
        return asked.first { !library.writing.contains($0) } ?? library.calls.first { needsNotes($0) && !tried.contains($0.id) && !hasGivenUp($0) && library.failures[$0.id] == nil && !library.writing.contains($0.id) }?.id
    }

    /// The model was changed or deleted: whatever it is writing begins again with the next one.
    func modelChanged() {
        if run == nil { go() } else { run?.cancel() }
    }

    /// Returns once the model is gone and its memory with it, for a call that is about to start. Throws if that is given up meanwhile.
    func makeRoom() async throws {
        isHeld = true
        let deadline = ContinuousClock.now + .seconds(12)
        while run != nil || others?.writesNotes == true, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    }

    /// Baruch quits. What isn't written is, the next time.
    func stop() {
        isOver = true
        run?.cancel()
        unmark?()  // There is no time to wait until it has ended.
    }
}
