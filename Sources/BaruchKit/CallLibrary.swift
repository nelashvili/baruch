import BaruchNotes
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
    @ObservationIgnored let findAssistant: @Sendable () async throws -> any Assistant

    init(store: (any CallStore)?, findAssistant: @escaping @Sendable () async throws -> any Assistant) {
        (self.store, self.findAssistant) = (store, findAssistant)
    }

    func call(_ id: SavedCall.ID?) -> SavedCall? { calls.first { $0.id == id } }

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
    }

    /// Adds the call or replaces its earlier version, and writes it before returning, so it also works while quitting.
    func save(_ call: SavedCall) {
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
            do { try store?.delete(id) } catch {
                Usage.problem(.saving, .callNotDeleted)
                kept.insert(id)
                why = why ?? error.localizedDescription
                continue
            }
            calls.removeAll { $0.id == id }
            isSettled(id)
            failures[id] = nil
            runs[id]?.cancel()
        }
        return (kept, why)
    }

    func rename(_ id: SavedCall.ID, to title: String) {
        guard var call = call(id), call.title != title else { return }
        call.title = title
        save(call)
    }

    /// Everyone shown by that name in the call, in its transcript and its notes. False when nobody is.
    @discardableResult
    func renameSpeaker(_ id: SavedCall.ID, _ was: String, to name: String) -> Bool {
        guard var call = call(id) else { return false }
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
    /// `live` is the call's own `CallNotes` when it just ended.
    @discardableResult
    func writeNotes(for id: SavedCall.ID, using live: CallNotes? = nil, after prepare: () async -> Void = {}) async -> CallSummary? {
        guard call(id)?.final == nil, !writing.contains(id) else { return nil }
        writing.insert(id)
        failures[id] = nil
        defer { writing.remove(id) }
        await prepare()
        let start = ContinuousClock.now, provider = Usage.provider  // The user may pick another meanwhile.
        guard let call = call(id) else { return nil }
        do {
            let notes: CallNotes
            if let live, live.covers(call.transcript.map(\.id)) { notes = live } else {
                live?.cancel()  // It lacks a line, and the saved call has all of them.
                var configuration = call.notesConfiguration
                configuration.answersAutomatically = false  // The questions in it were asked long ago.
                notes = CallNotes(assistant: try await findAssistant(), configuration: configuration)
                call.linesForNotes.forEach { notes.add($0) }
            }
            guard self.call(id) != nil else { return nil }
            let run = Task { try await notes.finish() }
            (runs[id], renamedMeanwhile[id]) = (run, [])
            defer { (runs[id], renamedMeanwhile[id]) = (nil, nil) }
            let summary = try await withTaskCancellationHandler { try await run.value } onCancel: { run.cancel() }
            // It may have been renamed or deleted in the meantime.
            guard var latest = self.call(id) else { return nil }
            latest.final = .init(summary)
            // Only over the name Baruch gave it, not one the user typed.
            let isNamed = summary.title != nil && latest.title == latest.firstTitle
            if isNamed, let title = summary.title { latest.title = title }
            for renaming in renamedMeanwhile[id] ?? [] { latest.apply(renaming, toTitle: isNamed) }
            save(latest)
            Usage.tell(.notesWritten, [.seconds: .number(Int((ContinuousClock.now - start).components.seconds)), .isRetry: .flag(live == nil), .provider: provider].compactMapValues { $0 })
            return summary
        } catch {
            if self.call(id) != nil {
                failures[id] = error as? ClaudeError ?? .failed(error.localizedDescription)
                Usage.problem(.notes, error, goesOn: false)
            }
            return nil
        }
    }
}
