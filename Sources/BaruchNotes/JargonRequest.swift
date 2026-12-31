import BaruchBlood

/// Asks a small model about the tech words in a few lines of a call: those that sounds alone don't tell, such as הכשל for ה-cache. It only proposes,
/// and jargon_check.blood takes what sounds like what was heard.
package struct JargonRequest: Sendable {
    package let lines: [BloodJargonCheck.Line]
    private let request: AssistantRequest

    /// `before` is only so that it is clear what the talk is about. Nil if the core fails.
    package init?(before: [String], new lines: [BloodJargonCheck.Line]) {
        let instructions = Prompts.jargonInstructions(), prompt = Prompts.jargonPrompt(before: before, new: lines.map(\.text))
        guard !instructions.isEmpty, !prompt.isEmpty, !lines.isEmpty else { return nil }
        self.lines = lines
        request = AssistantRequest(instructions: instructions, prompt: prompt, timeout: .seconds(20), isSmall: true, job: .jargon)
    }

    /// Each line as it is put right, and nil where nothing changes.
    package func ask(_ assistant: any Assistant) async throws -> [String?] {
        BloodJargonCheck.putRight(lines, reply: try await assistant.run(request).text)
    }
}
