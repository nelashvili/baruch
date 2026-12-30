import BaruchBlood
import BaruchNotes
import BaruchVoices
import Foundation

/// Works out what each line is shown as, from three clues: voices (on both sides), the names Meet and Zoom show on the
/// tile of whoever is talking, and names said aloud. A wrong name is worse than none, so every rule leans towards
/// leaving a line as plain "Me" or "Them".
///
/// Two kinds of room are handled:
/// - People in the room with the user are heard on the microphone. The user is the microphone voice that matches the
///   user's stored voice (`MyVoice`, learned from a call in which they were alone); another microphone voice that is clearly someone else, and not
///   the other side heard from the speakers, is a person in the room. Their lines get a name ("Speaker 4" until one is
///   said), and the notes are told they aren't the user's words.
/// - A meeting room on the other side joins as one tile, so its name belongs to the room, not to each voice heard while
///   it is outlined. Such lines are shown as "Dana · Board Room", or "Speaker 3 · Board Room".
///
/// With only the microphone, everyone is on the user's side, so "Me" can't be what is left over: it takes a voice that is
/// surely like the stored one. Every other line gets a name, which is `TranscriptLine.someone` when its voice says nothing.
struct SpeakerLabels {
    enum Side: Hashable { case me, them }
    /// One voice on one side.
    struct Key: Hashable { var side: Side; var voice: Int }

    struct LineFacts {
        var id: UUID
        var side: Side
        var voice: Int?
        /// Names read off the meeting window during the line, with how often each was seen.
        var seen: [String: Int] = [:]
        var isFinal = true
    }

    struct VoiceFacts {
        var id: Int
        var direction: [Float]
        var seconds: Double

        init(id: Int, direction: [Float], seconds: Double) {
            self.id = id
            self.direction = direction
            self.seconds = seconds
        }

        init(_ voice: CallVoices.Voice) { self.init(id: voice.id, direction: voice.direction, seconds: voice.seconds) }
    }

    var lines: [LineFacts]
    var them: [VoiceFacts] = []
    var mine: [VoiceFacts] = []
    /// The user's voice, learned from earlier calls.
    var myVoice: [Float]?
    /// Names said aloud, per voice.
    var spoken: [Key: String] = [:]
    /// The numbers voices already have.
    var numbers: [Key: Int] = [:]
    /// Only the microphone is heard.
    var microphoneOnly = false

    // MARK: What comes of it

    /// The microphone voice that is the user. Nil until the user's voice was learned: the voice heard most is often
    /// someone else.
    var userVoice: Int? { ask(.userVoice, \.userVoice) { $0.userVoice } }

    /// Microphone voices of other people in the room with the user.
    var roomVoices: Set<Int> { ask(.roomVoices, \.roomVoices) { $0.roomVoices } }

    /// The tile name each of the other side's voices clearly had.
    var tileNames: [Int: String] { ask(.tileNames, \.tileNames) { $0.tileNames } }

    /// Tile names that stand for a room with several people in it.
    var rooms: Set<String> { ask(.rooms, \.rooms) { $0.rooms } }

    /// Voices worth naming from what was said: people in the room, and the other side's voices with no name on screen
    /// (or only a room's), that spoke at least twice.
    var unnamed: Set<Key> { ask(.unnamed, \.unnamed) { $0.unnamed } }

    /// A number for every voice, in the order they were first heard, also for those with a name. "Me" is 1.
    var allNumbers: [Key: Int] { ask(.numbers, \.numbers) { $0.allNumbers } }

    /// What each line is shown as. Lines missing from the result are plain "Me" or "Them", or with only the microphone "Me". On the user's side only
    /// people in the room get a name, which is just the person: the views add that they are in the room.
    var names: [UUID: String] {
        ask(.names) { found in
            zip(lines, found.names).reduce(into: [:]) { if let name = $1.1 { $0[$1.0.id] = name } }
        } orSwift: { $0.names }
    }

    /// The top name when it is clear: seen twice or more, and four times in five.
    static func clearName(_ seen: [String: Int]) -> String? {
        let seen = Array(seen)
        return CoreFunction.clearTileName.ask { $0.put(seen) { $0.put($1.key, $1.value) } } read: {
            try $0.optional { try $0.place(in: seen).key }
        } orSwift: { SpeakerLabelsInSwift.clearName(Dictionary(uniqueKeysWithValues: seen)) }
    }

    /// Names that meeting-room devices usually get.
    static func looksLikeRoom(_ name: String) -> Bool {
        CoreFunction.isRoom.ask { $0.put(name) } read: { try $0.bool() } orSwift: { SpeakerLabelsInSwift.looksLikeRoom(name) }
    }

    // MARK: To and from the core, as labels.blood has it

    private enum Question: Int { case userVoice, roomVoices, tileNames, rooms, unnamed, numbers, names }

    private struct Found {
        var userVoice: Int?
        var roomVoices: Set<Int>, tileNames: [Int: String], rooms: Set<String>, unnamed: Set<Key>, numbers: [Key: Int]
        var names: [String?]

        init(_ core: inout Unpacker) throws {
            userVoice = try core.optional { try $0.number() }
            roomVoices = try Set(core.list { try $0.number() })
            tileNames = try Dictionary(core.list { (try $0.number(), try $0.text()) }) { first, _ in first }
            rooms = try Set(core.texts())
            unnamed = try Set(core.list { try $0.key() })
            numbers = try Dictionary(core.list { (try $0.key(), try $0.number()) }) { first, _ in first }
            names = try core.list { try $0.optional { try $0.label() } }
        }
    }

    private func ask<Answer>(_ question: Question, _ answer: (Found) -> Answer, orSwift swift: (SpeakerLabelsInSwift) -> Answer) -> Answer {
        CoreFunction.labels.ask(room: 1024 + (question == .names ? 32 * lines.count : 0)) {
            $0.put(count: question.rawValue)
            $0.put(lines) { packer, line in
                packer.put(line.side)
                packer.put(line.voice)
                packer.put(line.seen) { $0.put($1.key, $1.value) }
            }
            $0.put(them) { $0.put($1) }
            $0.put(mine) { $0.put($1) }
            $0.put(myVoice) { $0.put($1) { $0.put($1) } }
            $0.put(spoken) { packer, said in
                packer.put(said.key)
                packer.put(said.value)
            }
            $0.put(numbers) { packer, numbered in
                packer.put(numbered.key)
                packer.put(numbered.value)
            }
            $0.put(microphoneOnly)
        } read: { try answer(Found(&$0)) } orSwift: { swift(SpeakerLabelsInSwift(facts: self)) }
    }
}

extension Packer {
    mutating func put(_ side: SpeakerLabels.Side) { put(count: side == .me ? 0 : 1) }
    mutating func put(_ key: SpeakerLabels.Key) {
        put(key.side)
        put(key.voice)
    }
    /// A name, and how often.
    mutating func put(_ name: String, _ times: Int) {
        put(name)
        put(times)
    }
    fileprivate mutating func put(_ voice: SpeakerLabels.VoiceFacts) {
        put(voice.id)
        put(voice.direction) { $0.put($1) }
        put(voice.seconds)
    }
}

extension Unpacker {
    mutating func key() throws -> SpeakerLabels.Key { try .init(side: count() == 0 ? .me : .them, voice: number()) }

    /// The one of these that the core chose.
    mutating func place<Items: RandomAccessCollection>(in items: Items) throws -> Items.Element where Items.Index == Int {
        let place = try count()
        guard items.indices.contains(place) else { throw CoreError.unreadable }
        return items[place]
    }

    /// The core leaves to the Mac what depends on its language.
    fileprivate mutating func label() throws -> String {
        let person: String? = switch try count() {
        case 0: nil
        case 1: try text()
        case 2: String(localized: "Speaker \(try number())")
        case 3: TranscriptLine.someone
        default: throw CoreError.unreadable
        }
        let place = try optional { try $0.text() }
        return [person, place].compactMap { $0 }.joined(separator: " · ")
    }
}
