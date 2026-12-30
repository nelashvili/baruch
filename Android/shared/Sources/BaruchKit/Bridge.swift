import BaruchCore
import BaruchNotes
import CBridge
import Dispatch
import Foundation
import Observation

// What Kotlin asks for and what it is told, as JSON. See SharedCall.kt.

private struct Command: Decodable {
    enum Kind: String, Decodable {
        case setUp, settings, start, line, stop, answerNow, updateNotes, lookUp, renameSpeaker, renameCall, delete, writeNotes, open, search, share
        case addFile, removeFile, forgetVoice, translate, saveAgain
    }
    var kind: Kind
    var folder, text, was, name: String?
    var id: UUID?
    var ids: [UUID]?
    var pages: [String]?
    var isPaged, isMarkdown: Bool?
    var settings: PhoneCall.Settings?
    var start: PhoneCall.Start?
    var line: PhoneCall.Heard?
}

private struct Live: Encodable {
    struct Answer: Encodable { var id: UUID; var question: String?; var text, state: String; var error: String?; var hints: [Hint]; var isSpent: Bool }
    struct Hint: Encodable { var text: String; var isCovered: Bool }
    struct Fact: Encodable { var text, source: String }
    struct Lookup: Encodable { var id: UUID; var query, place, state: String; var error: String?; var facts: [Fact] }
    struct File: Encodable { var id: UUID; var name: String }
    struct Translation: Encodable {
        /// "english" or "hebrew". Missing while nothing is translated.
        var into: String?
        var isShown, isPaused, isOffered: Bool
        /// By the original.
        var questions: [String: String]
    }
    var id: UUID?
    var state: PhoneCall.State
    var appName: String
    var began: Double?
    var language: NotesLanguage
    var microphoneOnly, knowsMyVoice: Bool
    var notes: LiveNotes
    var isUpdatingNotes: Bool
    var error: String?
    var answers: [Answer]
    var currentAnswer: UUID?
    var lookups: [Lookup]
    var isLooking, isBriefing: Bool
    var briefing: String?
    var files: [File]
    var usd: Double
    var translation: Translation
}
private struct Lines: Encodable {
    struct Line: Encodable { var id: UUID; var isMe: Bool; var time: Double; var text: String; var name, translation: String? }
    var lines: [Line]
}
private struct Calls: Encodable {
    struct Call: Encodable { var id: UUID; var title, appName: String; var began, duration: Double; var snippet, status: String? }
    var query: String
    var isLoaded: Bool
    var calls: [Call]
    /// Notes of any call, whatever the search.
    var isWriting: Bool
    var problem: String?
    /// Those that are only in memory, or newer there. Missing if there are none.
    var unsaved: [UUID]?
}
private struct Report: Encodable {
    var call: SavedCall
    var readable: [SavedCall.Line]
    var hasTranslation: Bool
    /// "ready", "writing", "failed" or "missing".
    var state: String
    var error: String?
}
private struct Shared: Encodable { var kind, title, fileName, plain, html, markdown: String }
/// `isSaved` is whether anything of the call is kept. `isUnsaved` is only there if the last write failed. The rest is what to call it,
/// if it is kept: with a name Baruch only made up, `isNamed` is false.
private struct Done: Encodable { var id: UUID; var isSaved, isWritten: Bool; var isUnsaved: Bool?; var title: String?; var isNamed: Bool?; var began: Double? }
private struct FileProblem: Encodable { var name, why: String }
/// See Usage.swift: a name from a list, and numbers, yes or no, or names from lists.
private struct Used: Encodable { var name: String; var values: [String: UsageValue] }
extension UsageValue: Encodable {
    public func encode(to encoder: any Encoder) throws {
        var one = encoder.singleValueContainer()
        switch kind {
        case .flag(let flag): try one.encode(flag)
        case .number(let number): try one.encode(number)
        case .name(let name): try one.encode(name)
        }
    }
}

@MainActor private final class Bridge {
    static var current: Bridge?
    private let call: PhoneCall
    @Observable final class Shown { var open: UUID?; var query = ""; var isLoaded = false }
    private let shown = Shown()

    init(folder: URL, settings: PhoneCall.Settings) {
        let make: @MainActor (PhoneCall.Settings) -> any Assistant = { settings in
            PhoneAssistant(setup: .init(hasKey: settings.hasKey, accountTools: settings.accountTools)) { Requests.send($0) }
        }
        call = PhoneCall(folder: folder, makeAssistant: make) { await MainActor.run { make(Bridge.current?.call.settings ?? .init()) } }
        call.settings = settings
        call.onDone = { [library = call.library] in
            let call = $1 ? library.call($0) : nil
            send("done", 0, Done(id: $0, isSaved: $1, isWritten: $2, isUnsaved: library.isUnsaved($0) ? true : nil, title: call?.title,
                                 isNamed: call.map { $0.title != $0.firstTitle }, began: call?.began.timeIntervalSince1970))
        }
        Usage.report = { event in
            send("usage", 0, Used(name: event.name.rawValue, values: .init(uniqueKeysWithValues: event.values.map { ($0.key.rawValue, $0.value) })))
        }
        watch("live") { [call] in Self.live(call) }
        watch("lines") { [call] in
            Lines(lines: call.lines.map { .init(id: $0.id, isMe: call.isMe($0), time: $0.time.timeIntervalSince1970, text: $0.text, name: call.speakerNames[$0.id], translation: call.translator.lines[$0.id]?.text) })
        }
        watch("calls") { [call, shown] in Self.calls(call, matching: shown.query, isLoaded: shown.isLoaded) }
        watch("report") { [call, shown] in shown.open.flatMap { Self.report($0, in: call.library) } }
        Task {
            await call.library.load()
            shown.isLoaded = true
        }
    }

    /// Sends it now and after each change, at most ten times a second.
    private func watch(_ kind: String, last: Data? = nil, _ make: @escaping @MainActor @Sendable () -> (some Encodable)?) {
        let sent = Sent()
        withObservationTracking {
            sent.json = make().flatMap { try? JSONEncoder().encode($0) }
        } onChange: { [weak self] in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(100))
                self?.watch(kind, last: sent.json, make)
            }
        }
        if let json = sent.json, json != last { deliver(kind, 0, json) }
    }
    @MainActor private final class Sent { var json: Data? }

    private static func live(_ call: PhoneCall) -> Live {
        let notes = call.notes
        // Without Proactive mode nothing goes by itself, so nothing is paused either. And one of the lookups alone hides no other trouble.
        let pause = call.settings.isProactive ? notes?.pause : nil
        let error = call.callID.flatMap { call.library.failures[$0] } ?? call.setupError ?? (pause?.isOnlyLookups == true ? notes?.notesError : nil) ?? pause?.error ?? notes?.notesError
        return Live(
            id: call.callID, state: call.state, appName: call.appName, began: call.began?.timeIntervalSince1970, language: call.language,
            microphoneOnly: call.microphoneOnly, knowsMyVoice: call.knowsMyVoice, notes: notes?.notes ?? .init(), isUpdatingNotes: notes?.isUpdatingNotes ?? false,
            error: error?.message(for: nil),
            answers: (notes?.answers ?? []).map { answer in
                var problem: String?
                let state = switch answer.state {
                case .writing: ["", "-"].contains(answer.text) ? "thinking" : "writing"
                case .done: "done"
                case .failed(let error): { problem = error.message(for: nil); return "failed" }()
                }
                return .init(id: answer.id, question: answer.question, text: answer.text, state: state, error: problem,
                             hints: answer.hints.map { .init(text: $0.text, isCovered: $0.isCovered) }, isSpent: answer.repliedAt != nil)
            },
            currentAnswer: notes?.currentAnswerID,
            lookups: (notes?.lookups.shown ?? []).map { lookup in
                var problem: String?
                let state = switch lookup.state {
                case .looking: "looking"
                case .found: "found"
                case .nothing: "nothing"
                case .failed(let error): { problem = error == .timedOut ? "That took too long." : error.message(for: nil); return "failed" }()
                }
                return .init(id: lookup.id, query: lookup.query, place: lookup.isAboutCall ? "call" : lookup.kind?.rawValue ?? "", state: state, error: problem,
                             facts: lookup.facts.map { .init(text: $0.text, source: $0.source) })
            },
            isLooking: notes?.lookups.isLooking ?? false, isBriefing: call.isBriefing, briefing: call.briefing,
            files: call.files.map { .init(id: $0.id, name: $0.name) }, usd: notes?.usage.listPriceUSD ?? 0,
            translation: .init(into: call.translator.into?.rawValue, isShown: call.showsTranslation, isPaused: call.isTranslationPaused, isOffered: call.offersTranslation,
                               questions: call.translator.questions))
    }

    /// Every saved call that matches the search, newest first, without the one in progress.
    private static func calls(_ call: PhoneCall, matching query: String, isLoaded: Bool) -> Calls {
        let library = call.library, live = call.state == .idle ? nil : call.callID
        return Calls(query: query, isLoaded: isLoaded, calls: library.calls.compactMap { saved in
            guard saved.id != live, let found = query.isEmpty ? "" : saved.match(query) else { return nil }
            return .init(id: saved.id, title: saved.title, appName: saved.appName, began: saved.began.timeIntervalSince1970, duration: saved.duration,
                         snippet: found.isEmpty ? nil : found,
                         status: library.writing.contains(saved.id) ? "Writing the notes…" : saved.final == nil ? "Final notes not written" : nil)
        }, isWriting: !library.writing.isEmpty, problem: library.problem, unsaved: library.unsaved.isEmpty ? nil : library.unsaved.sorted { $0.uuidString < $1.uuidString })
    }

    private static func report(_ id: UUID, in library: CallLibrary) -> Report? {
        guard let call = library.call(id) else { return nil }
        let failure = library.failures[id]
        return Report(call: call, readable: call.readable,
                      // Of the lines as they were said: joined, a few single words would look like more than they are.
                      hasTranslation: call.transcript.contains { $0.translation != nil && isSurelyAnotherLanguage($0.text) },
                      state: library.writing.contains(id) ? "writing" : call.final != nil ? "ready" : failure != nil ? "failed" : "missing",
                      error: failure?.message(for: nil))
    }

    func perform(_ command: Command) {
        switch command.kind {
        case .setUp: break
        case .settings: if let settings = command.settings { call.settings = settings }
        case .start: if let start = command.start { call.start(start) }
        case .line: if let line = command.line { call.add(line) }
        case .stop: call.stop(command.text.flatMap(CallTally.Ending.init) ?? .user)
        case .answerNow:
            call.tally.asked += 1
            call.notes?.answerNow(command.text)
        case .updateNotes: Task { await call.notes?.updateNotes() }
        case .lookUp: call.notes?.lookups.lookUpNow()
        case .renameSpeaker: if let id = command.id, let was = command.was, let name = command.name { call.rename(was, to: name, in: id) }
        case .renameCall: if let id = command.id, let name = command.name { call.library.rename(id, to: name) }
        case .delete:
            let ids = Set(command.ids ?? []).filter { call.state == .idle || $0 != call.callID }
            if ids.contains(where: { $0 == shown.open }) { shown.open = nil }
            call.library.delete(ids)
        case .writeNotes:
            if let id = command.id { Task { await call.writeNotes(for: id) } }
        case .open:
            shown.open = command.id
            if let id = command.id { call.library.saveAgain(id) }
        case .saveAgain: call.library.saveAgain()
        case .search: shown.query = (command.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        case .share:
            guard let id = command.id, let saved = call.library.call(id) else { return }
            send("shared", 0, Shared(kind: command.text ?? "", title: saved.title, fileName: saved.fileName, plain: saved.plainText, html: saved.html, markdown: saved.markdown))
        case .addFile:
            guard let name = command.name, let pages = command.pages else { return }
            Task {
                if let why = await call.addFile(name, pages: pages, isPaged: command.isPaged ?? false, isMarkdown: command.isMarkdown ?? false) {
                    send("fileProblem", 0, FileProblem(name: name, why: why))
                }
            }
        case .removeFile: if let id = command.id { call.removeFile(id) }
        case .translate: call.translate(to: command.text.flatMap(CallLanguage.init))
        case .forgetVoice: call.forgetMyVoice()
        }
    }
}

/// Requests that Kotlin is answering.
private enum Requests {
    private final class Open: @unchecked Sendable {
        let lock = NSLock()
        var last: Int32 = 0
        var streams: [Int32: AsyncStream<PhoneAssistant.Reply>.Continuation] = [:]
    }
    private static let open = Open()

    static func send(_ ask: PhoneAssistant.Ask) -> AsyncStream<PhoneAssistant.Reply> {
        let (stream, continuation) = AsyncStream.makeStream(of: PhoneAssistant.Reply.self)
        let id = open.lock.withLock { open.last += 1; open.streams[open.last] = continuation; return open.last }
        continuation.onTermination = { _ in
            // Only when nobody waits for it any more; one that ended is no longer there.
            if open.lock.withLock({ open.streams.removeValue(forKey: id) }) != nil { deliver("cancel", id, Data("{}".utf8)) }
        }
        BaruchKit.send("ask", id, ask)
        return stream
    }

    static func reply(_ id: Int32, _ reply: PhoneAssistant.Reply) {
        let isLast = reply.isEnd == true || reply.error != nil
        let stream = open.lock.withLock { isLast ? open.streams.removeValue(forKey: id) : open.streams[id] }
        stream?.yield(reply)
        if isLast { stream?.finish() }
    }
}

private func deliver(_ kind: String, _ id: Int32, _ json: Data) { bridge_send(kind, id, String(decoding: json, as: UTF8.self)) }

private func send(_ kind: String, _ id: Int32, _ body: some Encodable) {
    if let json = try? JSONEncoder().encode(body) { deliver(kind, id, json) }
}

private func decode<T: Decodable>(_ json: UnsafePointer<CChar>, as type: T.Type) -> T? {
    do { return try JSONDecoder().decode(type, from: Data(String(cString: json).utf8)) } catch {
        // What it was about stays out: it can be words from a call.
        send("problem", 0, ["what": "\(T.self): \((error as? DecodingError).map { "\($0)".prefix(60) } ?? "")"])
        return nil
    }
}

/// On the main thread.
@_cdecl("baruch_perform") public func perform(_ json: UnsafePointer<CChar>) {
    guard let command = decode(json, as: Command.self) else { return }
    MainActor.assumeIsolated {
        if command.kind == .setUp, let folder = command.folder {
            EarlierCallFiles.sweepOnce()  // Left by a lookup that Android ended together with Baruch.
            if Bridge.current == nil { Bridge.current = Bridge(folder: URL(filePath: folder), settings: command.settings ?? .init()) }
        } else { Bridge.current?.perform(command) }
    }
}

/// On any thread. The pieces of one request must come from one thread.
@_cdecl("baruch_reply") public func reply(_ id: Int32, _ json: UnsafePointer<CChar>) {
    if let reply = decode(json, as: PhoneAssistant.Reply.self) { Requests.reply(id, reply) }
}
