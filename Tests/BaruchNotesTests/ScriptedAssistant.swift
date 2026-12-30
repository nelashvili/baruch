import Foundation
@testable import BaruchNotes

/// An AI made from a closure: a request in, pieces of text out. It is logged in, and looks nothing up. BaruchKitTests has a link to this file.
struct ScriptedAssistant: Assistant {
    let answer: @Sendable (AssistantRequest) async throws -> AsyncThrowingStream<String, any Error>

    init(answer: @escaping @Sendable (AssistantRequest) async throws -> AsyncThrowingStream<String, any Error>) { self.answer = answer }

    func account() async throws -> ClaudeAccount { ClaudeAccount(isLoggedIn: true, email: nil, organization: nil, plan: nil) }
    func prepare(_ request: AssistantRequest) {}
    func stopWaiting() {}
    var canLookUp: Bool { false }
    func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { throw ClaudeError.notInstalled }

    func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
        AsyncThrowingStream { continuation in
            let work = Task {
                do {
                    var text = ""
                    for try await piece in try await answer(request) {
                        text += piece
                        if request.jsonSchema == nil { continuation.yield(.text(piece)) }
                    }
                    try Task.checkCancellation()
                    let json = request.jsonSchema == nil ? nil : JSONFinder.object(in: text)
                    if request.jsonSchema != nil, json == nil { throw ClaudeError.wrongFormat }
                    continuation.yield(.reply(AssistantReply(text: text, json: json, usage: ClaudeUsage(calls: 1))))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }
}
