import BaruchNotes
#if os(macOS)
import BaruchUI
#endif
import Foundation
import Observation

/// Every saved call, plus the writing of final notes. Calls stay until the user deletes the call.
@MainActor @Observable
final class CallLibrary {
    /// Newest first.
    private(set) var calls: [SavedCall] = []
    /// Calls whose final notes are being written now.
    private(set) var writing: Set<SavedCall.ID> = []
    /// Why the last attempt at final notes failed.
    private(set) var failures: [SavedCall.ID: ClaudeError] = [:]
    /// Saving or reading went wrong. Cleared by the next save that works, once every call is saved.
    private(set) var problem: String?

    /// Nil keeps calls in memory only, which is what test runs of the app do.
    @ObservationIgnored private let store: (any CallStore)?
    /// The final notes on their way, to stop them when their call is deleted.
    @ObservationIgnored private var runs: [SavedCall.ID: Task<CallSummary, any Error>] = [:]
    @ObservationIgnored private let findAssistant: @Sendable () async throws -> any Assistant
    /// Writes the notes of private calls.
    #if os(macOS)
    @ObservationIgnored private(set) lazy var privateNotes = PrivateWriter(self)
    #endif

    /// The AI that is picked, and the only way to it. Whoever asks says whether it is for a private call, which never gets one.
    func assistant(isPrivate: Bool) async throws -> any Assistant {
        guard !isPrivate else { throw AssistantGate.closed }
        return try await findAssistant()
    }

    init(store: (any CallStore)?, findAssistant: @escaping @Sendable () async throws -> any Assistant) {
        (self.store, self.findAssistant) = (store, findAssistant)
    }

    func call(_ id: SavedCall.ID?) -> SavedCall? { calls.first { $0.id == id } }

    /// The call as it is saved now. Another copy of Baruch with the same calls may have gone on with it or made it private, and an older version
    /// must never go over that. An earlier Baruch doesn't look before it saves, so the saved one can also be the older, and then this one is
    /// saved again. What couldn't be saved is newer here. Nil for a private one that can't be read or was deleted there.
    @discardableResult
    func current(_ id: SavedCall.ID) -> SavedCall? {
        guard let call = call(id), let store, !unsaved.contains(id) else { return call(id) }
        let saved: SavedCall?
        do { saved = try store.read(id) } catch { return call.isPrivate == true ? nil : call }
        guard var saved else {
            guard call.isPrivate == true else { return call }
            isGone(id)
            return nil
        }
        // Only the copy that has the call sets its duration, and it grows with all that is said. The number of lines doesn't: echoes are taken out.
        // One that was made private there is taken in any case, without what an AI wrote about it.
        var isBehind = false
        if saved.isPrivate != true || call.isPrivate == true {
            if saved.duration < call.duration { (saved, isBehind) = (call, true) }
            if saved.duration == call.duration, saved.final == nil, let final = call.final {  // The same call, from before its notes were there.
                if saved.title == saved.firstTitle { saved.title = call.title }
                (saved.final, isBehind) = (final, true)
            }
            if call.isPrivate == true, saved.isPrivate != true {  // There is no way back, so an earlier Baruch saved it again. Its open file goes.
                (saved.isPrivate, isBehind) = (true, true)
            }
        }
        if let index = calls.firstIndex(where: { $0.id == id }) { calls[index] = saved }
        if isBehind { write(saved) }
        return saved
    }

    /// Where other copies of Baruch find the same calls, if any can.
    var sharedFolder: URL? { store?.sharedFolder }

    // MARK: Saving

    /// Reads the saved calls, away from the main thread.
    func load() async {
        guard let store else { return }
        let loaded = await store.load()
        let known = Set(calls.map(\.id))  // A call may have begun in the meantime.
        calls = (calls + loaded.calls.filter { !known.contains($0.id) }).sorted { $0.began > $1.began }
        if let unreadable = loaded.problem {
            problem = unreadable
            Usage.problem(.saving, .callsNotRead)
        }
        #if os(macOS)
        privateNotes.go()
        #endif
    }

    /// Adds the call or replaces its earlier version, and writes it before returning, so it also works while quitting.
    func save(_ call: SavedCall) {
        var call = call
        let was = self.call(call.id)
        if was?.isPrivate == true { call.isPrivate = true }  // There is no way back.
        if was != nil, was?.isPrivate != true, call.isPrivate == true {  // Made private while an AI was writing its notes.
            runs[call.id]?.cancel()
            failures[call.id] = nil
        }
        if let index = calls.firstIndex(where: { $0.id == call.id }) {
            calls[index] = call
        } else {
            calls.insert(call, at: calls.firstIndex { $0.began <= call.began } ?? calls.endIndex)
        }
        write(call)
    }

    /// Calls whose last write failed. What is in `calls` is newer than their files, or all there is of them.
    private(set) var unsaved: Set<SavedCall.ID> = []
    /// Between tries to write them. A call that goes on is also tried each time it is saved. Shorter in tests.
    @ObservationIgnored var retryInterval = Duration.seconds(30)
    @ObservationIgnored private var retry: Task<Void, Never>?

    var hasUnsaved: Bool { !unsaved.isEmpty }
    func isUnsaved(_ id: SavedCall.ID) -> Bool { unsaved.contains(id) }

    /// Writes the call as it is now, if its last write failed. Without an id all of them.
    func saveAgain(_ id: SavedCall.ID? = nil) {
        for call in calls where unsaved.contains(call.id) && (id == nil || id == call.id) { write(call) }
    }

    private func write(_ call: SavedCall) {
        guard let store else { return }
        do {
            try store.save(call)
            isSettled(call.id)
            if unsaved.isEmpty { problem = nil }
        } catch {
            // Told once until it is saved, not at every try.
            if unsaved.insert(call.id).inserted { Usage.problem(.saving, .callNotSaved) }
            problem = String(localized: "This call couldn't be saved: \(error.localizedDescription)")
            saveAgainLater()
        }
    }

    /// It is written, or deleted.
    private func isSettled(_ id: SavedCall.ID) {
        guard unsaved.remove(id) != nil, unsaved.isEmpty else { return }
        problem = nil
        retry?.cancel()
        retry = nil
    }

    /// Unless that is on its way already.
    private func saveAgainLater() {
        guard retry == nil else { return }
        retry = Task { [weak self, retryInterval] in
            do { try await Task.sleep(for: retryInterval) } catch { return }
            self?.retry = nil
            self?.saveAgain()
        }
    }

    /// One that fails doesn't keep the others. Which are still there, and why the first of them is.
    @discardableResult
    func delete(_ ids: Set<SavedCall.ID>) -> (kept: Set<SavedCall.ID>, why: String?) {
        var kept: Set<SavedCall.ID> = [], why: String?
        for id in ids {
            do { try store?.delete(id, isPrivate: call(id)?.isPrivate == true) } catch {
                Usage.problem(.saving, .callNotDeleted)
                kept.insert(id)
                why = why ?? error.localizedDescription
                continue
            }
            isGone(id)
        }
        return (kept, why)
    }

    private func isGone(_ id: SavedCall.ID) {
        calls.removeAll { $0.id == id }
        isSettled(id)
        failures[id] = nil
        runs[id]?.cancel()
        #if os(macOS)
        privateNotes.forget(id)
        #endif
    }

    func rename(_ id: SavedCall.ID, to title: String) {
        guard var call = current(id), call.title != title else { return }
        call.title = title
        save(call)
    }

    /// Everyone shown by that name in the call, in its transcript and its notes. False when nobody is.
    @discardableResult
    func renameSpeaker(_ id: SavedCall.ID, _ was: String, to name: String) -> Bool {
        guard var call = current(id) else { return false }
        let renamings = Renaming.inText(was, to: name, of: call.transcript.compactMap(\.name))
        guard call.rename(was, to: name) else { return false }
        renamedMeanwhile[id]? += renamings
        save(call)
        return true
    }
    /// For the calls whose final notes are being written, from names that may have changed since.
    @ObservationIgnored private var renamedMeanwhile: [SavedCall.ID: [Renaming]] = [:]

    // MARK: Final notes

    /// Writes the final notes for a call that has none: right after it ends, after a failure, or days later.
    /// `live` is the call's own `CallNotes` when it just ended. A private call goes to `privateNotes` instead, whoever asks.
    @discardableResult
    func writeNotes(for id: SavedCall.ID, using live: CallNotes? = nil, after prepare: () async -> Void = {}) async -> CallSummary? {
        if live == nil { current(id) }  // Another copy of Baruch may have gone on with it, or made it private.
        guard call(id)?.final == nil, !writing.contains(id) else { return nil }
        guard call(id)?.isPrivate != true else {
            live?.cancel()
            #if os(macOS)
            privateNotes.retry(id)
            #else
            failures[id] = .failed(String(localized: "This call is private, so no AI may write its notes."), .noModel)
            #endif
            return nil
        }
        writing.insert(id)
        failures[id] = nil
        defer {
            writing.remove(id)
            #if os(macOS)
            if self.call(id)?.isPrivate == true { privateNotes.go() }  // It became so meanwhile.
            #endif
        }
        await prepare()
        let start = ContinuousClock.now, provider = Usage.provider  // The user may pick another meanwhile.
        guard let call = call(id) else { return nil }
        do {
            let notes: CallNotes
            if let live, live.covers(call.transcript.map(\.id)) { notes = live } else {
                live?.cancel()  // It lacks a line, and the saved call has all of them.
                var configuration = call.notesConfiguration
                configuration.answersAutomatically = false  // The questions in it were asked long ago.
                notes = CallNotes(assistant: try await assistant(isPrivate: call.isPrivate == true), configuration: configuration)
                call.linesForNotes.forEach { notes.add($0) }
            }
            return try await keep(id, isPrivate: false, since: start, by: provider, isRetry: live == nil) { try await notes.finish() }
        } catch {
            if self.call(id)?.isPrivate != true { failed(id, error) }
            return nil
        }
    }

    #if os(macOS)
    /// Writes them with a model on this Mac. For `PrivateWriter`, which does one at a time. False if it was cancelled.
    func writePrivately(_ id: SavedCall.ID, using model: any LocalModel, isRetry: Bool, attempt: Int) async -> Bool {
        guard let call = call(id), call.isPrivate == true, call.final == nil, !writing.contains(id) else { return true }
        writing.insert(id)
        failures[id] = nil
        defer { writing.remove(id) }
        let notes = PrivateNotes(call.notesConfiguration, lines: call.linesForNotes)
        do { _ = try await keep(id, isPrivate: true, isByApple: model.isApples, since: .now, by: AssistantProvider.private.usage, isRetry: isRetry) { try await notes.write(using: model, attempt: attempt) } } catch {
            if Task.isCancelled || error is CancellationError { return false }
            failed(id, error)
        }
        return true
    }

    /// How often they failed so far, or nil for never. For `PrivateWriter`.
    func setPrivateFailures(of id: SavedCall.ID, to count: Int?) {
        guard var call = current(id), call.isPrivate == true, call.final == nil, call.privateFailures != count else { return }
        call.privateFailures = count
        save(call)
    }
    #endif

    func couldntRead(_ id: SavedCall.ID) { failures[id] = .failed(String(localized: "This saved call couldn't be read. Nothing was deleted.")) }
    func forgetFailure(of id: SavedCall.ID) { failures[id] = nil }
    private func failed(_ id: SavedCall.ID, _ error: any Error) {
        guard call(id) != nil else { return }
        failures[id] = error as? ClaudeError ?? .failed(error.localizedDescription)
        Usage.problem(.notes, error, goesOn: false)
    }

    /// Waits for the final notes and puts them in the call.
    private func keep(_ id: SavedCall.ID, isPrivate: Bool, isByApple: Bool = false, since start: ContinuousClock.Instant, by provider: UsageValue?, isRetry: Bool, _ write: @escaping @MainActor () async throws -> CallSummary) async throws -> CallSummary? {
        guard self.call(id) != nil else { return nil }
        let run = Task { try await write() }
        (runs[id], renamedMeanwhile[id]) = (run, [])
        defer { (runs[id], renamedMeanwhile[id]) = (nil, nil) }
        let summary = try await withTaskCancellationHandler { try await run.value } onCancel: { run.cancel() }
        // It may have been renamed or deleted in the meantime.
        guard var latest = current(id) else {
            if call(id) != nil { couldntRead(id) }
            return nil
        }
        guard isPrivate == (latest.isPrivate == true), !isPrivate || latest.final == nil else { return nil }  // Or been made private.
        latest.final = .init(summary)
        if isByApple { latest.final?.isByApple = true }
        latest.privateFailures = nil
        // Only over the name Baruch gave it, not one the user typed.
        let isNamed = summary.title != nil && latest.title == latest.firstTitle
        if isNamed, let title = summary.title { latest.title = title }
        for renaming in renamedMeanwhile[id] ?? [] { latest.apply(renaming, toTitle: isNamed) }
        save(latest)
        Usage.tell(.notesWritten, [.seconds: .number(Int((ContinuousClock.now - start).components.seconds)), .isRetry: .flag(isRetry), .provider: provider].compactMapValues { $0 })
        return summary
    }
}
