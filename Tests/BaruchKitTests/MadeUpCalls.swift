import AppKit
@testable import BaruchCore
@testable import BaruchNotes
@testable import BaruchUI
import Foundation
import SwiftUI
import Testing
@testable import BaruchKit

/// Whole made-up calls through the app's own code, with sound from files, the real speech engines and stand-ins for the AI programs. Run it
/// with Tests/whole-calls.sh, which makes the sound and checks what comes out. It records nothing, asks for no permission, and
/// opens no window: the pictures are of views that are never on screen.
@MainActor
struct MadeUpCalls {
    /// The talk, in the format of TalkActivity.kt, with what the script adds.
    private struct Talk: Decodable {
        struct Start: Decodable { var participants, background: String }
        struct Act: Decodable { var after: Double; var `do`: String; var was, name, text, to: String?; var on: Bool? }
        var userName: String
        var start: Start
        var files: [String]?
        var translate: Translate?
        struct Translate: Decodable { var after: Double; var to: String }
        var does, then: [Act]?
        /// When the sound is over.
        var end: Double
    }

    nonisolated private static let folder = ProcessInfo.processInfo.environment["BARUCH_MADE_UP_CALL"].map { URL(filePath: $0, directoryHint: .isDirectory) }

    @Test(.enabled(if: folder != nil)) func aWholeCall() async throws {
        let folder = try #require(Self.folder), picked = try #require(AssistantProvider(rawValue: ProcessInfo.processInfo.environment["BARUCH_MADE_UP_PROGRAM"] ?? ""))
        // In a private call Claude Code is there too, and must never be asked.
        let isPrivate = picked == .private, program = picked.command ?? .claude
        let talk = try JSONDecoder().decode(Talk.self, from: Data(contentsOf: folder.appending(path: "talk.json")))
        let news = News(folder.appending(path: "news.txt"))

        // The choices are the test runner's own, and are put back.
        let keys = ["provider", "language", "userName", "meetingApp", "heardHebrew", "privateNotesModel"], before = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer { for (key, value) in zip(keys, before) { UserDefaults.standard.set(value, forKey: key) } }
        UserDefaults.standard.set(picked.rawValue, forKey: "provider")
        UserDefaults.standard.set("gemma", forKey: "privateNotesModel")

        let cli = ClaudeCLI(executable: folder.appending(path: program.rawValue), provider: program, environment: ["HOME": folder.path, "COPILOT_HOME": folder.appending(path: "copilot-home").path])
        let library = CallLibrary(store: FolderStore(folder: folder.appending(path: "Calls"))) {
            if isPrivate { await news.write("lookedForAI", [:]) }
            return cli
        }
        await library.load()
        let session = CallSession(library: library)
        let engine = PrivateEngine(hasServer: { true }, isDownloaded: { true }, sizeOnDisk: { 0 }, download: { _ in }, delete: {}, gemma: { StandInModel(news: news) }, appleProblem: { "It isn't there." })
        let model = AppModel(session: session, library: library, privateEngine: engine)
        (session.usesMicrophone, session.playsThem, session.myVoiceFile) = (false, true, folder.appending(path: "my-voice.json"))
        (session.answersAutomatically, session.looksThingsUp, session.searchesWeb) = (true, true, true)
        (session.writesBriefing, session.translatesWithAssistant, session.tellsVoicesApart) = (true, true, true)
        session.participants = talk.start.participants.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        (model.setup.userName, model.setup.background, model.setup.language, model.setup.appID) = (talk.userName, talk.start.background, .automatic, "made.up.meeting")
        model.fileActions.add((talk.files ?? []).map { folder.appending(path: $0) })

        await model.pressStart()
        #expect(session.state == .listening, "\(session.error ?? "")")
        let id = try #require(session.callID), begin = Date().addingTimeInterval(1)
        news.begin(at: begin)
        let late: @Sendable (Double) -> Void = { seconds in Task { @MainActor in news.write("lateSound", ["seconds": seconds]) } }
        session.play(folder.appending(path: "me.wav"), as: .me, at: begin, onLate: late)
        session.play(folder.appending(path: "them.wav"), as: .them, at: begin, onLate: late)

        func act(_ what: Talk.Act) {
            news.write("does", ["do": what.do])
            switch what.do {
            case "answerNow": model.liveActions.answerNow()
            case "updateNotes": model.liveActions.updateNotes()
            case "lookUp": model.liveActions.lookUp?()
            case "quiet": model.liveActions.answerAutomatically(what.on != true)
            case "rename": model.liveActions.renameSpeaker?(what.was ?? "", what.name ?? "")
            case "search":
                model.search = what.text ?? ""
                news.write("calls", ["query": model.search, "calls": model.pastCalls.map(\.title)])
            case "open": model.choose([id])
            case "writeNotes": model.reportActions(id).retry()
            default: Issue.record("There is no \(what.do)")
            }
        }
        func at(_ seconds: Double, since: Date, _ work: @escaping @MainActor () -> Void) -> Task<Void, Never> {
            Task { try? await Task.sleep(for: .seconds(since.addingTimeInterval(seconds).timeIntervalSinceNow)); if !Task.isCancelled { work() } }
        }
        var acts = (talk.does ?? []).map { what in at(what.after, since: begin) { act(what) } }
        if let translate = talk.translate { acts.append(at(translate.after, since: begin) { model.liveActions.translate?(LanguageSetting(rawValue: translate.to)) }) }

        // Looks at what is on screen as often as a person could notice.
        let watch = Task {
            var handedOn: Set<UUID> = [], pictures = 0
            while !Task.isCancelled {
                if let call = model.liveCall {
                    news.live(call)
                    if let briefing = session.briefing { news.once("briefing", ["text": briefing]) }
                    for line in session.lines where line.isFinal && line.speaker == .me && !session.heldBack.contains(line.id) && handedOn.insert(line.id).inserted {
                        news.write("handedOn", ["text": line.text, "seconds": Date().timeIntervalSince(line.finishedAt ?? Date())])
                    }
                    for (speaker, draft) in session.drafts {
                        news.once("draft", ["text": draft.draft.text])
                        // The line takes its place, so both are never there together.
                        if let line = session.lines.last(where: { $0.isFinal && $0.speaker == speaker && abs($0.time.timeIntervalSince(draft.began)) < 0.3 }) { news.once("both", ["line": line.text, "draft": draft.draft.text]) }
                    }
                    if Int(Date().timeIntervalSince(begin) / 20) > pictures {
                        pictures += 1
                        if isPrivate { news.write("connections", ["open": await Self.connections()]) }
                        for (name, tab) in [("notes", LivePanelView.Tab.notes), ("transcript", .transcript)] {
                            try? picture(LivePanelView(call, levels: { .init() }, tab: tab, actions: model.liveActions), to: folder.appending(path: "\(pictures * 20)-\(name).png"))
                        }
                    }
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        try await Task.sleep(for: .seconds(begin.addingTimeInterval(talk.end).timeIntervalSinceNow))
        let stopped = Date()
        await model.stop()
        news.write("stopped", ["seconds": Date().timeIntervalSince(stopped)])
        acts.forEach { $0.cancel() }
        if let call = model.liveCall { news.live(call) }
        watch.cancel()
        if isPrivate { for _ in 0..<100 where library.call(id)?.final == nil { try await Task.sleep(for: .milliseconds(50)) } }
        func written() async { while session.isWritingFinalNotes || library.writing.contains(id) { try? await Task.sleep(for: .milliseconds(50)) } }
        await written()
        news.write("written", ["isWritten": library.call(id)?.final != nil])

        let over = Date()
        for what in talk.then ?? [] { await at(what.after, since: over) { act(what) }.value }
        try await Task.sleep(for: .milliseconds(300))
        await written()
        let report = try #require(model.report(id)), call = try #require(library.call(id))
        news.write("report", ["state": "\(report.state)".prefix { $0.isLetter }])
        news.write("export", ["markdown": call.markdown, "plain": call.plainText, "html": call.html, "fileName": call.fileName])
        try picture(CallReportView(report, actions: model.reportActions(id)), to: folder.appending(path: "report.png"))
        if let error = session.error { news.write("error", ["text": error]) }

        // Some need a moment to go.
        func alive() -> [Int] { news.programs(in: folder).filter { kill(pid_t($0), 0) == 0 } }
        for _ in 0..<60 where !alive().isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        news.write("programs", ["alive": alive().count])
        #expect(!Recordings.isActive && session.state == .idle)
    }

    /// In place of the model on this Mac.
    private struct StandInModel: LocalModel {
        let news: News, isApples = false
        func limits(takesMoreRoom: Bool) -> PrivateNotes.Limits { .init() }
        func write(_ request: LocalRequest) async throws -> Data {
            await news.write("askedOnThisMac", ["kind": request.kind.rawValue, "prompt": request.prompt])
            return Data(#"{"title":"Launch with Norwind","summary":["Written on this Mac, code word LOCALWREN.","The launch moves by one week"],"decisions":["The launch moves by one week"],"actionItems":[{"task":"Send the test report","owner":"Me","due":null}]}"#.utf8)
        }
        func end() async { await news.write("ended", [:]) }
    }

    /// Where this process is connected to, other than this Mac itself.
    nonisolated private static func connections() async -> [String] {
        await Task.detached {
            let lsof = Process(), out = Pipe()
            (lsof.executableURL, lsof.standardOutput, lsof.standardError) = (URL(filePath: "/usr/sbin/lsof"), out, FileHandle.nullDevice)
            lsof.arguments = ["-nP", "-a", "-p", "\(getpid())", "-i", "-Fn"]
            guard (try? lsof.run()) != nil else { return ["lsof didn't run"] }
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            lsof.waitUntilExit()
            return text.split(separator: "\n").filter { $0.hasPrefix("n") && $0.contains("->") && !$0.contains("->127.0.0.1") && !$0.contains("->[::1]") }.map(String.init)
        }.value
    }

    /// As ui-demo makes its pictures: in a window that is never put on screen.
    private func picture(_ view: some View, to file: URL) throws {
        let host = NSHostingView(rootView: view.environment(\.controlActiveState, .key))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 760, height: 820), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        window.setContentSize(.init(width: 760, height: 820))
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        window.close()
        try bitmap.representation(using: .png, properties: [:])?.write(to: file)
    }

    /// Writes the same as TalkActivity.kt, as far as check.py reads it.
    @MainActor private final class News {
        private let file: URL
        private var began = Date(), last: [String: Data] = [:], told: Set<Data> = []
        init(_ file: URL) { self.file = file; FileManager.default.createFile(atPath: file.path, contents: nil) }

        func begin(at time: Date) { began = time; add("start", Data("\(time.timeIntervalSince1970)".utf8)) }
        private func add(_ kind: String, _ body: Data) {
            guard let to = try? FileHandle(forWritingTo: file) else { return }
            defer { try? to.close() }
            _ = try? to.seekToEnd()
            try? to.write(contentsOf: Data(String(format: "%.2f \(kind) ", Date().timeIntervalSince(began)).utf8) + body + Data("\n".utf8))
        }
        private func json(_ body: [String: Any]) -> Data { (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data() }
        func write(_ kind: String, _ body: [String: Any]) { add(kind, json(body)) }
        func once(_ kind: String, _ body: [String: Any]) { if told.insert(json(body)).inserted { write(kind, body) } }

        func live(_ call: LiveCall) {
            let state = json([
                "answers": call.answers.map { ["question": $0.question ?? "", "text": $0.text, "state": "\($0.state)", "hints": $0.hints.map { ["text": $0.text, "isCovered": $0.isCovered] as [String: Any] }] as [String: Any] },
                "summary": call.notes.summary, "decisions": call.notes.decisions, "followUps": call.notes.followUps, "problems": call.problems.map { "\($0)" },
                "lookups": call.lookups.map { ["query": $0.query, "state": "\($0.state)", "facts": $0.facts.map(\.text)] as [String: Any] },
                "lines": call.transcript.filter(\.isFinal).map { ["text": $0.text, "speaker": $0.speaker ?? "", "translation": $0.translation ?? ""] },
            ])
            if state != last["live"] { last["live"] = state; add("live", state) }
        }

        func programs(in folder: URL) -> [Int] {
            let lines = (try? String(contentsOf: folder.appending(path: "requests.jsonl"), encoding: .utf8)) ?? ""
            return Set(lines.split(separator: "\n").compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["n"] as? Int }).sorted()
        }
    }
}
