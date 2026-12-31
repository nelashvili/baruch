#if os(macOS)
import Foundation
import FoundationModels

/// Apple's model, which comes with Apple Intelligence and runs on this Mac. Apple's larger one, which runs on its servers, is another
/// class (`PrivateCloudComputeLanguageModel`) that Baruch never uses: `SystemLanguageModel` has no way to it.
package struct AppleNotes: LocalModel {
    package init() {}
    package var isApples: Bool { true }

    /// Why it can't be used, as a sentence. Nil if it can.
    package static var problem: String? {
        switch SystemLanguageModel.default.availability {
        case .available: nil
        case .unavailable(.deviceNotEligible): String(localized: "This Mac can't run Apple Intelligence.")
        case .unavailable(.appleIntelligenceNotEnabled): String(localized: "Apple Intelligence is off. You can turn it on in System Settings.")
        case .unavailable(.modelNotReady): String(localized: "macOS is still downloading Apple Intelligence. That can take a while.")
        case .unavailable: String(localized: "Apple Intelligence isn't available on this Mac.")
        }
    }

    /// It has room for 4,096 tokens, with the instructions and the answer in it. 1,000 characters take about 183 in English and 449 in Hebrew.
    package func limits(takesMoreRoom: Bool) -> PrivateNotes.Limits {
        takesMoreRoom ? .init(part: 3_500, merge: 4_000, background: 800) : .init(part: 4_800, merge: 8_000, background: 2_000)
    }

    @Generable struct Part { var points: [String], decisions: [String], tasks: [String] }
    @Generable struct Item { var task: String, owner: String?, due: String? }
    @Generable struct Final { var title: String, summary: [String], decisions: [String], actionItems: [Item] }

    package func write(_ request: LocalRequest) async throws -> Data {
        if let problem = Self.problem { throw ClaudeError.failed(problem, .noModel) }
        // Made for text that is given to it, as here. It would refuse a call about an illness otherwise.
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        let session = LanguageModelSession(model: model, instructions: request.instructions)
        let options = request.attempt == 0 ? GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 1_000)
            : GenerationOptions(samplingMode: .random(probabilityThreshold: 0.95, seed: UInt64(request.attempt)), temperature: request.temperature, maximumResponseTokens: 1_000)
        do {
            let content = switch request.kind {
            case .part: try await session.respond(to: request.prompt, generating: Part.self, options: options).rawContent
            case .final: try await session.respond(to: request.prompt, generating: Final.self, options: options).rawContent
            }
            return Data(content.jsonString.utf8)
        } catch {
            try Task.checkCancellation()
            throw ClaudeError.failed(String(localized: "Apple's model couldn't write them: \(error.localizedDescription)"), .noAnswer)
        }
    }

    package func end() async {}
}
#endif
