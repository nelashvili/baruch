import BaruchNotes
import BenchKit
import Foundation
import Synchronization

// A two-hour call through CallNotes, with an AI made up here that replies at once. Nothing is started or sent.
// usage: notes-bench TALK   (core-bench writes that file and runs this)
// Measures the time from a finished line to the request it leads to, and how long adding a line holds up the main thread.

/// When the last request for an answer reached the AI.
let reached = Mutex<UInt64>(0)

struct InstantAssistant: Assistant {
    var canLookUp: Bool { false }
    func account() async throws -> ClaudeAccount { throw ClaudeError.notInstalled }
    func prepare(_ request: AssistantRequest) {}
    func stopWaiting() {}
    func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { throw ClaudeError.notInstalled }
    func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
        let time = now()
        if request.job == .answer { reached.withLock { $0 = time } }
        let reply = switch request.job {
        case .notes: #"{"summary":"They talked about the plan.","decisions":["Start in May"],"followUps":["Who signs?"],"memory":["The plan starts in May."]}"#
        default: "In May, once the contract is signed."
        }
        return AsyncThrowingStream {
            $0.yield(.reply(AssistantReply(text: reply, json: request.jsonSchema == nil ? nil : Data(reply.utf8))))
            $0.finish()
        }
    }
}

@MainActor func play(_ talk: String) async throws -> Metrics {
    let lines = try twoHours(from: talk)
    let configuration = CallNotes.Configuration(language: .english, background: "We sell planning software.", userName: "Sam Reyes",
                                                participants: ["Dana Levi", "Omri Katz"])
    let call = CallNotes(assistant: InstantAssistant(), configuration: configuration)
    var asked = false
    call.trace = { if case .asked = $0 { asked = true } }

    let began = Date()
    var adding: [UInt64] = [], asking: [UInt64] = [], nextNotes = 120.0
    for (index, item) in lines.enumerated() {
        // Every fourth line is the user's own.
        let line = TranscriptLine(speaker: index % 4 == 3 ? .me : .them, time: began + item.start, text: item.line.text)
        asked = false
        reached.withLock { $0 = 0 }
        let start = now()
        call.add(line)
        adding.append(now() - start)
        if asked {
            var time: UInt64 = 0
            while time == 0 {
                await Task.yield()
                time = reached.withLock { $0 }
            }
            asking.append(time - start)
            while call.answers.last?.state != .done { await Task.yield() }
        }
        if item.start > nextNotes {
            await call.updateNotes()
            nextNotes += 120
        }
    }
    var metrics = summary("notes_line_to_request", asking).merging(summary("notes_add_line", adding)) { $1 }
    metrics["notes_lines"] = Double(adding.count)
    metrics["notes_requests"] = Double(asking.count)
    call.cancel()
    return metrics
}

hurry()
guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: notes-bench TALK\n".utf8))
    exit(1)
}
try printJSON(await play(CommandLine.arguments[1]))
