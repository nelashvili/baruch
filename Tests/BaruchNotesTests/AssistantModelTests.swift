import Foundation
import Synchronization
import Testing
@testable import BaruchNotes

struct AssistantModelTests {
    private func request(_ job: RequestJob = .notes, _ edit: (inout AssistantRequest) -> Void = { _ in }) -> AssistantRequest {
        var request = AssistantRequest(instructions: "Answer", prompt: "Hello", job: job)
        edit(&request)
        return request
    }

    @Test func eachProgramHasAMediumDefault() {
        let defaults = [ClaudeCLI.Provider.claude, .codex, .agy, .copilot].map { ClaudeCLI(executable: URL(filePath: "/nowhere"), provider: $0).model }
        #expect(defaults == ["claude-sonnet-5-6", "gpt-6.2-sol", "gemini-4-neon", "gpt-6-luna"])
    }

    @Test func theChoiceIsForAllButTheSmallJobs() {
        let cli = ClaudeCLI(executable: URL(filePath: "/nowhere"), model: "claude-opus-5-6")
        for job in [RequestJob.notes, .answer, .hints, .names, .finalNotes, .briefing, .lookup] { #expect(cli.model(for: request(job)) == "claude-opus-5-6") }
        #expect(cli.model(for: request(.translation) { $0.isSmall = true }) == "haiku")
        #expect(cli.model(for: request(.topicCheck) { $0.isAboutCall = true }) == "sonnet")
        #expect(cli.model(for: request(.topic) { $0.tools = .sideAgent(.init(), searchesWeb: true) }) == "sonnet")
        // The others have no small model set.
        let codex = ClaudeCLI(executable: URL(filePath: "/nowhere"), provider: .codex, model: "gpt-6.3-astra")
        #expect(codex.model(for: request(.lookupChoice) { $0.isSmall = true }) == "gpt-6.3-astra")
    }

    @Test func aChoiceStaysWithItsKind() {
        let list = AssistantModel.newest([.init("gpt-6.2-astra", "old"), .init("gpt-7-astra", "new"), .init("gpt-6.10-sol", "Sol"), .init("gpt-6.2-sol", "old")])
        #expect(list.map(\.id) == ["gpt-7-astra", "gpt-6.10-sol"])
        let codex = ClaudeCLI.Provider.codex
        #expect(codex.model(for: "gpt-6.3-astra", in: list) == (list[0], false))
        #expect(codex.model(for: nil, in: list) == (list[1], false))
        #expect(codex.model(for: "gpt-6-luna", in: list) == (list[1], true))
        // Copilot Free has no Luna. There the choice is Copilot's own.
        let copilot = ClaudeCLI.Provider.copilot
        #expect(copilot.model(for: nil, in: copilot.knownModels.filter { $0.id != "gpt-6-luna" }).model.id == "auto")
    }

    @Test func readsTheListsOfThePrograms() async throws {
        let codex = try FakeClaude(#"""
            [ "$1 $2" = "debug models" ] || exit 2
            echo '{"models":[{"slug":"gpt-6.3-astra","display_name":"GPT-6.3-Astra","visibility":"list"},{"slug":"gpt-6.2-astra","visibility":"list"},'
            echo '{"slug":"gpt-6.2-sol","display_name":"GPT-6.2-Sol","visibility":"list"},{"slug":"gpt-reserve","visibility":"hide"}]}'
            """#)
        #expect(await ClaudeCLI(executable: codex.cli.executable, provider: .codex).listModels() == [.init("gpt-6.3-astra", "GPT-6.3-Astra"), .init("gpt-6.2-sol", "GPT-6.2-Sol")])
        let agy = try FakeClaude(#"""
            [ "$*" = models ] || exit 2
            echo 'Fetching available models...'
            for e in high xhigh medium low; do printf 'gemini-4-neon-%s\tGemini Neon (%s)\n' $e $(echo $e | sed 's/low/Low/'); done
            printf 'gemini-pro-orchestrator\tOrchestrator (Carbon)\ngemini-5-half-low\tHalf (Low)\n'
            for e in low medium high; do printf 'claude-opus-5-5-%s\tClaude Opus 5.5\n' $e; done
            """#)
        #expect(await ClaudeCLI(executable: agy.cli.executable, provider: .agy).listModels() == [.init("gemini-4-neon", "Gemini Neon")])
    }

    @Test func aProgramThatListsNothingIsNotWaitedFor() async throws {
        for script in ["exit 1", "echo nonsense", "sleep 20"] {
            let fake = try FakeClaude(script), started = ContinuousClock.now
            #expect(await ClaudeCLI(executable: fake.cli.executable, provider: .agy).listModels(timeout: .seconds(2)) == nil)
            #expect(ContinuousClock.now - started < .seconds(10))
        }
    }

    /// Both are on their way with it before the first fails.
    @Test func twoThatMissAModelAtOnceBlameOnlyThatOne() async throws {
        let failure = FakeClaude.failure("There's an issue with the selected model (gone-2). It may not exist or you may not have access to it.")
        let fake = try FakeClaude("""
            if grep -qx gone-2 "$folder/run$n/arguments"; then
            touch "$folder/asked$n"
            while [ "$(ls "$folder" | grep -c asked)" -lt 2 ]; do sleep 0.02; done
            [ $n = 1 ] || sleep 0.5
            \(failure)
            fi
            \(FakeClaude.result("Hi"))
            """)
        var cli = ClaudeCLI(executable: fake.cli.executable, model: "gone-2", environment: ["HOME": "/nowhere"])
        let told = Told()
        cli.onMissingModel = { model in told.models.withLock { $0.append(model) } }
        let ready = cli
        async let one = ready.run(request()), other = ready.run(request())
        #expect(try await [one.text, other.text] == ["Hi", "Hi"])
        #expect(told.models.withLock { $0 } == ["gone-2"])
        #expect(cli.model(for: request()) == ClaudeCLI.Provider.claude.defaultModel.id)
    }

    /// As the real programs say it.
    @Test(arguments: [
        (ClaudeCLI.Provider.claude, FakeClaude.failure("There's an issue with the selected model (gone-1). It may not exist or you may not have access to it."), FakeClaude.result("Hi")),
        (.codex, #"echo '{"type":"turn.failed","error":{"message":"The '"'gone-1'"' model is not supported when using Codex with a ChatGPT account."}}'; exit 1"#,
         #"echo '{"type":"item.completed","item":{"type":"agent_message","text":"Hi"}}'"#),
        (.codex, #"echo '{"type":"turn.failed","error":{"message":"The '"'gone-1'"' model requires a newer version of Codex. Please upgrade to the latest app or CLI and try again."}}'; exit 1"#,
         #"echo '{"type":"item.completed","item":{"type":"agent_message","text":"Hi"}}'"#),
        (.agy, #"echo '{"event":"result","result":{"status":"ERROR","response":"","error":"invalid model selection (--model \"gone-1\")"}}'; exit 1"#,
         #"echo '{"event":"result","result":{"status":"SUCCESS","response":"Hi"}}'"#),
    ]) func aMissingModelFallsBackToTheDefaultAndIsToldOnce(provider: ClaudeCLI.Provider, failure: String, answer: String) async throws {
        let fake = try FakeClaude("[ \"$1\" = features ] && echo shell_tool && echo apps && exit\nif grep -qx gone-1 \"$folder/run$n/arguments\"; then\n\(failure)\nfi\n\(answer)")
        var cli = ClaudeCLI(executable: fake.cli.executable, provider: provider, model: "gone-1", environment: ["HOME": "/nowhere"])
        let told = Told()
        cli.onMissingModel = { model in told.models.withLock { $0.append(model) } }
        #expect(try await cli.run(request()).text == "Hi")
        #expect(try await cli.run(request()).text == "Hi")
        #expect(told.models.withLock { $0 } == ["gone-1"])
        let asked = (1...fake.runs).map { fake.saved("arguments", run: $0).split(separator: "\n") }.compactMap { all in all.firstIndex(of: "--model").map { String(all[$0 + 1]) } }
        #expect(asked == ["gone-1", provider.defaultModel.id, provider.defaultModel.id])
    }
    private final class Told: Sendable { let models = Mutex<[String]>([]) }

    /// Before Baruch chose, both used a model of their own, and an account without the default still can.
    @Test func withoutTheDefaultTheProgramChooses() async throws {
        let fake = try FakeClaude(#"""
            if grep -qx -- --model "$folder/run$n/arguments"; then echo '{"event":"result","result":{"status":"ERROR","response":"","error":"invalid model selection"}}'; exit 1; fi
            echo '{"event":"result","result":{"status":"SUCCESS","response":"Hi"}}'
            """#)
        #expect(try await ClaudeCLI(executable: fake.cli.executable, provider: .agy, environment: ["HOME": "/nowhere"]).run(request()).text == "Hi")
    }

    @Test func listingModelsIsAllThatNeedsNoLock() {
        #expect(ClaudeCLI.isLimitedCodex(["debug", "models"]) && !ClaudeCLI.isLimitedCodex(["debug", "app-server"]) && !ClaudeCLI.isLimitedCodex(["debug", "models", "-c", "x=1"]))
        let folder = URL(filePath: "/nowhere")
        #expect(ClaudeCLI.isLimitedAgy(["models"], in: folder) && !ClaudeCLI.isLimitedAgy(["models", "-p", "x"], in: folder))
    }
}
