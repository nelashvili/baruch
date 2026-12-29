import Foundation
import Testing
@testable import BaruchNotes

/// One update of the live notes from each model, through the real program, about a made-up call. Whether it works, not how well.
/// Runs only from Tests/model-check.sh, and uses a little of your plan.
@MainActor
struct ModelCheck {
    private nonisolated static let provider = ProcessInfo.processInfo.environment["BARUCH_MODELS_PROVIDER"].flatMap(ClaudeCLI.Provider.init)

    @Test(.enabled(if: provider != nil), .timeLimit(.minutes(20))) func everyModelWritesNotes() async throws {
        let provider = try #require(Self.provider)
        var cli = try await ClaudeCLI.find(provider: provider)
        guard try await cli.account().isLoggedIn else { throw ClaudeError.notLoggedIn }
        cli.onMissingModel = { missing in Issue.record("\(missing) isn't there") }
        let listed = await cli.listModels()
        print("MODELS \(provider.rawValue) lists \(listed.map { $0.map(\.id).description } ?? "nothing")")
        let named = (ProcessInfo.processInfo.environment["BARUCH_MODELS"] ?? "").split(separator: ",").map(String.init)
        for model in named.isEmpty ? (listed ?? provider.knownModels).map(\.id) : named {
            cli.model = model
            var configuration = CallNotes.Configuration(language: .english, background: "", userName: "Dana", participants: [])
            (configuration.keepsClaudeReady, configuration.answersAutomatically) = (false, false)
            let call = CallNotes(assistant: cli, configuration: configuration)
            for line in TranscriptLine.parse("[10:00:00] Them: The beta had 340 users. Shall we launch on Monday?\n[10:00:08] Me: Yes, Monday it is.") { call.add(line) }
            await call.updateNotes()
            print("MODEL \(model): \(call.notesError.map { "FAILED \($0)" } ?? "\(call.notes)")")
            #expect(call.notesError == nil && !call.notes.summary.isEmpty && !call.notes.summary.contains("decisions:"), "\(model)")
            if case .usageLimit = call.notesError { throw ClaudeError.usageLimit(resetsAt: nil) }
        }
    }
}
