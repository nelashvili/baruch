import Foundation

// The pure parts of Lookup.swift before they moved to Blood (found_facts.blood, cues.blood). They answer when the core fails, and stay for
// one release.

enum LookupInSwift {
    static func isCovered(_ fact: Lookup.Fact, by other: Lookup.Fact) -> Bool {
        let (text, source) = (fact.text, fact.source)
        func words(_ text: String) -> [String] { text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
        let months: Set = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec", "re", "fwd"]
        func place(_ source: String) -> Set<String> { Set(words(source)).filter { !$0.contains(where: \.isNumber) && !months.contains($0) } }
        let here = place(source), there = place(other.source), mine = words(text)
        guard !here.isEmpty, !there.isEmpty, here.isSubset(of: there) || there.isSubset(of: here) else { return false }
        return !mine.isEmpty && mine == words(other.text)
    }

    static func facts(in reply: String, most: Int = 3) -> [Lookup.Fact] {
        guard !reply.contains(Prompts.nothingFound) else { return [] }
        return Array(reply.split(whereSeparator: \.isNewline).compactMap { line -> Lookup.Fact? in
            guard let match = try? /\s*[-•*]\s+(.+?)\s*\[((?:[^\[\]]|\[[^\[\]]*\])+)\]\.?\s*/.wholeMatch(in: line) else { return nil }
            return Lookup.Fact(text: String(match.1.prefix(300)), source: String(match.2.prefix(100)))
        }.prefix(most))
    }

    static func facts(in reply: String, from excerpts: [CallFiles.Excerpt]) -> [Lookup.Fact] {
        facts(in: reply).compactMap { fact in
            let numbers = fact.source.matches(of: /\d+/).compactMap { Int($0.output) }
            guard let number = numbers.first(where: { excerpts.indices.contains($0 - 1) }) else { return nil }
            var found = Lookup.Fact(text: fact.text, source: excerpts[number - 1].source)
            found.file = excerpts[number - 1].file
            return found
        }
    }

    static func fresh(_ facts: [Lookup.Fact], known: [Lookup.Fact], most: Int) -> [Lookup.Fact] {
        var fresh: [Lookup.Fact] = []
        for fact in facts where fresh.count < most && !(known + fresh).contains(where: { isCovered(fact, by: $0) }) { fresh.append(fact) }
        return fresh
    }

    static func isSame(_ a: String, _ b: String) -> Bool {
        func words(_ text: String) -> Set<String> { Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)) }
        let small: Set = ["the", "a", "an", "of", "for", "in", "on", "at", "is", "are", "was", "were", "what", "של", "את", "מה"]
        let a = words(a).subtracting(small), b = words(b).subtracting(small)
        return !a.isEmpty && a == b
    }

    static func line(_ text: String, most: Int) -> String { String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(most)) }

    static func isPrivate(_ query: String) -> Bool {
        query.contains(/\S@\S|https?:|www\./.ignoresCase())
            || query.contains(/\b(?:site|inurl|intitle|allinurl|allintitle|filetype|ext|cache|related):/.ignoresCase())
            || query.matches(of: /\d[\d \-]{6,}\d/).contains {
                $0.output.wholeMatch(of: /(?:(?:19|20)\d\d(?:-\d\d?-\d\d?)?|\d\d?-\d\d?-(?:19|20)\d\d)(?:[ \-]+(?:(?:19|20)\d\d(?:-\d\d?-\d\d?)?|\d\d?-\d\d?-(?:19|20)\d\d))?/) == nil
            }
            || SplitNumber.isIn(query)
    }

    static func unseen(_ topic: MatterDecision.Topic, after earlier: [MatterDecision.Topic]) -> MatterDecision.Topic? {
        let (query, web, wantsCV) = (topic.query, topic.web, topic.wantsCV)
        let same = earlier.last { isSame($0.query, query) }
        let needsWeb = !web.isEmpty && same?.web.isEmpty != false && !earlier.contains { isSame($0.web, web) }
        let needsCV = wantsCV && !earlier.contains(where: \.wantsCV)
        guard !query.isEmpty && same == nil || needsWeb || needsCV else { return nil }
        var topic = topic
        if !needsWeb { topic.web = "" }
        // Once a call: it would only bring the same again.
        topic.wantsCV = needsCV
        if query.isEmpty { topic.query = needsWeb ? web : earlier.last?.query ?? "" }
        return topic.query.isEmpty ? nil : topic
    }

    static func isRightForWeb(_ reply: String) -> Bool {
        reply.split(whereSeparator: \.isNewline).contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == Prompts.rightForWeb.lowercased() }
    }
}

enum LookupCueInSwift {
    static func isIn(_ text: String, language: NotesLanguage) -> Bool {
        if text.contains(ticket) { return true }
        let text = text.lowercased().replacingOccurrences(of: "’", with: "'")
        return text.contains(english) || language == .hebrew && text.contains(hebrew)
    }

    /// Such as BAR-123.
    nonisolated(unsafe) private static let ticket = /\b[A-Z]{2,}-\d+\b/.wordBoundaryKind(.simple)

    nonisolated(unsafe) private static let english: Regex<AnyRegexOutput> = {
        let someone = "(?:let me|lemme|let's|i'll|i will|i'm (?:going to|gonna)|i can|i could|i should|i need to|i have to|i'd have to|we'll|we can|we should|we need to|someone should)"
        let paper = "(?:doc|document|deck|ticket|spreadsheet|sheet|contract|proposal|invoice|thread|email|slides|report|pr|pull request)"
        return try! Regex("""
        \\b\(someone) (?:\\w+ ){0,2}(?:check|look|find|search|dig|pull|see|verify|confirm|google|track)\\b\
        |\\b(?:i'm|i am|we're) (?:just |still )?(?:looking for|looking at|trying to find|trying to remember|checking|searching)\\b\
        |\\b(?:can't|cannot|don't|do not) (?:quite |really )?(?:remember|recall|find)\\b|\\b(?:don't|do not) (?:know|have) (?:what|when|who|which|where|how|the)\\b\
        |\\bnot sure (?:what|when|who|which|where|if|how)\\b|\\bwhere(?:'s| is) (?:that|the|my|our)\\b\
        |\\blook(?:ing)? (?:that|it|this|them) up\\b|\\b(?:the|that|our|your|a) (?:\\w+ )?\(paper) (?:about|on|from|with|for|we|you|i|that)\\b
        """).wordBoundaryKind(.simple)
    }()

    nonisolated(unsafe) private static let hebrew = /\bו?ש?(אבדוק|נבדוק|תבדוק|בודק|בודקת|לבדוק|אחפש|נחפש|מחפש|מחפשת|לחפש|אמצא|למצוא|אסתכל|נסתכל)\b|\bלא (זוכר|זוכרת|זוכרים|מוצא|מוצאת|מוצאים|בטוח|בטוחה|בטוחים)\b|\bאיפה ה/
        .wordBoundaryKind(.simple)
}
