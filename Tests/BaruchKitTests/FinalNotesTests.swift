import BaruchNotes
import Foundation
import Synchronization
import Testing
@testable import BaruchKit

/// What can happen to a call while its final notes are being written.
@MainActor
final class FinalNotesTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "baruch-final-\(UUID().uuidString)")
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// The saved call has every line, whatever happened to the notes during the call.
    @Test func aLineThatTheLiveNotesLackIsInTheFinalOnes() async throws {
        let prompts = Mutex<[String]>([])
        let assistant = ScriptedAssistant { request in
            prompts.withLock { $0.append(request.prompt) }
            return AsyncThrowingStream {
                $0.yield(#"{"title":"Launch","summary":"It is in May.","decisions":[],"actionItems":[]}"#)
                $0.finish()
            }
        }
        for lacks in [false, true] {
            prompts.withLock { $0 = [] }
            let library = CallLibrary(store: nil, findAssistant: { assistant })
            let lines = ["We launch in May.", "And the price stays."].enumerated().map { SavedCall.Line(id: UUID(), isMe: false, time: Date(timeIntervalSince1970: 1000 + Double($0.offset)), text: $0.element, name: "Rina") }
            let call = SavedCall(id: UUID(), title: "Zoom call", appName: "Zoom", began: Date(timeIntervalSince1970: 1000), duration: 60, isHebrew: false, userName: "Dana", participants: [], background: "",
                                 transcript: lines, notes: .init(summary: "", decisions: [], followUps: []))
            library.save(call)
            let live = CallNotes(assistant: assistant, configuration: .init(language: .english))
            for line in lines.dropLast(lacks ? 1 : 0) { live.add(.init(id: line.id, speaker: .them, time: line.time, text: line.text, name: "Speaker 2")) }
            #expect(await library.writeNotes(for: call.id, using: live) != nil)
            let prompt = try #require(prompts.withLock { $0.count == 1 ? $0[0] : nil })
            for line in lines { #expect(prompt.components(separatedBy: line.text).count == 2) }
            #expect(prompt.contains(lacks ? "Rina" : "Speaker 2"))
        }
    }

    @Test func aSpeakerNamedMeanwhileIsInThemByTheNewName() async throws {
        let isAsked = Mutex(false), goOn = Mutex(false)
        let assistant = ScriptedAssistant { _ in
            isAsked.withLock { $0 = true }
            while !goOn.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(2)) }
            return AsyncThrowingStream {
                $0.yield(#"{"title":"Plan with Speaker 2","summary":"Speaker 2 sends the plan. Speaker 20 waits.","decisions":["Speaker 2 leads"],"actionItems":[{"task":"Ask Speaker 2","owner":"Speaker 2","due":null}]}"#)
                $0.finish()
            }
        }
        let library = CallLibrary(store: FolderStore(folder: folder) { try FileManager.default.removeItem(at: $0) }, findAssistant: { assistant })
        let voice = UUID()
        let call = SavedCall(id: UUID(), title: SavedCall.title(app: "Zoom", participants: []), appName: "Zoom", began: Date(timeIntervalSince1970: 1000), duration: 60, isHebrew: false, userName: "Dana", participants: [], background: "",
                             transcript: [.init(id: voice, isMe: false, time: Date(timeIntervalSince1970: 1000), text: "I send the plan.", name: "Speaker 2")], notes: .init(summary: "Speaker 2 talks.", decisions: [], followUps: []))
        library.save(call)
        let run = Task { await library.writeNotes(for: call.id) }
        while !isAsked.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(2)) }
        #expect(library.renameSpeaker(call.id, "Speaker 2", to: "Maya"))
        goOn.withLock { $0 = true }
        _ = await run.value
        let saved = try #require(library.call(call.id))
        #expect(saved.title == "Plan with Maya" && saved.final?.summary == "Maya sends the plan. Speaker 20 waits.")
        #expect(saved.final?.decisions == ["Maya leads"] && saved.final?.actionItems == [.init(task: "Ask Maya", owner: "Maya", due: nil)])
    }
}
