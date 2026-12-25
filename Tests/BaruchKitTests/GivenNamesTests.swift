import BaruchNotes
import Foundation
import Testing
@testable import BaruchKit

/// Names the user typed, against the ones found by voice, tile and talk.
struct GivenNamesTests {
    private typealias Facts = SpeakerLabels.LineFacts
    private var given = GivenNames()

    private func line(_ voice: Int?, _ side: SpeakerLabels.Side = .them, final: Bool = true) -> Facts {
        var line = Facts(id: UUID(), side: side, voice: voice)
        line.isFinal = final
        return line
    }

    private mutating func shown(_ lines: [Facts], _ found: [String?], microphoneOnly: Bool = false) -> [String?] {
        let names = given.apply(to: dictionary(lines, found), lines: lines, microphoneOnly: microphoneOnly)
        return lines.map { names[$0.id] }
    }

    private func dictionary(_ lines: [Facts], _ names: [String?]) -> [UUID: String] {
        Dictionary(uniqueKeysWithValues: zip(lines, names).compactMap { line, name in name.map { (line.id, $0) } })
    }

    private mutating func rename(_ was: String?, _ name: String, _ lines: [Facts], _ found: [String?], microphoneOnly: Bool = false) -> Bool {
        let names = dictionary(lines, found), now = given.apply(to: names, lines: lines, microphoneOnly: microphoneOnly)
        return given.rename(was, to: name, lines: lines, found: names, shown: now, microphoneOnly: microphoneOnly)
    }

    @Test mutating func aNameFoundLaterForTheVoiceChangesNothing() {
        var lines = [line(1), line(2), line(1)]
        #expect(rename("Speaker 2", "Dana", lines, ["Speaker 2", "Speaker 3", "Speaker 2"]))
        lines.append(line(1))
        #expect(shown(lines, ["Speaker 2", "Speaker 3", "Speaker 2", "Speaker 2"]) == ["Dana", "Speaker 3", "Dana", "Dana"])
        // From the talk, then from a tile.
        #expect(shown(lines, ["Omar", "Speaker 3", "Omar", "Omar"]) == ["Dana", "Speaker 3", "Dana", "Dana"])
        #expect(shown(lines, ["D. L.", "Rafi", "Omar", "D. L."]) == ["Dana", "Rafi", "Dana", "Dana"])
        #expect(given.voices == [.init(side: .them, voice: 1): "Dana"])
        // And again, by the name on screen.
        #expect(rename("Dana", "Dina", lines, ["D. L.", "Rafi", "Omar", "D. L."]))
        lines.append(line(1))
        #expect(shown(lines, ["Speaker 2", "Rafi", "Omar", nil, "Omar"]) == ["Dina", "Rafi", "Dina", "Dina", "Dina"])
        #expect(!rename("Dana", "Lea", lines, ["Speaker 2", "Rafi", "Omar", nil, "Omar"]))
    }

    @Test mutating func twoPeopleWhoSoundAlikeStayTwo() {
        var lines = [line(1), line(1), line(1), line(1)]
        #expect(rename("Dana", "Dina", lines, ["Dana", "Omar", "Dana", "Omar"]))
        lines += [line(1), line(1)]
        #expect(shown(lines, ["Dana", "Omar", "Dana", "Omar", "Omar", "Dana"]) == ["Dina", "Omar", "Dina", "Omar", "Omar", "Dina"])
    }

    @Test mutating func swappedNamesEndUpRight() {
        let lines = [line(1), line(2)], found = ["Speaker 2", "Speaker 3"]
        for (was, name) in [("Speaker 2", "Dana"), ("Speaker 3", "Omar"), ("Dana", "x"), ("Omar", "Dana"), ("x", "Omar")] {
            #expect(rename(was, name, lines, found))
        }
        #expect(shown(lines + [line(1), line(2)], found + found) == ["Omar", "Dana", "Omar", "Dana"])
    }

    @Test mutating func theOnlyOtherPersonKeepsTheNameWhenSomeoneJoins() {
        var lines = [line(nil), line(nil, .me)]
        #expect(rename(nil, "Dana", lines, [nil, nil]))
        lines.append(line(1))
        #expect(shown(lines, [nil, nil, nil]) == ["Dana", nil, "Dana"])
        lines += [line(2), line(1), line(nil)]
        #expect(shown(lines, [nil, nil, "Speaker 2", "Speaker 3", "Speaker 2", nil]) == ["Dana", nil, "Dana", "Speaker 3", "Dana", nil])
    }

    @Test mutating func someoneIsNobodyInParticular() {
        let someone = BaruchNotes.TranscriptLine.someone
        let lines = [line(nil, .me), line(3, .me)]
        #expect(rename(someone, "Dana", lines, [someone, nil], microphoneOnly: true))
        #expect(shown(lines + [line(nil, .me)], [someone, nil, someone], microphoneOnly: true) == ["Dana", nil, someone])
        #expect(!rename(nil, "Dana", [line(3, .me)], [nil], microphoneOnly: true))  // The user.
    }
}
