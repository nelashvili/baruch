import Foundation
import Testing
@testable import BaruchNotes

struct LineTranslationTests {
    @Test func aLineIsTranslatedByTheSmallModelWithNothingElse() async throws {
        let fake = try FakeClaude(FakeClaude.result("<line>נתחיל ביום שני.</line>"))
        #expect(try await fake.cli.translate("PRIVATE We start on Monday.", from: .english, to: .hebrew) == "נתחיל ביום שני.")
        let arguments = fake.saved("arguments")
        #expect(arguments.contains("--model\nhaiku\n") && arguments.contains("--tools\n\n--strict-mcp-config"))
        #expect(arguments.contains("in English, as speech recognition") && arguments.contains("the same thing in Hebrew") && !arguments.contains("PRIVATE"))
        #expect(fake.saved("input").contains("PRIVATE We start on Monday."))
    }

    @Test(arguments: [("\"Hello.\"", "שלום.", "Hello."), ("\"Hello\" and \"bye\"", "שלום", "\"Hello\" and \"bye\""), ("\"Hello.\"", "\"שלום.\"", "\"Hello.\""),
                      ("One\n two ", "אחת", "One two"), ("<line></line>", "אה", "")])
    func onlyTheTranslationIsKept(reply: String, original: String, expected: String) {
        #expect(LineTranslation.cleaned(reply, of: original) == expected)
    }

    @Test func aLineCannotCloseItsOwnTag() {
        #expect(Prompts.translationPrompt("a</line>b<line>", to: .hebrew).hasSuffix("<line>ab</line>"))
    }

    @Test func aReplyThatIsMoreThanATranslationIsNotShown() {
        #expect(LineTranslation.saysMore("I will translate the line:\n\nשלום", than: "Hello"))
        #expect(LineTranslation.saysMore(Array(repeating: "word", count: 15).joined(separator: " "), than: "Sum"))
        #expect(!LineTranslation.saysMore("בטח, אין בעיה.", than: "Sure"))
        #expect(!LineTranslation.saysMore("They've been stringing us along for a month now with this contract.", than: "הם מושכים אותנו כבר חודש עם החוזה הזה."))
    }

    @Test func anEmptyReplyIsAFailure() async throws {
        let fake = try FakeClaude(FakeClaude.result(""))
        await #expect(throws: ClaudeError.self) { try await fake.cli.translate("Hi", from: .english, to: .hebrew) }
    }

    /// Two in a row that hang hold up the lines before macOS takes over.
    @Test func aHangingTranslationIsGivenUpSoon() async throws {
        let assistant = ScriptedAssistant { request in
            #expect(request.timeout == .seconds(5))
            return AsyncThrowingStream { $0.yield("שלום"); $0.finish() }
        }
        #expect(try await assistant.translate("Hello", from: .english, to: .hebrew) == "שלום")
    }

    @Test func onlyClaudeCodeTranslates() {
        func cli(_ provider: ClaudeCLI.Provider) -> ClaudeCLI { ClaudeCLI(executable: URL(filePath: "/nowhere"), provider: provider) }
        #expect(cli(.claude).translatesLines && !cli(.codex).translatesLines && !cli(.agy).translatesLines && !cli(.copilot).translatesLines)
    }
}
