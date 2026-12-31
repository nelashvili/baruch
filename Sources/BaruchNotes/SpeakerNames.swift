import BaruchBlood
import Foundation

/// A transcript line whose speaker is known only by a label: "Me" for the user, or a voice such as "Speaker A".
/// All lines with the same label come from the same person.
public struct LabeledLine: Equatable, Sendable, Codable {
    public var speaker: String
    public var time: Date
    public var text: String

    public init(speaker: String, time: Date, text: String) {
        self.speaker = speaker
        self.time = time
        self.text = text
    }
}

/// The name found for one voice, and the lines that show it.
public struct SpeakerName: Equatable, Sendable, Codable {
    public struct Evidence: Equatable, Sendable, Codable {
        public enum Kind: String, Sendable, Codable, CaseIterable {
            /// The voice gave its own name.
            case introduced
            /// Someone said the name to address a person, and this voice answered.
            case calledNext = "called_next"
            /// Someone replied to this voice by name, as in "thanks, Dana".
            case namedAfter = "named_after"
        }

        public var kind: Kind
        /// Index of the line where the name is said.
        public var line: Int
        /// The name as written in that line.
        public var said: String
    }

    public var label: String
    public var name: String
    public var evidence: [Evidence]
}

/// Works out who each voice is from what was said: self-introductions, and people addressing each other by name.
/// Leaves a voice unnamed unless the evidence is clear, because a wrong name is worse than none.
public struct SpeakerNamer: Sendable {
    public static let me = "Me"

    private let assistant: any Assistant

    public init(assistant: any Assistant) { self.assistant = assistant }

    /// Names the labels it can. `participants` are the other people expected on the call; a name not among them
    /// is used only when that voice introduced itself. `guests` were invited and may not have come, so they are only for names that were
    /// said just so.
    public func names(for lines: [LabeledLine], participants: [String], guests: [String] = [], userName: String = "",
                      language: NotesLanguage = .english) async throws -> (names: [SpeakerName], usage: ClaudeUsage) {
        let proposed = try await propose(for: lines, participants: participants + guests, userName: userName, language: language)
        return (Self.check(proposed.names, lines: lines, participants: participants, guests: guests, userName: userName), proposed.usage)
    }

    /// What Claude proposes, before `check`.
    public func propose(for lines: [LabeledLine], participants: [String], userName: String = "",
                        language: NotesLanguage = .english) async throws -> (names: [SpeakerName], usage: ClaudeUsage) {
        guard lines.contains(where: { $0.speaker != Self.me }) else { return ([], ClaudeUsage()) }
        let reply = try await assistant.run(AssistantRequest(
            instructions: Prompts.speakerInstructions(language),
            prompt: Prompts.speakerPrompt(userName: userName, participants: participants, lines: lines),
            jsonSchema: Prompts.speakerSchema, effort: .medium, timeout: .seconds(300), job: .names))
        guard let json = reply.json, let answer = try? JSONDecoder().decode(Answer.self, from: json) else {
            throw ClaudeError.wrongFormat
        }
        return (answer.speakers, reply.usage)
    }

    struct Answer: Decodable { var speakers: [SpeakerName] }

    /// Keeps only names the transcript backs up: each piece of evidence must be in the line it points to, in the
    /// right place in the talk, and a voice needs its own introduction or `mentionsNeeded` lines that name it.
    public static func check(_ proposed: [SpeakerName], lines: [LabeledLine], participants: [String], guests: [String] = [], userName: String,
                             mentionsNeeded: Int = 2) -> [SpeakerName] {
        guard !proposed.isEmpty else { return [] }
        return CoreFunction.checkNames.ask {
            $0.put(proposed) { $0.put($1) }
            $0.put(lines) { $0.put($1) }
            $0.put(participants)
            $0.put(guests)
            $0.put(userName)
            $0.put(mentionsNeeded)
        } read: { try $0.list { try $0.speakerName() } } orSwift: {
            SpeakerNamesInSwift.check(proposed, lines: lines, participants: participants, guests: guests, userName: userName, mentionsNeeded: mentionsNeeded)
        }
    }

    /// The spoken form could be this name: the name or a part of it in close spelling. Hebrew and Latin letters are
    /// compared by sound. Names in other scripts can't be compared, so they pass.
    static func matches(_ said: String, _ name: String, otherScripts: Bool = true) -> Bool {
        CoreFunction.namesMatch.ask {
            $0.put(said)
            $0.put(name)
            $0.put(otherScripts)
        } read: { try $0.bool() } orSwift: { SpeakerNamesInSwift.matches(said, name, otherScripts: otherScripts) }
    }

    /// Words in lower case without accents, for comparing names.
    public static func fold(_ text: String) -> String { words(text).joined(separator: " ") }

    public static func words(_ text: String) -> [String] {
        CoreFunction.nameWords.ask { $0.put(text) } read: { try $0.texts() } orSwift: { SpeakerNamesInSwift.words(text) }
    }

    /// What to show for each voice: its name, or "Speaker 2", "Speaker 3"… in the order they first spoke ("Me" is 1).
    public static func displayNames(for lines: [LabeledLine], names: [SpeakerName]) -> [String: String] {
        CoreFunction.displayNames.ask {
            $0.put(lines) { $0.put($1) }
            $0.put(names) { $0.put($1) }
        } read: {
            try Dictionary($0.list { (try $0.text(), try $0.text()) }) { first, _ in first }
        } orSwift: { SpeakerNamesInSwift.displayNames(for: lines, names: names) }
    }
}

// As names.blood has them.

private extension Packer {
    mutating func put(_ line: LabeledLine) {
        put(line.speaker)
        put(line.text)
    }

    mutating func put(_ name: SpeakerName) {
        put(name.label)
        put(name.name)
        put(name.evidence) { packer, evidence in
            packer.put(count: SpeakerName.Evidence.Kind.allCases.firstIndex(of: evidence.kind)!)
            packer.put(evidence.line)
            packer.put(evidence.said)
        }
    }
}

private extension Unpacker {
    mutating func speakerName() throws -> SpeakerName {
        try SpeakerName(label: text(), name: text(), evidence: list {
            let kind = try $0.count()
            guard SpeakerName.Evidence.Kind.allCases.indices.contains(kind) else { throw CoreError.unreadable }
            return try .init(kind: SpeakerName.Evidence.Kind.allCases[kind], line: $0.number(), said: $0.text())
        })
    }
}
