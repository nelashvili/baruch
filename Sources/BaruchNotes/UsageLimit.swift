import BaruchBlood
import Foundation
#if os(macOS)
import os

private let log = Logger(subsystem: "com.elashvili.baruch", category: "limits")
#endif

/// Which limit of the user's plan was reached, and what showed it. What the program reported in its own words is only for the
/// screen: everything else is from a fixed list.
public struct UsageLimit: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case fiveHour = "five_hour", weekly
        /// Of one model only (`model`). The others still work.
        case model = "one_model"
        /// Money: a spending limit, a shared budget, or no credits left.
        case spending
        /// The program named one that Baruch doesn't know.
        case other
        /// It didn't say.
        case unknown
    }

    /// The words that gave it away, for telling later whether they were taken the right way.
    public enum Phrase: String, CaseIterable, Sendable {
        case spendLimit = "spend_limit", budget, creditBalance = "credit_balance", usageCredits = "usage_credits"
        case sessionLimit = "session_limit", weeklyLimit = "weekly_limit", modelLimit = "model_limit"
        case hitLimit = "hit_limit", usageLimit = "usage_limit", rateLimit = "rate_limit", quota
        /// Only the number of the error.
        case status = "http_status"
        case none
    }

    public var kind = Kind.unknown
    /// Such as "Opus", for a limit of one model.
    public var model: String?
    public var phrase = Phrase.none
    /// Claude Code's own flag said that requests are refused.
    public var isFlagged = false
    /// The first line of what the program said.
    public var message: String?

    public init(kind: Kind = .unknown, model: String? = nil, phrase: Phrase = .none, isFlagged: Bool = false, message: String? = nil) {
        (self.kind, self.model, self.phrase, self.isFlagged) = (kind, model, phrase, isFlagged)
        self.message = message.flatMap { text in CoreFunction.limitMessage.ask { $0.put(text) } read: { try $0.optional { try $0.text() } } orSwift: { UsageLimitInSwift.message(text) } }
    }

    /// For the programs that say no more than that there is one.
    static func inWords(_ detail: String) -> UsageLimit {
        let phrase = CoreFunction.limitPhraseInWords.ask { $0.put(detail) } read: { try $0.phrase() } orSwift: { UsageLimitInSwift.phraseInWords(detail) }
        return .init(phrase: phrase, message: detail)
    }
}

/// `rate_limit_info` in Claude Code's output, from the types of its SDK (0.3.358, for Claude Code 2.1.358).
struct RateLimitInfo: Decodable, Equatable {
    /// `allowed`, `allowed_warning` or `rejected`. The last one also while extra usage pays for the requests, which then go through.
    var status: String?
    var resetsAt: Double?
    /// `five_hour`, `seven_day`, `seven_day_opus`, `seven_day_sonnet`, `seven_day_overage_included` or `overage`.
    var rateLimitType: String?
    var overageStatus: String?
    var overageResetsAt: Double?
    var isUsingOverage: Bool?
    var overageInUse: Bool?
    /// `credits_required`: the plan is used up, and only credits would pay for more.
    var errorCode: String?

    var refuses: Bool {
        CoreFunction.limitRefuses.ask { $0.put(self) } read: { try $0.bool() } orSwift: { UsageLimitInSwift.refuses(self) }
    }
}

extension UsageLimit {
    /// Whether a failed run of Claude Code came up against a limit. Its words come first, because the flag may be from an earlier
    /// request of the same run. `status` is that of the failed request; without one the request may never have arrived.
    static func error(in text: String, status: Int?, info: RateLimitInfo?) -> ClaudeError? {
        let found: (limit: UsageLimit, reset: Date?)? = CoreFunction.limitIn.ask {
            $0.put(text)
            $0.put(status)
            $0.put(info) { $0.put($1) }
        } read: {
            try $0.optional {
                let kind = try $0.count(), model = try $0.optional { try $0.text() }, phrase = try $0.phrase(), isFlagged = try $0.bool()
                guard UsageLimit.Kind.allCases.indices.contains(kind) else { throw CoreError.unreadable }
                let limit = UsageLimit(kind: UsageLimit.Kind.allCases[kind], model: model, phrase: phrase, isFlagged: isFlagged, message: text)
                return (limit: limit, reset: try $0.optional { try $0.double() }.map(Date.init(timeIntervalSince1970:)))
            }
        } orSwift: { UsageLimitInSwift.limit(in: text, status: status, info: info) }
        guard let (limit, reset) = found else { return nil }
        #if os(macOS)
        let names = ["five_hour", "seven_day", "seven_day_opus", "seven_day_sonnet", "seven_day_overage_included", "overage"]
        let type = limit.isFlagged ? info?.rateLimitType.map { names.contains($0) ? $0 : "other" } ?? "none" : "none"
        log.notice("""
            Usage limit: \(limit.kind.rawValue, privacy: .public), phrase \(limit.phrase.rawValue, privacy: .public), flagged \(limit.isFlagged, privacy: .public), \
            type \(type, privacy: .public), status \(status ?? 0, privacy: .public), resets \(reset?.description ?? "unknown", privacy: .public): \(text, privacy: .private)
            """)
        #endif
        return .usageLimit(resetsAt: reset, limit)
    }

    /// What the error reference of Claude Code lists under usage limits (code.claude.com/docs/en/errors).
    static func phrase(in text: String) -> (Phrase, model: String?) {
        CoreFunction.limitPhrase.ask { $0.put(text) } read: { (try $0.phrase(), try $0.optional { try $0.text() }) } orSwift: { UsageLimitInSwift.phrase(in: text) }
    }

    /// A whole sentence. `name` is the AI's, such as "Claude".
    func sentence(for name: String) -> String {
        switch kind {
        case .fiveHour: String(localized: "Your \(name) five-hour limit is reached.")
        case .weekly: String(localized: "Your \(name) weekly limit is reached.")
        case .model: String(localized: "Your \(name) limit for \(model ?? "") is reached.")
        case .spending: String(localized: "Your \(name) spending limit is reached, or its credits are used up.")
        case .other, .unknown: message.map { String(localized: "Your \(name) usage limit is reached. \(name) says: \($0)") } ?? String(localized: "Your \(name) usage limit is reached.")
        }
    }
}

extension Unpacker {
    fileprivate mutating func phrase() throws -> UsageLimit.Phrase {
        let place = try count()
        guard UsageLimit.Phrase.allCases.indices.contains(place) else { throw CoreError.unreadable }
        return UsageLimit.Phrase.allCases[place]
    }
}

extension Packer {
    fileprivate mutating func put(_ info: RateLimitInfo) {
        put(info.status)
        put(info.resetsAt) { $0.put($1) }
        put(info.rateLimitType)
        put(info.overageStatus)
        put(info.overageResetsAt) { $0.put($1) }
        put(info.isUsingOverage) { $0.put($1) }
        put(info.overageInUse) { $0.put($1) }
        put(info.errorCode)
    }
}
