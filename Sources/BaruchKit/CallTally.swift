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
        func count(_ kind: LookupKind) -> UsageValue { .rough(lookups.values.count { $0.kind == kind }) }
        let jobs = requests.tally, total = jobs.total
        let tokens = total.usage.inputTokens + total.usage.outputTokens
        var values: [UsageEvent.Key: UsageValue] = [
            .ended: .name(ending), .length: .name(Length(began.map { Date().timeIntervalSince($0) } ?? 0)), .isKept: .flag(isKept), .fellBehind: .flag(fellBehind),
            .answersSuggested: .rough(max(0, answers.count - asked)), .answersAsked: .rough(asked), .answersFailed: .rough(answers.values.count { if case .failed = $0 { true } else { false } }),
            .accountLookups: count(.accounts), .webLookups: count(.web), .fileLookups: count(.files),
            .lookupsFound: .rough(lookups.values.count { $0.state == .found }),
            .lookupsFailed: .rough(lookups.values.count { if case .failed = $0.state { true } else { false } }),
            .isTranslated: .flag(translated > 0), .problems: .rough(Usage.problemCount),
            .requests: .name(Requests(total.requests)), .topics: .rough(jobs[.topic].requests),
        ]
        // An AI that was asked and told no number didn't use none.
        if tokens > 0 || total.requests == 0 { values[.tokens] = .name(Tokens(tokens)) }
        return values
    }

    /// How a call ended.
    enum Ending: String, UsageName { case user, byItself = "by_itself", appQuit = "app_quit", baruchQuit = "baruch_quit", problem }

    /// A call has far more of these than of anything else that is counted, so they have steps of their own.
    enum Requests: String, UsageName {
        case none = "0", to25 = "1_to_25", to100 = "26_to_100", to300 = "101_to_300", over300 = "over_300"
        init(_ count: Int) { self = switch count { case 0: .none; case ...25: .to25; case ...100: .to100; case ...300: .to300; default: .over300 } }
    }

    /// Read and written together.
    enum Tokens: String, UsageName {
        case none = "0", under100k = "under_100k", to500k = "100k_to_500k", to2m = "500k_to_2m", over2m = "over_2m"
        init(_ count: Int) { self = switch count { case 0: .none; case ..<100_000: .under100k; case ..<500_000: .to500k; case ..<2_000_000: .to2m; default: .over2m } }
    }

    enum Length: String, UsageName {
        case under5 = "under_5_min", to15 = "5_to_15_min", to30 = "15_to_30_min", to60 = "30_to_60_min", over60 = "over_60_min"
        init(_ seconds: TimeInterval) {
            self = switch seconds / 60 { case ..<5: .under5; case ..<15: .to15; case ..<30: .to30; case ..<60: .to60; default: .over60 }
        }
    }
}
