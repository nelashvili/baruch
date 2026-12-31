import Foundation
import Synchronization
import Testing
@testable import BaruchNotes

/// What reaches which request, over a whole call. Each source has a word of its own that is nowhere else, and every request is checked for
/// all of them, so a new way from one to the other can't open unseen.
@MainActor
struct WholeCallTests {
    /// Where a word comes from, and the word.
    enum Source: String, CaseIterable {
        /// What was said, and what the user wrote for the call.
        case talk = "TALKZEBRA", background = "NOTEWALRUS"
        case briefing = "BRIEFOTTER", accounts = "MAILHERON", file = "FILEBADGER", web = "WEBFALCON"
        /// The notes of an earlier call, and what was said in it.
        case earlierNotes = "PASTLYNX", earlierTalk = "PASTGECKO"
    }

    /// All that each kind of request may have. The kinds with tools are told apart by them.
    private static let allowed: [String: Set<Source>] = [
        "briefing": [.background],
        "notes": [.talk, .background, .briefing],
        "answer": [.talk, .background, .briefing, .accounts, .file, .web],
        "hints": [.talk, .background, .briefing, .accounts, .file, .web],
        "final_notes": [.talk, .background, .briefing],
        "names": [.talk],
        "translation": [.talk],
        "jargon": [.talk],
        // They write what is searched for, so nothing that was found or looked up may be in them.
        "lookup_choice": [.talk, .background],
        "topic_check": [.talk, .background],
        "lookup in files": [.file],
        "lookup in accounts": [],
        "lookup on the web": [],
        // It reads the user's accounts itself, but gets nothing of what is being said, nor of a file.
        "topic in accounts": [.briefing, .accounts, .web, .earlierNotes],
        "topic on the web": [],
    ]

    nonisolated private static func kind(_ request: AssistantRequest) -> String {
        switch (request.job, request.tools) {
        case (.lookup, .none): "lookup in files"
        case (.lookup, .accounts): "lookup in accounts"
        case (.lookup, .web): "lookup on the web"
        case (.topic, .sideAgent(_, searchesWeb: false)): "topic in accounts"
        case (.topic, .web): "topic on the web"
        // A tool where none belongs has no place in the table.
        case (.briefing, .accounts): "briefing"
        case (_, .none): request.job.rawValue
        default: "\(request.job.rawValue) with tools it shouldn't have"
        }
    }

    /// Replies as each kind of run would, with the word of the place it looked in.
    private final class Fake: Assistant {
        let asked = Mutex<[AssistantRequest]>([])
        let choices = Mutex<[String]>([])
        let topics = Mutex<[String]>([])
        let lookups: Set<LookupKind> = [.accounts, .web]
        let canLookUp = true
        let translatesLines = true

        func count(_ kind: String) -> Int { asked.withLock { $0.count { WholeCallTests.kind($0) == kind } } }

        func stream(_ request: AssistantRequest) -> AsyncThrowingStream<AssistantPart, any Error> {
            asked.withLock { $0.append(request) }
            let kind = WholeCallTests.kind(request)
            let text = switch kind {
            case "notes": #"{"summary":"They talked about TALKZEBRA.","decisions":[],"followUps":[],"memory":["TALKZEBRA came up."]}"#
            case "final_notes": #"{"summary":"They talked about TALKZEBRA.","decisions":[],"actionItems":[]}"#
            case "names": #"{"speakers":[]}"#
            case "hints", "answer": "- Mention the price\n- Ask for a date"
            case "lookup_choice": choices.withLock { $0.isEmpty ? #"{"kind":"none","query":""}"# : $0.removeFirst() }
            case "topic_check": topics.withLock { $0.isEmpty ? #"{"summary":"S","query":"","web":"","cv":false}"# : $0.removeFirst() }
            case "lookup in files": "- The file says FILEBADGER [1]"
            case "lookup in accounts", "briefing": "- \(kind == "briefing" ? "BRIEFOTTER" : "MAILHERON") was agreed [Mail: Offer]"
            case "topic in accounts": "WEB: yes\n- The side agent read MAILHERON twice [Mail: Side]"
            case "lookup on the web", "topic on the web": "- The page says WEBFALCON about \(kind) [example.com]"
            default: "Hello."
            }
            return AsyncThrowingStream {
                if request.jsonSchema == nil { $0.yield(.text(text)) }
                $0.yield(.reply(AssistantReply(text: text, json: request.jsonSchema == nil ? nil : Data(text.utf8), usage: ClaudeUsage(calls: 1))))
                $0.finish()
            }
        }
        func account() async throws -> ClaudeAccount { ClaudeAccount(isLoggedIn: true, email: nil, organization: nil, plan: nil) }
        func prepare(_ request: AssistantRequest) { asked.withLock { $0.append(request) } }  // Its instructions are on a command line too.
        func stopWaiting() {}
        func lookUpTools(timeout: Duration) async throws -> ClaudeCLI.LookUp { .init(tools: ["mcp__claude_ai_Gmail__search_threads"]) }
    }

    @Test func eachSourceReachesOnlyWhatItMay() async throws {
        let fake = Fake()
        let folder = FileManager.default.temporaryDirectory.appending(path: "whole-call-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "offer.txt")
        try "The renewal discount is FILEBADGER percent, for every seat in the building.".write(to: file, atomically: true, encoding: .utf8)

        var configuration = CallNotes.Configuration(language: .english, background: "I wrote NOTEWALRUS.", userName: "Noa", participants: ["Dana Levi"], keepsClaudeReady: true)
        configuration.lookups = [.accounts, .web]
        configuration.files = [try CallFile(reading: file)]
        configuration.hintInterval = .milliseconds(1)
        configuration.earlierCalls = {
            [EarlierCall(title: "PASTLYNX sync", began: Date(timeIntervalSince1970: 1_000_000), people: ["PASTLYNX"], summary: "PASTLYNX summary", decisions: ["PASTLYNX decision"],
                         openItems: ["PASTLYNX item"], transcript: { "Dana: PASTGECKO" })]
        }
        let call = CallNotes(assistant: fake, configuration: configuration)
        (call.lookups.settling, call.lookups.matterWords, call.lookups.matterInterval) = (.milliseconds(1), 5, 0)
        call.start()
        func say(_ speaker: TranscriptLine.Speaker, _ text: String) { call.add(.init(speaker: speaker, time: Date(), text: text)) }
        func rest() async {
            #expect(await eventually { !call.lookups.isBusy && !call.lookups.isFollowing && !call.isUpdatingNotes && !call.isAnswering && !call.isUpdatingHints })
        }

        let briefing = try await Briefing(language: .english, background: call.background, userName: "Noa", participants: ["Dana Levi"]).write(using: call.assistant)
        call.addBriefing(try #require(briefing.text))
        // Twice through everything, so that what the first round found is there when the second one asks.
        for round in 1...2 {
            for kind in ["files", "accounts", "web"] {
                fake.choices.withLock { $0 = [FakeLookups.decide(kind, "renewal discount \(round)")] }
                fake.topics.withLock { $0 = [#"{"summary":"S","query":"Topic \#(round) \#(kind)","why":"w","importance":"main","cv":false,"web":"Company \#(round) \#(kind)"}"#] }
                say(.them, "What did we agree with Dana about the TALKZEBRA discount for renewal \(round) in the \(kind)?")
                await rest()
            }
            call.answerNow("What about the renewal discount?")
            await rest()
            say(.me, "I think the TALKZEBRA discount is one thing we should settle today.")
            await rest()
            await call.updateNotes()
        }
        _ = try await SpeakerNamer(assistant: call.assistant).names(for: [.init(speaker: "Speaker A", time: Date(), text: "I am TALKZEBRA")], participants: ["Dana Levi"])
        _ = try await call.assistant.translate("The TALKZEBRA discount", from: .english, to: .hebrew)
        _ = try await #require(JargonRequest(before: ["We meet TALKZEBRA"], new: [.init(text: "אז הכשל נפל", isHebrew: true)])).ask(call.assistant)
        _ = try await call.finish()

        let asked = fake.asked.withLock { $0 }
        var reached: [String: Set<Source>] = [:]
        for request in asked {
            let kind = Self.kind(request), allowed = Self.allowed[kind]
            #expect(allowed != nil, "There is a new kind of request, \(kind): say above what it may have")
            let found = Set(Source.allCases.filter { request.prompt.contains($0.rawValue) })
            #expect(found.isSubset(of: allowed ?? []), "\(kind) got \(found.subtracting(allowed ?? []).map { "\($0)" }.sorted())")
            reached[kind, default: []].formUnion(found)
            // Others on this Mac can see them.
            #expect(!Source.allCases.contains { request.instructions.contains($0.rawValue) || request.jsonSchema?.contains($0.rawValue) == true }, "The instructions of \(kind)")
        }
        // Without this the test could pass because nothing was asked or found.
        #expect(reached == Self.allowed)
        #expect(call.lookups.shown.flatMap(\.facts).contains { $0.text.contains("FILEBADGER") })
    }
}
