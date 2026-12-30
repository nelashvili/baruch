import BaruchBlood
import BaruchNotes
import BaruchUI
import Foundation

/// The names the user gave speakers during a call. They win over whatever `SpeakerLabels` finds, then and later.
///
/// Every line that had the old name keeps the new one. Later lines get it when they are in the voice of those lines, or would
/// have had the old name again.
struct GivenNames {
    typealias Key = SpeakerLabels.Key
    /// What a line of the other side is shown under when nobody has a name for it.
    static var them: String { BaruchUI.TranscriptLine.unnamed }

    private var pinned: [UUID: String] = [:]
    /// Lines that had another name while someone was renamed, so their voice isn't only that person's.
    private var others: Set<UUID> = []
    /// By the name found for a line. `unnamed` stands for plain "Them".
    private var byFound: [String: String] = [:]
    static let unnamed = ""
    /// Voices that have a name from the user.
    private(set) var voices: [Key: String] = [:]

    var isEmpty: Bool { pinned.isEmpty && byFound.isEmpty }

    func has(_ line: UUID) -> Bool { pinned[line] != nil }

    /// `found` is what `SpeakerLabels` says, and `shown` what is on screen. `was` nil is plain "Them". False when nobody is
    /// shown by that name.
    mutating func rename(_ was: String?, to name: String, lines: [SpeakerLabels.LineFacts], found: [UUID: String], shown: [UUID: String],
                         microphoneOnly: Bool) -> Bool {
        let given = self
        let renamed: GivenNames? = CoreFunction.renameGiven.ask(room: 1024 + lines.count) {
            $0.put(was)
            $0.put(name)
            $0.put(BaruchNotes.TranscriptLine.someone)
            given.put(lines, found, in: &$0)
            $0.put(lines) { $0.put(shown[$1.id]) }
            given.putByFound(in: &$0)
            $0.put(microphoneOnly)
        } read: {
            try $0.optional {
                var renamed = given
                renamed.byFound = try Dictionary($0.list { (try $0.optional { try $0.text() } ?? Self.unnamed, try $0.text()) }) { first, _ in first }
                let changes = try $0.list { try $0.count() }
                guard changes.count == lines.count else { throw CoreError.unreadable }
                for (line, change) in zip(lines, changes) {
                    switch change {
                    case 1:
                        renamed.pinned[line.id] = name
                        renamed.others.remove(line.id)
                    case 2: renamed.others.insert(line.id)
                    default: break
                    }
                }
                return renamed
            }
        } orSwift: {
            var swift = given.inSwift
            return swift.rename(was, to: name, lines: lines, found: found, shown: shown, microphoneOnly: microphoneOnly) ? GivenNames(swift) : nil
        }
        guard let renamed else { return false }
        self = renamed
        return true
    }

    /// What each line is shown as. The lines are in the order they were said.
    mutating func apply(to found: [UUID: String], lines: [SpeakerLabels.LineFacts], microphoneOnly: Bool) -> [UUID: String] {
        guard !isEmpty else { return found }
        let given = self
        let shown: [UUID: String]
        (self, shown) = CoreFunction.applyGiven.ask(room: 1024 + 32 * lines.count) {
            given.put(lines, found, in: &$0)
            given.putByFound(in: &$0)
            $0.put(microphoneOnly)
        } read: {
            var (now, shown) = (given, found)
            let names = try $0.list { try $0.optional { try $0.text() } }
            guard names.count == lines.count else { throw CoreError.unreadable }
            for (line, name) in zip(lines, names) { if let name { shown[line.id] = name } }
            for line in try $0.list({ try $0.place(in: lines) }) { now.pinned[line.id] = shown[line.id] }
            now.voices = try Dictionary($0.list { (try $0.key(), try $0.text()) }) { first, _ in first }
            return (now, shown)
        } orSwift: {
            var swift = given.inSwift
            let shown = swift.apply(to: found, lines: lines, microphoneOnly: microphoneOnly)
            return (GivenNames(swift), shown)
        }
        return shown
    }

    // MARK: To the core, as given_names.blood has it

    private func put(_ lines: [SpeakerLabels.LineFacts], _ found: [UUID: String], in packer: inout Packer) {
        packer.put(lines) { packer, line in
            packer.put(line.side)
            packer.put(line.voice)
            packer.put(line.isFinal)
            packer.put(found[line.id])
            packer.put(pinned[line.id])
            packer.put(others.contains(line.id))
        }
    }

    private func putByFound(in packer: inout Packer) {
        packer.put(byFound) { packer, given in
            packer.put(given.key == Self.unnamed ? nil : given.key)
            packer.put(given.value)
        }
    }

    private var inSwift: GivenNamesInSwift { .init(pinned: pinned, others: others, byFound: byFound, voices: voices) }
}

private extension GivenNames {
    init(_ swift: GivenNamesInSwift) { (pinned, others, byFound, voices) = (swift.pinned, swift.others, swift.byFound, swift.voices) }
}
