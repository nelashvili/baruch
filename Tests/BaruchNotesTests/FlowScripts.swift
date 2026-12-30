import Foundation
@testable import BaruchNotes

/// What happens in a call, as `NotesFlow` hears of it, one event after the other. Made while the flow runs, because the replies have to name the
/// requests that it makes.
struct FlowScript: Codable {
    struct Step: Codable { var event: NotesFlow.Event, at: NotesFlow.Moment }
    enum Kind { case notes, answer, hints, final }

    var name: String, settings: NotesFlow.Settings
    private(set) var steps: [Step] = []

    private enum CodingKeys: CodingKey { case name, settings, steps }

    private(set) var flow = NotesFlow(.standard)
    var open: [(request: Int, kind: Kind)] = []
    var now = NotesFlow.Moment(ms: 0, date: 1_000_000)
    private(set) var lines = 0
    private var given = 0, renamed = 0, slides = 0

    init(_ name: String, _ settings: NotesFlow.Settings = .standard) { (self.name, self.settings, flow) = (name, settings, NotesFlow(settings)) }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        (name, settings, steps) = (try values.decode(String.self, forKey: .name), try values.decode(NotesFlow.Settings.self, forKey: .settings), try values.decode([Step].self, forKey: .steps))
    }

    /// What comes of all of it, in Blood or in Swift.
    @MainActor func played(_ make: @escaping KeptNotesFlow.Make = KeptNotesFlow.core) -> [NotesFlow.Came] {
        let flow = KeptNotesFlow(settings, make: make)
        return steps.map { NotesFlow.Came(actions: flow.step($0.event, at: $0.at), wakeAt: flow.wakeAt, hints: flow.hints) }
    }

    @discardableResult
    mutating func tell(_ event: NotesFlow.Event) -> [NotesFlow.Action] {
        steps.append(Step(event: event, at: now))
        let actions = flow.step(event, at: now)
        for action in actions {
            switch action {
            case .askNotes(let request, _, _, _, _, _): open.append((request, .notes))
            case .askAnswer(let request, _, _, _, _): open.append((request, .answer))
            case .askHints(let request, _, _): open.append((request, .hints))
            case .askFinal(let request, _): open.append((request, .final))
            case .cancel(let request): open.removeAll { $0.request == request }
            default: break
            }
        }
        return actions
    }

    mutating func wait(_ seconds: Double) {
        now.ms += Int(seconds * 1000)
        now.date += seconds
    }

    @discardableResult
    mutating func say(_ voice: NotesFlow.Voice, pieces: Int = 8, asks: Bool = false, isWhole: Bool = true, ago: Double = 0, characters: Int? = nil) -> [NotesFlow.Action] {
        lines += 1
        return tell(.heard(.init(line: lines - 1, voice: voice, time: now.date - ago, characters: characters ?? pieces * 6, pieces: pieces, words: pieces, asks: asks, isWhole: isWhole)))
    }

    /// The last request of this kind that waits for its reply.
    func request(_ kind: Kind) -> Int? { open.last { $0.kind == kind }?.request }

    @discardableResult
    mutating func write(_ text: String, to request: Int? = nil) -> [NotesFlow.Action] { tell(.wrote(request: request ?? self.request(.answer) ?? -1, text: text)) }

    @discardableResult
    mutating func reply(_ text: String, _ kind: Kind = .answer, to request: Int? = nil) -> [NotesFlow.Action] {
        let number = request ?? self.request(kind) ?? -1
        open.removeAll { $0.request == number }
        return tell(.replied(request: number, text: text))
    }

    @discardableResult
    mutating func notesCome(memory: Bool? = true) -> [NotesFlow.Action] {
        let number = request(.notes) ?? -1
        open.removeAll { $0.request == number }
        return tell(.notesCame(request: number, memory: memory))
    }

    @discardableResult
    mutating func finalCome() -> [NotesFlow.Action] {
        let number = request(.final) ?? -1
        open.removeAll { $0.request == number }
        return tell(.finalCame(request: number))
    }

    @discardableResult
    mutating func fail(_ kind: Kind, _ problem: NotesFlow.Problem = .mayPass) -> [NotesFlow.Action] {
        let number = request(kind) ?? -1
        open.removeAll { $0.request == number }
        return tell(.failed(request: number, problem))
    }

    /// Until something is due, at most `seconds`.
    @discardableResult
    mutating func rest(_ seconds: Double) -> [NotesFlow.Action] {
        let end = now.ms + Int(seconds * 1000)
        var actions: [NotesFlow.Action] = []
        while let due = flow.wakeAt, due <= end {
            wait(Double(max(due - now.ms, 0)) / 1000)
            actions += tell(.tick)
            if let next = flow.wakeAt, next <= now.ms { break }
        }
        wait(Double(end - now.ms) / 1000)
        return actions
    }

    mutating func show(new: Bool) {
        if new { slides += 1 }
        tell(.slide(new ? slides : nil))
    }
    mutating func ask(_ hasQuestion: Bool = true) -> [NotesFlow.Action] {
        if hasQuestion { given += 1 }
        return tell(.ask(question: hasQuestion ? given - 1 : nil))
    }
    mutating func rename() {
        renamed += 1
        tell(.renamed(renamed - 1))
    }

    // MARK: Made up

    /// Any order of events that a call could have, and some that none should: replies to requests that are gone.
    static func random(_ random: inout Recorded.Seeded, steps: Int) -> FlowScript {
        var script = FlowScript("random", .init(interval: random.pick([1, 5_000, 60_000]), hintInterval: random.pick([1, 7_000]), answersWithin: random.pick([nil, 20]), isAutomatic: !random.hits(6), keepsReady: random.hits(2)))
        if !random.hits(8) { script.tell(.start) }
        let texts = ["[skip]", "[sk", "[", "", " ", "Yes", "Yes, in May.", "- Ask: how many?\n- Cache", "+ Ask: how many?\n- Next", "[done]", "[done] all of it", "I'd say [skip]", "é", "e\u{301} ñ", "①", "👩🏽‍💻 ok", "כן, במאי.", "\n", "ab c"]
        for _ in 0..<steps {
            script.now.ms += random.pick([0, 0, 1, 40, 300, 1_000, 2_900, 3_000, 5_000, 15_000, 61_000])
            script.now.date += random.pick([0, 0, 0.001, 0.04, 0.3, 1, 2.9, 3, 5, 15, 61])
            if random.hits(12) { script.now.answersPaused.toggle() }
            if random.hits(12) { script.now.notesPaused.toggle() }
            if random.hits(12) { script.now.hintsPaused.toggle() }
            // Mostly one that is open.
            let request = random.hits(10) || script.open.isEmpty ? Int.random(in: 0..<script.flow.nextID, using: &random) : random.pick(script.open).request
            let kind = script.open.first { $0.request == request }?.kind
            switch Int.random(in: 0..<100, using: &random) {
            case 0..<38:
                script.say(random.pick(NotesFlow.Voice.allCases + [.them, .them, .user]), pieces: random.pick([1, 2, 4, 9, 30]), asks: random.hits(2), isWhole: !random.hits(3), ago: random.pick([0, 0, 0, 1, 4, 30]),
                           characters: random.hits(15) ? random.pick([1_999, 6_000, 12_000, 12_001, 30_000]) : nil)
            case 38..<58: script.write(random.pick(texts), to: kind == .answer || random.hits(5) ? request : script.request(.answer))
            case 58..<80:
                if random.hits(4) { script.tell(.failed(request: request, random.pick(NotesFlow.Problem.allCases))) } else if kind == .notes { script.tell(.notesCame(request: request, memory: random.pick([nil, true, true, false]))) } else if kind == .final { script.tell(.finalCame(request: request)) } else { script.tell(.replied(request: request, text: random.pick(texts))) }
                script.open.removeAll { $0.request == request }
            case 80..<85: _ = script.ask(random.hits(2))
            case 85..<88: script.tell(.update(byItself: random.hits(2)))
            case 88..<90: script.tell(.quiet(random.hits(2)))
            case 90: script.tell(.automatic(random.hits(2)))
            case 91: script.tell(.interval(random.pick([1, 5_000, 60_000])))
            case 92: script.tell(.otherLanguage)
            case 93: script.show(new: !random.hits(3))
            case 94: script.rename()
            case 95: script.tell(random.hits(4) ? .stop : .tick)
            case 96: script.tell(random.hits(3) ? .finish(retryAfter: random.pick([1, 5_000])) : .tick)
            case 97: script.tell(.leaveFinal)
            default: script.tell(.tick)
            }
        }
        script.tell(.finish(retryAfter: 1))
        return script
    }
}

extension NotesFlow.Settings {
    static let standard = Self(interval: 60_000, hintInterval: 7_000, answersWithin: 20, isAutomatic: true, keepsReady: true)
}
