import BaruchCore
import BaruchNotes
import Foundation

/// Counts what happened in one call, for `Usage`. It is asked to look every two seconds, because what is on screen can go again.
@MainActor
final class CallTally {
    /// Answers the user pressed the button for.
    var asked = 0
    var fellBehind = false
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
        return [
            .ended: .name(ending), .length: .name(Length(began.map { Date().timeIntervalSince($0) } ?? 0)), .isKept: .flag(isKept), .fellBehind: .flag(fellBehind),
            .answersSuggested: .rough(max(0, answers.count - asked)), .answersAsked: .rough(asked), .answersFailed: .rough(answers.values.count { if case .failed = $0 { true } else { false } }),
            .accountLookups: count(.accounts), .webLookups: count(.web), .fileLookups: count(.files),
            .lookupsFound: .rough(lookups.values.count { $0.state == .found }),
            .lookupsFailed: .rough(lookups.values.count { if case .failed = $0.state { true } else { false } }),
            .isTranslated: .flag(translated > 0), .problems: .rough(Usage.problemCount),
        ]
    }

    /// How a call ended.
    enum Ending: String, UsageName { case user, byItself = "by_itself", appQuit = "app_quit", baruchQuit = "baruch_quit", problem }

    enum Length: String, UsageName {
        case under5 = "under_5_min", to15 = "5_to_15_min", to30 = "15_to_30_min", to60 = "30_to_60_min", over60 = "over_60_min"
        init(_ seconds: TimeInterval) {
            self = switch seconds / 60 { case ..<5: .under5; case ..<15: .to15; case ..<30: .to30; case ..<60: .to60; default: .over60 }
        }
    }
}
