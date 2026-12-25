import Testing
@testable import BaruchNotes

struct RenamingTests {
    @Test(arguments: [
        ("Speaker 2", "Dana", "Speaker 2 will ask Speaker 20. (Speaker 2's list)", "Dana will ask Speaker 20. (Dana's list)"),
        ("Will", "Bill", "Will will do it, not Willy", "Bill will do it, not Willy"),
        ("Dana", "Dana Levi", "Dana and Dana Levi", "Dana Levi and Dana Levi"),
        ("Dana", "Dina", "Dana, Dana Cohen, Dana", "Dina, Dana Cohen, Dina"),
        ("דנה", "דינה", "דנה תשלח לדנה ולדנה, ודנה תאשר. ירדנה לא.", "דינה תשלח לדינה ולדינה, ודינה תאשר. ירדנה לא."),
        ("רון", "רן", "שרון ורון", "שרון ורן"),
        ("田中", "中田", "田中さんは田中です", "中田さんは中田です"),
        ("Speaker 2", "Dana", "Speaker 2が送る", "Danaが送る"),
        ("Dana", "$1\\", "Dana", "$1\\"),
        ("", "Dana", "Hi", "Hi"),
    ])
    func onlyThatPersonChanges(was: String, name: String, text: String, expected: String) {
        #expect(Renaming(was: was, name: name, others: ["Dana Cohen", "Omar"]).applied(to: text) == expected)
    }

    @Test @MainActor func theNotesBeingWrittenGetTheNameToo() async throws {
        let fake = try FakeClaude(FakeClaude.result(json: #"{"summary":"Speaker 2 agreed","decisions":["Speaker 2 pays"],"followUps":[]}"#))
        let notes = CallNotes(assistant: fake.cli, configuration: .init(language: .english, background: "", interval: .seconds(60)))
        notes.add(.init(speaker: .them, time: .now, text: "I agree", name: "Speaker 2"))
        let update = Task { await notes.updateNotes() }
        while !notes.isUpdatingNotes { await Task.yield() }
        notes.rename(.init(was: "Speaker 2", name: "Dana"))
        await update.value
        #expect(notes.notes.summary == "Dana agreed" && notes.notes.decisions == ["Dana pays"])
        notes.rename(.init(was: "Dana", name: "Dina"))
        #expect(notes.notes.summary == "Dina agreed")
    }
}
