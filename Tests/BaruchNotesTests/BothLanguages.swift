import BaruchBlood
import Foundation
import Testing
@testable import BaruchNotes

/// Holds what moved to Blood to the Swift it was ported from, on made-up text with letters of every kind. Not on marks
/// without a letter before them, where Foundation and Blood differ in ways that no real text shows.
struct BothLanguages {
    static let alphabets = [
        "abcdefghiXYZ  ''", "éÉe\u{301}\u{308}ßıİŁøﬁ ", "אבגדהוזלמנרשתש\u{5B0}ב\u{5BC}  ", "ابتمحدم\u{64E}ب\u{651} ", "ДанаЁйї ", "田中さんハナﾊﾅカ\u{3099} ", "김민수\u{1100}\u{1161} ",
        "👩🏽\u{200D}💻👍 ", "①½²٣３1 ", "-.,:!?’׳״…\n\r\t\u{A0}\u{200B}\u{2028}\u{85} ", "हिन्दीกำ็ ", "ＤＡＮＡ ａ",
    ].map { Array($0) }

    static func text(_ random: inout some RandomNumberGenerator, _ most: Int = 24) -> String {
        var text = "", letters = alphabets.randomElement(using: &random)!
        for _ in 0..<Int.random(in: 0...most, using: &random) {
            if Int.random(in: 0..<6, using: &random) == 0 { letters = alphabets.randomElement(using: &random)! }
            text.append(letters.randomElement(using: &random)!)
        }
        return text
    }

    /// The same bytes, not only equal texts.
    static func same(_ a: [String], _ b: [String]) -> Bool { a.map { Array($0.utf8) } == b.map { Array($0.utf8) } }

    @Test func wordsAreTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<3_000 {
            let text = Self.text(&random), blood = SpeakerNamer.words(text), swift = SpeakerNamesInSwift.words(text)
            // How accents that stay are written may differ, for example in another order.
            #expect(blood == swift, "\(text.unicodeScalars.map { String($0.value, radix: 16) })")
        }
    }

    @Test func namesMatchTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<3_000 {
            let (a, b, others) = (Self.text(&random, 8), Self.text(&random, 8), Bool.random())
            #expect(SpeakerNamer.matches(a, b, otherScripts: others) == SpeakerNamesInSwift.matches(a, b, otherScripts: others), "\(a.debugDescription) \(b.debugDescription)")
        }
    }

    @Test func renamingIsTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<3_000 {
            let was = Self.text(&random, 4), more = [Self.text(&random, 3) + was, was + Self.text(&random, 3), Self.text(&random, 5)]
            let text = (0..<Int.random(in: 1...6, using: &random)).map { _ in Bool.random() ? was : Bool.random() ? more.randomElement()! : Self.text(&random, 4) }.joined()
            let renaming = Renaming(was: was, name: Bool.random() ? was + "x" : Self.text(&random, 5), others: more)
            #expect(Self.same([renaming.applied(to: text)], [RenamingInSwift(renaming).applied(to: text)]), "\(renaming) \(text.debugDescription)")
        }
    }

    @Test func repliesAreReadTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<3_000 {
            let text = Self.text(&random, 40), marked = Self.text(&random, 6) + ["- ", "+ ", "\n- ", "\n + ", "<line>", "</line>", "“", "”", "\"", "\n\n", " ["].randomElement(using: &random)! + text
            #expect(TranscriptLine(speaker: .me, time: .now, text: text).wordCount == RepliesInSwift.wordCount(of: text), "\(text.debugDescription)")
            #expect(Hint.parse(marked) == RepliesInSwift.hints(in: marked), "\(marked.debugDescription)")
            let quoted = [("\"", "\""), ("“", "”"), ("„", "”"), ("", "”")].map { $0 + text + $1 }.randomElement(using: &random)!
            for reply in [marked, quoted] {
                #expect(Self.same([LineTranslation.cleaned(reply, of: text)], [LineTranslationInSwift.cleaned(reply, of: text)]), "\(reply.debugDescription)")
                #expect(LineTranslation.saysMore(reply, than: text) == LineTranslationInSwift.saysMore(reply, than: text), "\(reply.debugDescription)")
            }
            #expect(Self.same([Briefing.merge(text, into: marked)], [RepliesInSwift.mergedBriefing(text, into: marked)]))
        }
    }

    @Test func correctionsAreTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<3_000 {
            // A carriage return that ends up before a line feed is one character with it, and Swift then skips one.
            let heard = Self.text(&random, 3), meant = Self.text(&random, 4).filter { $0 != "\r" }
            let text = (0..<Int.random(in: 1...6, using: &random)).map { _ in [heard, heard.uppercased(), heard.lowercased(), " ", Self.text(&random, 3)].randomElement(using: &random)! }.joined()
            #expect(Correction.isHeard(heard, in: text) == (CorrectionInSwift.range(of: heard, in: text) != nil), "\(heard.debugDescription) \(text.debugDescription)")
            #expect(Self.same([Correction(heard: heard, meant: meant).applied(to: text)], [CorrectionInSwift(heard: heard, meant: meant).applied(to: text)]),
                    "\(heard.debugDescription) \(meant.debugDescription) \(text.debugDescription)")
        }
    }

    @Test func memoryIsTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            var memory = CallMemory(), swift = CallMemoryInSwift(facts: [])
            for _ in 0..<8 {
                let facts = (0..<Int.random(in: 0...12, using: &random)).map { _ in
                    ["", "- "].randomElement(using: &random)! + String(repeating: Self.text(&random, 30), count: Int.random(in: 1...14, using: &random))
                } + memory.facts.prefix(2)
                let isWhole = Bool.random(using: &random)
                memory.update(with: facts, isWhole: isWhole)
                swift.update(with: facts, isWhole: isWhole)
                #expect(Self.same(memory.facts, swift.facts) && memory.length == swift.length)
            }
        }
    }

    @Test func jsonIsFoundTheSame() {
        var random = SystemRandomNumberGenerator()
        let pieces = ["{", "}", "{", "}", "[", "]", ",", ":", "\"a\"", "\"", "\\", "\\\"", " ", "\n", "1", "-2.5e3", "0", "true", "null", "\"\\u05d0\"", "é", "{\"a\":", "\"b\":[", "x"]
        for _ in 0..<20_000 {
            let text = (0..<Int.random(in: 1...24, using: &random)).map { _ in pieces.randomElement(using: &random)! }.joined()
            #expect(JSONFinder.object(in: text) == JSONFinderInSwift.object(in: text), "\(text.debugDescription)")
        }
    }

    @Test func promptsAreTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<1_000 {
            let texts = (0..<8).map { _ in Self.text(&random, 40) }, name = Bool.random() ? texts[0] : nil
            var notes = LiveNotes(), memory = CallMemory()
            (notes.summary, notes.decisions) = (texts[1], [texts[2], texts[3]])
            memory.update(with: [texts[4]], isWhole: false)
            let lines = texts.map { TranscriptLine(speaker: Bool.random() ? .me : .them, time: .now, text: $0, name: name) }
            let blood = Prompts.notesPrompt(background: texts[5], userName: texts[6], participants: [texts[7]], previous: notes, memory: memory, context: [], new: lines, slide: Slide(text: texts[0]))
            let swift = PromptsInSwift.notesPrompt(background: texts[5], userName: texts[6], participants: [texts[7]], previous: notes, memory: memory, context: [], new: lines, slide: Slide(text: texts[0]))
            #expect(Self.same([blood], [swift]), "\(texts)")
        }
    }

    /// Text put together from these, with some of any kind between them.
    static func text(_ random: inout some RandomNumberGenerator, of pieces: [String], most: Int = 12) -> String {
        (0..<Int.random(in: 0...most, using: &random)).map { _ in Int.random(in: 0..<8, using: &random) == 0 ? text(&random, 3) : pieces.randomElement(using: &random)! }.joined()
    }

    @Test func factsAreTheSame() {
        var random = SystemRandomNumberGenerator()
        let pieces = ["- ", "-", "• ", "* ", " ", "  ", "[", "]", "[", "]", ".", "\n", "\n- ", "A", "the price", "Gmail: ", "12", "3", "1", "٣", "[nothing]"]
        let files = (0..<12).map { CallFiles.Excerpt(file: Recorded.id($0), source: "\($0).pdf", text: "") }
        for _ in 0..<6_000 {
            let reply = "- a" + Self.text(&random, of: pieces, most: 16) + "]", most = Int.random(in: 1...4, using: &random)
            #expect(Lookup.facts(in: reply, most: most) == LookupInSwift.facts(in: reply, most: most), "\(reply.debugDescription)")
            #expect(Lookup.facts(in: reply, from: files) == LookupInSwift.facts(in: reply, from: files), "\(reply.debugDescription)")
            #expect(MatterDecision.isRightForWeb(reply + "\n web: YES") == LookupInSwift.isRightForWeb(reply + "\n web: YES"))
        }
    }

    @Test func queriesAreJudgedTheSame() {
        var random = SystemRandomNumberGenerator()
        let numbers = ["2026", "19", "20", "1", "12", "-", "-", " ", "16", "3", "٣", "５", "2026-12-16", "16-12-2026", "x"]
        let words = ["@", "a", " ", ".", ":", "http", "HTTPS", "://", "www", "site", "ext", "InTitle", "cache", "_", "'", "é", "ש", "1", "-", "\"", "/"]
        for _ in 0..<6_000 {
            for query in [Self.text(&random, of: numbers), Self.text(&random, of: words), Self.text(&random)] {
                #expect(LookupDecision.isPrivate(query) == LookupInSwift.isPrivate(query), "\(query.debugDescription)")
                #expect(Self.same([LookupDecision.line(query, most: 9)], [LookupInSwift.line(query, most: 9)]), "\(query.debugDescription)")
            }
            func some() -> String { Self.text(&random, of: ["the ", "of ", "Dec ", "re ", "price", "Van", " ", "3", "é", "e\u{301}", "חוזה ", "את "], most: 5) }
            let a = Lookup.Fact(text: some(), source: some()), b = Lookup.Fact(text: Bool.random() ? a.text.uppercased() : some(), source: Bool.random() ? "re " + a.source : some())
            #expect(a.isCovered(by: b) == LookupInSwift.isCovered(a, by: b), "\(a) \(b)")
            #expect(Lookup.isSame(a.text, b.text) == LookupInSwift.isSame(a.text, b.text), "\(a) \(b)")
            let topics = (0..<4).map { _ in MatterDecision.Topic(query: Bool.random() ? some() : "", wantsCV: Int.random(in: 0..<4) == 0, web: Bool.random() ? some() : "") }
            #expect(topics[0].unseen(after: Array(topics[1...])) == LookupInSwift.unseen(topics[0], after: Array(topics[1...])), "\(topics)")
        }
    }

    @Test func cuesAreTheSame() throws {
        var random = SystemRandomNumberGenerator()
        let cues = try BloodCues()
        let pieces = ["let me ", "I’ll ", "i'm gonna ", "check", "look ", "for", "that ", "up", "the ", "sales ", "deck ", "about", "not sure ", "what", "can't ", "really ", "recall", "where's ", "my",
                      "BAR", "-", "12", "A", "ו", "ש", "אבדוק", "לא ", "זוכר", "איפה ה", " ", "_", "é", "ß"]
        for _ in 0..<6_000 {
            let text = Self.text(&random, of: pieces, most: 7), language: NotesLanguage = Bool.random() ? .hebrew : .english
            #expect(try cues.isIn(text, isHebrew: language == .hebrew) == LookupCueInSwift.isIn(text, language: language), "\(text.debugDescription)")
        }
    }

    @Test func limitsAreTheSame() {
        var random = SystemRandomNumberGenerator()
        let pieces = ["usage limit", "Session limit", "weekly LIMIT", "opus limit", "x", "sonnet", " limit", " ", "spend limit", " unavailable", "hit your limit", "credit balance", "usage credits", " required", "quota", "rate limit",
                      "timed out", "network", "overloaded", "model", " is not available", "api error: 5", "api error: 4", "ECONNRESET", "\n", "é", "'", "."]
        func maybe<T>(_ items: [T]) -> T? { Bool.random(using: &random) ? items.randomElement(using: &random) : nil }
        for _ in 0..<6_000 {
            let text = Self.text(&random, of: pieces, most: 5), status = maybe([200, 400, 429, 499, 500, 529])
            let info = RateLimitInfo(status: maybe(["rejected", "rejected", "allowed"]) ?? "rejected", resetsAt: maybe([1_797_411_907.25]), rateLimitType: maybe(["five_hour", "seven_day", "seven_day_opus", "seven_day_sonnet", "overage", "new"]),
                                     overageStatus: maybe(["allowed", "rejected"]), overageResetsAt: maybe([5.5]), isUsingOverage: maybe([false, false, true]), overageInUse: maybe([false, false, true]), errorCode: maybe(["credits_required", "x"]))
            #expect(info.refuses == UsageLimitInSwift.refuses(info))
            for info in [info, nil] {
                let swift = UsageLimitInSwift.limit(in: text, status: status, info: info).map { ClaudeError.usageLimit(resetsAt: $0.reset, $0.limit) }
                #expect(UsageLimit.error(in: text, status: status, info: info) == swift, "\(text.debugDescription) \(String(describing: info))")
            }
            #expect(UsageLimit.inWords(text).phrase == UsageLimitInSwift.phraseInWords(text))
            #expect(ClaudeError.Reason(in: text, status: status) == UsageLimitInSwift.reason(in: text, status: status, otherwise: .other), "\(text.debugDescription)")
        }
    }

    @Test func modelsArePickedTheSame() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<3_000 {
            let models = (0..<Int.random(in: 0...6, using: &random)).map { AssistantModel(Self.text(&random, of: ["gemini", "opus", "-", "-", "4", "5.6", ".", "2x", "é", "٤"], most: 5), "\($0)") }
            let id = Self.text(&random, of: ["gemini", "opus", "-", "4", "5.6"], most: 4), choice = Bool.random() ? id : nil
            #expect(AssistantModel.newest(models) == AssistantModelInSwift.newest(models), "\(models)")
            #expect(AssistantModel.pick(id, from: models) == AssistantModelInSwift.pick(id, from: models), "\(id) \(models)")
            let provider = ClaudeCLI.Provider.copilot, blood = provider.model(for: choice, in: models)
            #expect(blood == AssistantModelInSwift.model(for: choice, in: models, defaultModel: provider.defaultModel, lastResort: provider.lastResort))
            let lines = ["low", "medium", "high"].shuffled().map { "gemini-\(id)-\($0)\tName (\(Bool.random() ? "Low" : "High"))" } + models.map(\.id)
            #expect(ClaudeCLI.agyModels(in: lines) == AssistantModelInSwift.agyModels(in: lines), "\(lines)")
        }
    }

    /// Requests that overlap and end in any way, against the same in Swift after every step.
    @Test func pausesAreTheSame() {
        var random = SystemRandomNumberGenerator()
        let keys = [RequestPauses.Key(model: "claude-opus-5-6"), .init(model: "haiku"), .init(model: "claude-opus-5-6", usesTools: true), .init(model: "main")]
        for _ in 0..<150 {
            var blood = RequestPauses(), swift = RequestPauses(), open: [RequestPauses.Ticket] = [], now = Date(timeIntervalSinceReferenceDate: 800_000_000.123)
            for _ in 0..<60 {
                now += [0, 0, 0.1, 1, 5, 31, 65, 310].randomElement(using: &random)!
                let key = keys.randomElement(using: &random)!
                if !open.isEmpty, Int.random(in: 0..<3, using: &random) > 0 {
                    let ticket = open.remove(at: Int.random(in: 0..<open.count, using: &random))
                    let outcome: RequestPauses.Outcome = switch Int.random(in: 0..<10, using: &random) {
                    case 0..<2: .worked
                    case 2: .unknown
                    case 3: .failed(.usageLimit(resetsAt: Bool.random() ? nil : now + 100, [nil, UsageLimit(kind: .model, model: "Opus"), UsageLimit(kind: .weekly)].randomElement(using: &random)!))
                    case 4...5: .failed(.failed("Overloaded", .overloaded))
                    default: .failed(.timedOut)
                    }
                    blood.end(ticket, outcome, now: now)
                    swift.endInSwift(ticket, outcome, now: now)
                } else {
                    let job = RequestJob.allCases.randomElement(using: &random)!, isByHand = Int.random(in: 0..<8, using: &random) == 0
                    let one = blood.begin(key, job: job, isByHand: isByHand, now: now), other = swift.beginInSwift(key, job: job, isByHand: isByHand, now: now)
                    #expect(one?.tries == other?.tries)
                    if let one { open.append(one) }
                }
                #expect(blood.pause == swift.pauseInSwift)
                #expect(keys.map { blood.isPaused($0, now: now) } == keys.map { swift.isPausedInSwift($0, now: now) })
            }
        }
    }
}
