import BaruchBlood
import Foundation

extension Assistant {
    /// One line of a call, or a question, in another language. Only that text is sent: with the lines before it the result was no better.
    public func translate(_ text: String, from: NotesLanguage, to: NotesLanguage) async throws -> String {
        let reply = try await run(Self.request(text, from: from, to: to))
        let translation = LineTranslation.cleaned(reply.text, of: text)
        guard !translation.isEmpty, !LineTranslation.saysMore(reply.text, than: text) else { throw ClaudeError.wrongFormat }
        return translation
    }

    /// Makes the next one come sooner.
    public func prepareToTranslate(from: NotesLanguage, to: NotesLanguage) { prepare(Self.request("", from: from, to: to)) }

    private static func request(_ text: String, from: NotesLanguage, to: NotesLanguage) -> AssistantRequest {
        // Short, because the talk goes on and there is another translator to turn to. Real replies take 1 to 2.6 seconds.
        AssistantRequest(instructions: Prompts.translationInstructions(from: from, to: to), prompt: Prompts.translationPrompt(text, to: to), timeout: .seconds(5), isSmall: true, job: .translation)
    }
}

enum LineTranslation {
    /// Whether the model talked instead of translating, which would look like something said on the call.
    static func saysMore(_ reply: String, than original: String) -> Bool {
        CoreFunction.translationSaysMore.ask {
            $0.put(reply)
            $0.put(original)
        } read: { try $0.bool() } orSwift: { LineTranslationInSwift.saysMore(reply, than: original) }
    }

    /// Without what the model puts around it: the tags of the prompt, and quotation marks that weren't in the original.
    static func cleaned(_ reply: String, of original: String) -> String {
        CoreFunction.translation.ask(room: reply.utf8.count + 16) {
            $0.put(reply)
            $0.put(original)
        } read: { try $0.text() } orSwift: { LineTranslationInSwift.cleaned(reply, of: original) }
    }
}
