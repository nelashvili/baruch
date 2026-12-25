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
    private static let unnamed = ""
    /// Voices that have a name from the user.
    private(set) var voices: [Key: String] = [:]

    var isEmpty: Bool { pinned.isEmpty && byFound.isEmpty }

    func has(_ line: UUID) -> Bool { pinned[line] != nil }

    /// `found` is what `SpeakerLabels` says, and `shown` what is on screen. `was` nil is plain "Them". False when nobody is
    /// shown by that name.
    mutating func rename(_ was: String?, to name: String, lines: [SpeakerLabels.LineFacts], found: [UUID: String], shown: [UUID: String],
                         microphoneOnly: Bool) -> Bool {
        func isMeant(_ line: SpeakerLabels.LineFacts) -> Bool {
            shown[line.id] == was && (was != nil || line.side == .them && !microphoneOnly)
        }
        let meant = lines.filter(isMeant)
        guard !meant.isEmpty else { return false }
        for (key, given) in byFound where given == was { byFound[key] = name }
        // "Someone" is nobody in particular: the next line under it can be anyone's.
        if was != BaruchNotes.TranscriptLine.someone, meant.contains(where: { found[$0.id] == was }) { byFound[was ?? Self.unnamed] = name }
        for line in lines where line.isFinal {
            if isMeant(line) {
                pinned[line.id] = name
                others.remove(line.id)
            } else if pinned[line.id] == nil {
                others.insert(line.id)
            }
        }
        return true
    }

    /// What each line is shown as. The lines are in the order they were said.
    mutating func apply(to found: [UUID: String], lines: [SpeakerLabels.LineFacts], microphoneOnly: Bool) -> [UUID: String] {
        guard !isEmpty else { return found }
        voices = claimed(lines)
        var shown = found, heard: Set<Key> = []
        for line in lines {
            let key = line.voice.map { Key(side: line.side, voice: $0) }
            if line.side == .them, let key { heard.insert(key) }
            if let name = pinned[line.id] {
                shown[line.id] = name
            } else if let was = found[line.id] {
                shown[line.id] = byFound[was] ?? key.flatMap { voices[$0] } ?? was
            } else if let name = key.flatMap({ voices[$0] }) {
                shown[line.id] = name
            } else if !microphoneOnly, line.side == .them, heard.count <= 1, let name = byFound[Self.unnamed] {
                // As long as only one person was heard there. Once the voice is known the name is its own, also when others join.
                shown[line.id] = name
                if key != nil, line.isFinal { pinned[line.id] = name }
            }
        }
        return shown
    }

    /// The voices whose lines nearly all have one name from the user. Two people can sound alike and share one.
    private func claimed(_ lines: [SpeakerLabels.LineFacts]) -> [Key: String] {
        var names: [Key: [String: Int]] = [:], rest: [Key: Int] = [:]
        for line in lines {
            guard let voice = line.voice else { continue }
            let key = Key(side: line.side, voice: voice)
            if let name = pinned[line.id] { names[key, default: [:]][name, default: 0] += 1 }
            else if others.contains(line.id) { rest[key, default: 0] += 1 }
        }
        return names.reduce(into: [:]) { result, voice in
            let total = voice.value.values.reduce(0, +) + rest[voice.key, default: 0]
            if let top = voice.value.max(by: { $0.value < $1.value }), Double(top.value) >= 0.8 * Double(total) { result[voice.key] = top.key }
        }
    }
}
