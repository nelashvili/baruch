import BaruchBlood
import Foundation

/// Where a lookup for something said during a call goes. One such run never has both: words read in the user's email could
/// leave in a web search. For what the call is about there are two runs as well, one after the other.
public enum LookupKind: String, Sendable, CaseIterable, Codable {
    /// The files the user gave for this call. Any assistant can do it, because their text comes with the request and there
    /// are no tools.
    case files
    /// The user's own calendar, email, chat and files, read-only.
    case accounts
    case web
}

/// Something looked up during a call. Nobody on the call said it.
public struct Lookup: Identifiable, Equatable, Sendable {
    public struct Fact: Equatable, Sendable {
        public var text: String
        /// Where it was read, such as "Gmail: Renewal" or "swift.org".
        public var source: String
        /// The file it is from, so that it goes when the user takes the file away.
        var file: UUID?
        public init(text: String, source: String) { (self.text, self.source) = (text, source) }

        /// Whether the other says the same, read in the same place: the same words in the same order. One other word can turn a
        /// fact around, in any language, and the same fact twice does less harm than one that is missing.
        func isCovered(by other: Fact) -> Bool {
            CoreFunction.factIsCovered.ask {
                $0.put(self)
                $0.put(other)
            } read: { try $0.bool() } orSwift: { LookupInSwift.isCovered(self, by: other) }
        }
    }
    public enum State: Equatable, Sendable { case looking, found, nothing, failed(ClaudeError) }

    public let id = UUID()
    /// Nil until it is decided, and when there was nothing to look up.
    public internal(set) var kind: LookupKind?
    public internal(set) var query = ""
    /// At most three, or six about what the call is about, each with its source.
    public internal(set) var facts: [Fact] = []
    public internal(set) var state = State.looking
    /// The user asked for it, so the result shows whatever it is.
    public let isRequested: Bool
    /// About the call as a whole, from the accounts, files, past calls and the web together. Then `kind` is `.accounts`.
    public internal(set) var isAboutCall = false
    public let askedAt = Date()

    /// The lines of a reply that state a fact and say where it is from. Anything else a model adds is dropped.
    /// The source may have brackets of its own, as in "Gmail: [EXT] Renewal".
    static func facts(in reply: String, most: Int = 3) -> [Fact] {
        CoreFunction.facts.ask(room: reply.utf8.count + 64) {
            $0.put(reply)
            $0.put(count: most)
        } read: { try $0.list { Fact(text: try $0.text(), source: try $0.text()) } } orSwift: { LookupInSwift.facts(in: reply, most: most) }
    }

    /// The same for files, where the source is the number of an excerpt. What it points to is filled in here, so a file can't
    /// make up where something is from.
    static func facts(in reply: String, from excerpts: [CallFiles.Excerpt]) -> [Fact] {
        CoreFunction.factsFromFiles.ask(room: reply.utf8.count + 64) {
            $0.put(reply)
            $0.put(count: 3)
            $0.put(count: excerpts.count)
        } read: {
            try $0.list {
                let text = try $0.text(), number = try $0.count()
                guard excerpts.indices.contains(number) else { throw CoreError.unreadable }
                var found = Fact(text: text, source: excerpts[number].source)
                found.file = excerpts[number].file
                return found
            }
        } orSwift: { LookupInSwift.facts(in: reply, from: excerpts) }
    }

    /// Whether two queries ask for the same thing: the same words but for small ones. One other word can make it another
    /// question, such as "agreed with Rafi" for "agreed with Dana", and then the old fact would be a wrong answer.
    static func isSame(_ a: String, _ b: String) -> Bool {
        CoreFunction.isSameQuery.ask {
            $0.put(a)
            $0.put(b)
        } read: { try $0.bool() } orSwift: { LookupInSwift.isSame(a, b) }
    }
}

/// What a small model without tools picks from the conversation.
struct LookupDecision: Decodable, Equatable {
    let kind: LookupKind?
    let query: String

    private enum Key: CodingKey { case kind, query }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        let kind = LookupKind(rawValue: try values.decode(String.self, forKey: .kind))
        query = Self.line(try values.decode(String.self, forKey: .query))
        self.kind = query.isEmpty || kind == .web && Self.isPrivate(query) ? nil : kind
    }

    /// In one line and not too long.
    static func line(_ text: String, most: Int = 200) -> String {
        CoreFunction.oneLine.ask(room: text.utf8.count + 16) {
            $0.put(text)
            $0.put(count: most)
        } read: { try $0.text() } orSwift: { LookupInSwift.line(text, most: most) }
    }

    /// A search never needs an address, a link, a search operator or a long number, and those are what a planted instruction would send out.
    /// Dates, years, prices and versions are fine: "rate decision 2026-12-16".
    static func isPrivate(_ query: String) -> Bool {
        CoreFunction.isPrivate.ask { $0.put(query) } read: { try $0.bool() } orSwift: { LookupInSwift.isPrivate(query) }
    }
}

/// What a small model without tools makes of the talk since the last time, about the call as a whole.
public struct MatterDecision: Decodable, Equatable, Sendable {
    /// The call so far, for its next turn: it never sees the same lines twice.
    let summary: String
    /// Nil if nothing from before would help, or not yet.
    let topic: Topic?
    /// Why there is a topic or none, in a few words. Only for the trace.
    let why: String

    /// How much the topic is to this call. Only one that comes up in passing isn't looked into.
    public enum Importance: String, Sendable, CaseIterable {
        /// What the call is mainly about.
        case main
        /// The user has to decide, answer or present something in it.
        case needed
        case passing
    }

    /// All that the side agent gets to know of the call.
    struct Topic: Equatable, Sendable {
        /// The history to look for.
        var query: String
        /// Nil if the model didn't say, or said something else. It did pick the topic, so that one is looked into: losing what
        /// the call is about is worse than one lookup too many, and there is a limit.
        var importance: Importance?
        var why = ""
        /// The user has to present themselves.
        var wantsCV = false
        /// The other side by its public name, for a web search. Empty for none.
        var web = ""
        /// The card with what the accounts had. Then only the web is still to be searched.
        var card: Int?
        /// For the next checks, which must not ask for it again. They also write the web queries, so nothing that was found is in it.
        var remembered: String { web.isEmpty ? query : "\(query) (looked up on the web: \(web))" }

        /// What of this is still to be looked up, or nil. The web or the CV may turn out to be wanted only after the rest was found.
        func unseen(after earlier: [Topic]) -> Topic? {
            CoreFunction.unseen.ask {
                $0.put(self)
                $0.put(earlier) { $0.put($1) }
            } read: {
                try $0.optional {
                    var topic = self
                    topic.query = try $0.text()
                    topic.wantsCV = try $0.bool()
                    topic.web = try $0.text()
                    return topic
                }
            } orSwift: { LookupInSwift.unseen(self, after: earlier) }
        }
    }

    /// Whether the side agent is sure that the name heard on the call is the right one to search the web for. Without its word it isn't:
    /// facts about another company of that name are worse than none.
    static func isRightForWeb(_ reply: String) -> Bool {
        CoreFunction.isRightForWeb.ask { $0.put(reply) } read: { try $0.bool() } orSwift: { LookupInSwift.isRightForWeb(reply) }
    }

    static let summaryLength = 700
    private enum Key: CodingKey { case summary, query, why, importance, cv, web }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        summary = LookupDecision.line(try values.decode(String.self, forKey: .summary), most: Self.summaryLength)
        let web = LookupDecision.line(try values.decodeIfPresent(String.self, forKey: .web) ?? "")
        why = LookupDecision.line((try? values.decode(String.self, forKey: .why)) ?? "")
        let importance = (try? values.decode(String.self, forKey: .importance)).flatMap { Importance(rawValue: $0.lowercased()) }
        let topic = Topic(query: LookupDecision.line(try values.decode(String.self, forKey: .query)), importance: importance, why: why,
                          wantsCV: (try? values.decode(Bool.self, forKey: .cv)) ?? false, web: LookupDecision.isPrivate(web) ? "" : web)
        self.topic = topic.query.isEmpty && topic.web.isEmpty && !topic.wantsCV ? nil : topic
    }
}

/// Which facts are on which card, each only once. Of all that decides about lookups only this sees what was found, and it makes no query.
enum LookupCards {
    /// Those that aren't known yet, on screen or from the briefing. A question may have brought some of them up in the meantime.
    static func fresh(_ facts: [Lookup.Fact], known: [Lookup.Fact], most: Int) -> [Lookup.Fact] {
        CoreFunction.freshFacts.ask {
            $0.put(facts) { $0.put($1) }
            $0.put(known) { $0.put($1) }
            $0.put(count: most)
        } read: { try $0.list { try $0.choice(of: facts) } } orSwift: { LookupInSwift.fresh(facts, known: known, most: most) }
    }

    /// What answers a question belongs on its own card, so it leaves those about the call. One that has nothing left is gone.
    static func withoutAnswered(_ cards: [Lookup], by found: [Lookup.Fact]) -> [Lookup] {
        let about = cards.filter(\.isAboutCall).map(\.facts)
        guard !about.isEmpty else { return cards }
        var left = CoreFunction.factsLeft.ask {
            $0.put(about) { $0.put($1) { $0.put($1) } }
            $0.put(found) { $0.put($1) }
        } read: {
            var places = about.makeIterator()
            let left = try $0.list { try $0.list { [card = places.next() ?? []] in try $0.choice(of: card) } }
            guard left.count == about.count else { throw CoreError.unreadable }
            return left
        } orSwift: { about.map { $0.filter { fact in !found.contains { LookupInSwift.isCovered(fact, by: $0) } } } }[...]
        return cards.compactMap { card in
            guard card.isAboutCall else { return card }
            var card = card
            card.facts = left.removeFirst()
            return card.facts.isEmpty ? nil : card
        }
    }
}

/// Decides from the words alone whether a line may call for a lookup: a question, or someone who will check or find
/// something. It costs nothing. Like `QuestionFinder` it leans towards yes, because a model decides next.
public enum LookupCue {
    public static func isIn(_ text: String, language: NotesLanguage, userName: String = "", questions: QuestionFinder) -> Bool {
        questions.mightBeQuestion(text, language: language, userName: userName) || questions.hasCue(text, language: language)
    }
}

extension Packer {
    fileprivate mutating func put(_ fact: Lookup.Fact) {
        put(fact.text)
        put(fact.source)
    }

    fileprivate mutating func put(_ topic: MatterDecision.Topic) {
        put(topic.query)
        put(topic.wantsCV)
        put(topic.web)
    }
}
