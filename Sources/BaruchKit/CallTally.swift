import BaruchBlood
import BaruchCore
import BaruchNotes
import Foundation

/// Counts what happened in one call, for `Usage`. It is asked to look every two seconds, because what is on screen can go again.
@MainActor
final class CallTally {
    /// Answers the user pressed the button for.
    var asked = 0
    var fellBehind = false
    /// Everything the AI was asked for this call: see `CountingAssistant`.
    let requests = RequestCounter()
    private var answers: [Answer.ID: Answer.State] = [:]
    private var lookups: [Lookup.ID: (kind: LookupKind?, state: Lookup.State)] = [:]
    private var translated = 0

    func look(at notes: CallNotes?, translated count: Int, translationProblems: [any Error]) {
        if let notes {
            for answer in notes.answers {
                if case .failed(let error) = answer.state { Usage.problem(.answer, error) }
                answers[answer.id] = answer.state
            }
            // One that was given up before it was written doesn't count.
            let shown = Set(notes.answers.map(\.id))
            answers = answers.filter { $0.value != .writing || shown.contains($0.key) }
            for lookup in notes.lookups.shown + notes.lookups.ended.values {
                lookups[lookup.id] = (lookup.kind, lookup.state)
                if case .failed(let error) = lookup.state { Usage.problem(.lookup, error) }
            }
            if let error = notes.notesError { Usage.problem(.liveNotes, error) }
            // Hints and what is looked into about the call fail without a word, and the rest isn't tried after that.
            if let pause = notes.pause { Usage.problem(UsageArea(pause.job), pause.error) }
        }
        for error in translationProblems { Usage.problem(.translation, error) }
        translated = max(translated, count)
    }

    /// Nothing about the talk itself, such as its language or how many took part.
    func values(ending: Ending, began: Date?, isKept: Bool) -> [UsageEvent.Key: UsageValue] {
        let jobs = requests.tally, total = jobs.total
        let counted = Counted(seconds: began.map { Date().timeIntervalSince($0) } ?? 0, answers: Array(answers.values), asked: asked, lookups: Array(lookups.values), requests: total.requests,
                              topics: jobs[.topic].requests, tokens: total.usage.inputTokens + total.usage.outputTokens, problems: Usage.problemCount)
        var values = counted.values
        (values[.ended], values[.isKept], values[.fellBehind], values[.isTranslated]) = (.name(ending), .flag(isKept), .flag(fellBehind), .flag(translated > 0))
        return values
    }

    /// What the values are made from: only numbers, and names from lists.
    struct Counted {
        var seconds: TimeInterval
        var answers: [Answer.State]
        var asked: Int
        var lookups: [(kind: LookupKind?, state: Lookup.State)]
        var requests, topics, tokens, problems: Int

        /// Told roughly. The steps are in usage.blood.
        var values: [UsageEvent.Key: UsageValue] {
            CoreFunction.usageCall.ask {
                $0.put(seconds)
                $0.put(answers) {
                    switch $1 {
                    case .writing: $0.put(count: 0)
                    case .done: $0.put(count: 1)
                    case .failed: $0.put(count: 2)
                    }
                }
                $0.put(asked)
                $0.put(lookups) {
                    $0.put($1.kind) { $0.put($1) }
                    switch $1.state {
                    case .looking: $0.put(count: 0)
                    case .found: $0.put(count: 1)
                    case .nothing: $0.put(count: 2)
                    case .failed: $0.put(count: 3)
                    }
                }
                $0.put(requests)
                $0.put(topics)
                $0.put(tokens)
                $0.put(problems)
            } read: {
                var values: [UsageEvent.Key: UsageValue] = [.length: .name(try $0.name(of: Length.self))]
                for key in [UsageEvent.Key.answersSuggested, .answersAsked, .answersFailed, .accountLookups, .webLookups, .fileLookups, .lookupsFound, .lookupsFailed, .problems] {
                    values[key] = .name(try $0.name(of: UsageAmount.self))
                }
                values[.requests] = .name(try $0.name(of: Requests.self))
                values[.topics] = .name(try $0.name(of: UsageAmount.self))
                // An AI that was asked and told no number didn't use none.
                values[.tokens] = try $0.optional { .name(try $0.name(of: Tokens.self)) }
                return values
            } orSwift: { UsageInSwift.values(self) }
        }
    }

    /// How a call ended.
    enum Ending: String, UsageName { case user, byItself = "by_itself", appQuit = "app_quit", baruchQuit = "baruch_quit", problem }

    /// A call has far more of these than of anything else that is counted, so they have steps of their own.
    enum Requests: String, UsageName {
        case none = "0", to25 = "1_to_25", to100 = "26_to_100", to300 = "101_to_300", over300 = "over_300"
        init(_ count: Int) { self = .init(.requests(count)) }
    }

    /// Read and written together.
    enum Tokens: String, UsageName {
        case none = "0", under100k = "under_100k", to500k = "100k_to_500k", to2m = "500k_to_2m", over2m = "over_2m"
        init(_ count: Int) { self = .init(.tokens(count)) }
    }

    enum Length: String, UsageName {
        case under5 = "under_5_min", to15 = "5_to_15_min", to30 = "15_to_30_min", to60 = "30_to_60_min", over60 = "over_60_min"
        init(_ seconds: TimeInterval) { self = .init(.length(seconds)) }
    }
}
