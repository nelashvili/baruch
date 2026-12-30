import BaruchNotes
import Foundation

/// What Usage.swift and CallTally.swift decided before it moved to Blood (usage.blood). It answers when the core fails, and stays for one
/// release.
enum UsageInSwift {
    static func step(_ measure: UsageMeasure) -> Int {
        switch measure {
        case .amount(let count): switch count { case 0: 0; case ...5: 1; case ...20: 2; default: 3 }
        case .requests(let count): switch count { case 0: 0; case ...25: 1; case ...100: 2; case ...300: 3; default: 4 }
        case .tokens(let count): switch count { case 0: 0; case ..<100_000: 1; case ..<500_000: 2; case ..<2_000_000: 3; default: 4 }
        case .length(let seconds): switch seconds / 60 { case ..<5: 0; case ..<15: 1; case ..<30: 2; case ..<60: 3; default: 4 }
        }
    }

    static func values(_ call: CallTally.Counted) -> [UsageEvent.Key: UsageValue] {
        func count(_ kind: LookupKind) -> UsageValue { .rough(call.lookups.count { $0.kind == kind }) }
        let tokens = call.tokens
        var values: [UsageEvent.Key: UsageValue] = [
            .length: .name(CallTally.Length(call.seconds)),
            .answersSuggested: .rough(max(0, call.answers.count - call.asked)), .answersAsked: .rough(call.asked), .answersFailed: .rough(call.answers.count { if case .failed = $0 { true } else { false } }),
            .accountLookups: count(.accounts), .webLookups: count(.web), .fileLookups: count(.files),
            .lookupsFound: .rough(call.lookups.count { $0.state == .found }),
            .lookupsFailed: .rough(call.lookups.count { if case .failed = $0.state { true } else { false } }),
            .problems: .rough(call.problems), .requests: .name(CallTally.Requests(call.requests)), .topics: .rough(call.topics),
        ]
        if tokens > 0 || call.requests == 0 { values[.tokens] = .name(CallTally.Tokens(tokens)) }
        return values
    }

    /// Nil if it was told already, or else whether to say which AI it was.
    static func tells(_ new: Usage.Problem, after told: [Usage.Problem]) -> Bool? {
        func key(_ problem: Usage.Problem) -> [String] {
            if let limit = problem.limit { return [problem.code.rawValue, limit.rawValue] }
            return [problem.area.rawValue, problem.code.rawValue, problem.system.map { "\($0)" } ?? ""]
        }
        guard !told.contains(where: { key($0) == key(new) }) else { return nil }
        return [.account, .notes, .liveNotes, .answer, .lookup, .translation, .names, .briefing].contains(new.area)
    }
}
