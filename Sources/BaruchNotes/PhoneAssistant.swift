#if os(Android)
import Foundation

/// Claude on the phone. Kotlin sends each request to the Claude API with the user's own key and keeps every run to the tools
/// named here.
public struct PhoneAssistant: Assistant {
    /// What Kotlin gets to send.
    public struct Ask: Encodable, Sendable {
        public enum Model: String, Encodable, Sendable { case main, small, matter }
        public enum Tools: String, Encodable, Sendable {
            case none, accounts, web
            /// Accounts and earlier calls, without and with the web.
            case side, sideWeb
        }
        public var instructions, prompt: String
        /// Base64.
        public var jpeg, schema: String?
        public var effort: String
        public var seconds: Double
        public var model: Model
        public var tools: Tools
        /// The accounts' tools this run may use.
        public var allowed: [String]
    }

    public struct Reply: Decodable, Sendable {
        /// The next piece, or with `isEnd` all of it.
        public var text: String?
        public var isEnd: Bool?
        public var inputTokens, outputTokens: Int?
        public var usd: Double?
        public var toolsUsed, webQueries: [String]?
        /// Why there is no answer: "key" for no key, "keyRefused", "limit" or a sentence.
        public var error: String?
    }

    /// What the user has set up.
    public struct Setup: Sendable {
        public var hasKey = false
        public var accountTools: [String] = []
        public init(hasKey: Bool = false, accountTools: [String] = []) { (self.hasKey, self.accountTools) = (hasKey, accountTools) }
    }

    private let setup: Setup
    private let send: @Sendable (Ask) -> AsyncStream<Reply>

    /// Ending the stream must cancel the request.
    public init(setup: Setup, send: @escaping @Sendable (Ask) -> AsyncStream<Reply>) { (self.setup, self.send) = (setup, send) }

    public func account() async throws -> ClaudeAccount {
        ClaudeAccount(isLoggedIn: setup.hasKey, email: nil, organization: nil, plan: nil)
    }

    public func prepare(_ request: AssistantRequest) {}
    public func stopWaiting() {}
    public var lookups: Set<LookupKind> { setup.accountTools.isEmpty ? [.web] : [.accounts, .web] }
    public var translatesLines: Bool { true }
    public var canLookUp: Bool { !setup.accountTools.isEmpty }
    public func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { ClaudeCLI.LookUp(mcpTools: setup.accountTools) }

    private func model(for request: AssistantRequest) -> Ask.Model {
        // As on the Mac, the side agent keeps its model whatever the user picks for the notes.
        if case .sideAgent = request.tools { return .matter }
        return request.isAboutCall ? .matter : request.isSmall ? .small : .main
    }
    public func modelName(for request: AssistantRequest) -> String? { model(for: request).rawValue }

    public func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
        var allowed: [String] = []
        let tools: Ask.Tools
        switch request.tools {
        case .none: tools = .none
        case .accounts(let lookUp): (tools, allowed) = (.accounts, lookUp.mcpTools)
        case .web: tools = .web
        case .sideAgent(let lookUp, let searchesWeb): (tools, allowed) = (searchesWeb ? .sideWeb : .side, lookUp.mcpTools)
        }
        let ask = Ask(instructions: request.instructions, prompt: request.prompt, jpeg: request.jpeg?.base64EncodedString(), schema: request.jsonSchema,
                      effort: request.effort.rawValue, seconds: request.timeout / .seconds(1),
                      model: model(for: request), tools: tools, allowed: allowed)
        return AsyncThrowingStream { continuation in
            let work = Task {
                for await reply in send(ask) {
                    if let error = reply.error {
                        let failure: ClaudeError = switch error {
                        case "key": .notLoggedIn
                        case "keyRefused": .keyRefused
                        case "limit": .usageLimit(resetsAt: nil)
                        default: .failed(error, .init(in: error))
                        }
                        return continuation.finish(throwing: failure)
                    }
                    let text = reply.text ?? ""
                    guard reply.isEnd == true else {
                        if ask.schema == nil { continuation.yield(.text(text)) }
                        continue
                    }
                    let json = ask.schema == nil ? nil : JSONFinder.object(in: text)
                    if ask.schema != nil, json == nil { return continuation.finish(throwing: ClaudeError.wrongFormat) }
                    let usage = ClaudeUsage(calls: 1, inputTokens: reply.inputTokens ?? 0, outputTokens: reply.outputTokens ?? 0, listPriceUSD: reply.usd ?? 0)
                    continuation.yield(.reply(AssistantReply(text: text, json: json, usage: usage, toolsUsed: reply.toolsUsed ?? [], webQueries: reply.webQueries ?? [])))
                    return continuation.finish()
                }
                continuation.finish(throwing: Task.isCancelled ? CancellationError() : ClaudeError.failed("it stopped without an answer.", .noAnswer))
            }
            let limit = Task {
                try await Task.sleep(for: request.timeout)
                continuation.finish(throwing: ClaudeError.timedOut)
            }
            continuation.onTermination = { _ in
                work.cancel()
                limit.cancel()
            }
        }
    }
}
#endif
