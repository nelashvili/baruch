import Foundation
import Testing
@testable import BaruchUI

/// What the field for a speaker's name makes of what is typed.
struct NameEntryTests {
    @Test(arguments: [
        ("Dana  Levi ", NameEntry.new("Dana Levi")), (" maya", .joins("Maya")), ("speaker 2", .new("speaker 2")), ("Speaker 2 ", .same),
        ("", .empty), (" \n", .empty), ("me", .reserved("me")), ("Them", .reserved("Them")), ("someone", .reserved("someone")),
    ])
    func aNameIsNewTakenOrNotAllowed(typed: String, expected: NameEntry) {
        #expect(NameEntry(typed, was: "Speaker 2", others: ["Maya", "Omar"]) == expected)
    }

    @Test func onlyNamesThatAreNobodysAskForOne() {
        func line(_ speaker: String?, _ side: Side = .them) -> TranscriptLine { .init(side: side, time: .now, text: "", speaker: speaker) }
        for name in ["Speaker 2", "Speaker 12 · Board Room", "Someone", nil] { #expect(line(name).isUnnamed) }
        for name in ["Dana", "Dana · Room 2", "Agent 7", ""] { #expect(!line(name).isUnnamed) }
        #expect(!line(nil, .me).isUnnamed && line("Speaker 3", .me).isUnnamed)
    }
}
