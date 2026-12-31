@testable import BaruchCore
@testable import BaruchNotes
import Foundation
import Synchronization
import Testing
@testable import BaruchKit

/// Writes the notes of made-up calls with the real models on this Mac, and prints them with their times. Run it with Tests/private-notes.sh.
struct PrivateNotesCheck {
    private static let environment = ProcessInfo.processInfo.environment

    /// Passes everything on, and prints how long each request took.
    private struct Timed: LocalModel {
        let model: any LocalModel
        var isApples: Bool { model.isApples }
        func limits(takesMoreRoom: Bool) -> PrivateNotes.Limits { model.limits(takesMoreRoom: takesMoreRoom) }
        func write(_ request: LocalRequest) async throws -> Data {
            let start = ContinuousClock.now
            defer { print("  \(request.kind): \(request.prompt.count) characters, \((ContinuousClock.now - start).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1))))") }
            return try await model.write(request)
        }
        func end() async { await model.end() }
    }

    private static func model() throws -> any LocalModel {
        if let file = environment["BARUCH_PRIVATE_MODEL"], !file.isEmpty {
            return GemmaNotes(LlamaServer(binary: try #require(environment["BARUCH_PRIVATE_SERVER"]), model: URL(filePath: file)))
        }
        try #require(AppleNotes.problem == nil, "\(AppleNotes.problem ?? "")")
        return AppleNotes()
    }

    /// A call that starts waits for this before it loads its speech models, so no words may be lost to it. Stopped while it starts, and while it writes.
    @Test(.enabled(if: environment["BARUCH_PRIVATE_TALKS"] != nil), arguments: [1, 2, 8]) func aCallHasTheMacAtOnce(after seconds: Int) async throws {
        let model = try Self.model(), lines = (0..<200).map { TranscriptLine(speaker: .them, time: .now, text: "Point \($0) is about the plan for Monday and what it costs.") }
        let run = Task {
            _ = try? await PrivateNotes(.init(language: .english), lines: lines).write(using: model)
            await model.end()
        }
        try await Task.sleep(for: .seconds(seconds))
        let start = ContinuousClock.now
        run.cancel()
        await run.value
        let took = ContinuousClock.now - start
        print("Stopped after \(seconds) s, and gone \(took) later")
        #expect(took < .seconds(1))
    }

    @Test(.enabled(if: environment["BARUCH_PRIVATE_TALKS"] != nil)) func notesOfMadeUpCalls() async throws {
        let model = try Self.model()
        for path in try #require(Self.environment["BARUCH_PRIVATE_TALKS"]).split(separator: "\n").map(String.init) {
            let text = try String(contentsOfFile: path, encoding: .utf8)
            let lines = text.matches(of: /(?m)^\[[\d:]+\] (Me|Them|אני|הם)(?: \((.+?)\))?: (.+)$/).map { line in
                TranscriptLine(speaker: line.1 == "Me" || line.1 == "אני" ? .me : .them, time: .now, text: String(line.3), name: line.2.map(String.init))
            }
            let isHebrew = text.contains(/(?m)^\[[\d:]+\] .+?: .*[א-ת]/)
            let start = ContinuousClock.now
            print("== \(path), \(lines.count) lines, \(isHebrew ? "Hebrew" : "English")")
            do {
                let notes = try await PrivateNotes(.init(language: isHebrew ? .hebrew : .english), lines: lines).write(using: Timed(model: model))
                print("  in all \((ContinuousClock.now - start).formatted(.units(allowed: [.minutes, .seconds])))")
                print("TITLE \(notes.title ?? "none")\n\(notes.summary)\nDECISIONS\n\(notes.decisions.map { "- \($0)" }.joined(separator: "\n"))\nACTION ITEMS")
                for item in notes.actionItems { print("- \(item.task) | \(item.owner ?? "nobody") | \(item.due ?? "no date")") }
                #expect(!notes.summary.isEmpty)
            } catch { Issue.record("\(path): \(error.localizedDescription)") }
            await model.end()
        }
    }

    /// It listens on this Mac only, answers nobody without the key, and is gone when it is stopped.
    @Test(.enabled(if: !(environment["BARUCH_PRIVATE_MODEL"] ?? "").isEmpty)) func theServerIsOnlyForBaruch() async throws {
        let file = try #require(Self.environment["BARUCH_PRIVATE_MODEL"]), binary = try #require(Self.environment["BARUCH_PRIVATE_SERVER"]), port = try #require(LocalServer.freePort())
        let server = try LocalServer(binary: binary, environment: ["LLAMA_API_KEY": "the key"], port: port, arguments: LlamaServer.arguments(model: URL(filePath: file), port: port))
        defer { server.stop() }
        #expect(try await server.isReady(at: "health", within: .seconds(180)))
        for path in ["v1/chat/completions", "props", "slots"] {
            var request = URLRequest(url: server.endpoint.appending(path: path))
            if path.hasPrefix("v1") { (request.httpMethod, request.httpBody) = ("POST", Data(#"{"messages":[]}"#.utf8)) }
            #expect((try await URLSession.shared.data(for: request).1 as? HTTPURLResponse)?.statusCode == 401, "\(path)")
        }
        #expect(LlamaServer.arguments(model: URL(filePath: file), port: port).contains("127.0.0.1"))
        server.stop()
        for _ in 0..<100 where server.isRunning { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!server.isRunning)
        await #expect(throws: (any Error).self) { _ = try await URLSession.shared.data(from: server.endpoint.appending(path: "health")) }
    }
}
