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
        let line = message?.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        self.message = line.isEmpty ? nil : String(line.prefix(200))
    }

    /// For the programs that say no more than that there is one.
    static func inWords(_ detail: String) -> UsageLimit {
        let text = detail.lowercased()
        let phrase: Phrase = text.contains("usage limit") ? .usageLimit : text.contains("rate limit") ? .rateLimit
            : text.contains("quota") || text.contains("resource_exhausted") ? .quota : .status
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
        status == "rejected" && isUsingOverage != true && overageInUse != true && !["allowed", "allowed_warning"].contains(overageStatus)
    }
}

extension UsageLimit {
    /// Whether a failed run of Claude Code came up against a limit. Its words come first, because the flag may be from an earlier
    /// request of the same run. `status` is that of the failed request; without one the request may never have arrived.
    static func error(in text: String, status: Int?, info: RateLimitInfo?) -> ClaudeError? {
        let info = info?.refuses == true ? info : nil
        let (phrase, model) = phrase(in: text)
        let isRefused = info != nil && (status == 429 || status == nil && !soundsLikeTheNetwork(text))
        guard phrase != .none || isRefused else { return nil }

        var limit = UsageLimit(model: model, phrase: phrase, isFlagged: info != nil, message: text)
        limit.kind = switch phrase {
        case .spendLimit, .budget, .creditBalance, .usageCredits: .spending
        case .sessionLimit: .fiveHour
        case .weeklyLimit: .weekly
        case .modelLimit: .model
        default:
            switch info?.rateLimitType {
            case "five_hour": .fiveHour
            case "seven_day": .weekly
            case "seven_day_opus", "seven_day_sonnet": .model
            case "overage": .spending
            case nil: info?.errorCode == "credits_required" ? .spending : .unknown
            default: .other
            }
        }
        if limit.kind == .model, model == nil { limit.model = info?.rateLimitType == "seven_day_opus" ? "Opus" : "Sonnet" }
        // Whatever ran out besides, the plan's own window opens again then.
        let reset = info.flatMap { $0.rateLimitType == "overage" ? $0.overageResetsAt ?? $0.resetsAt : $0.resetsAt }.map(Date.init(timeIntervalSince1970:))
        #if os(macOS)
        let names = ["five_hour", "seven_day", "seven_day_opus", "seven_day_sonnet", "seven_day_overage_included", "overage"]
        let type = info?.rateLimitType.map { names.contains($0) ? $0 : "other" } ?? "none"
        log.notice("""
            Usage limit: \(limit.kind.rawValue, privacy: .public), phrase \(phrase.rawValue, privacy: .public), flagged \(info != nil, privacy: .public), \
            type \(type, privacy: .public), status \(status ?? 0, privacy: .public), resets \(reset?.description ?? "unknown", privacy: .public): \(text, privacy: .private)
            """)
        #endif
        return .usageLimit(resetsAt: reset, limit)
    }

    /// What the error reference of Claude Code lists under usage limits (code.claude.com/docs/en/errors).
    static func phrase(in text: String) -> (Phrase, model: String?) {
        let text = text.lowercased()
        func mentions(_ phrases: String...) -> Bool { phrases.contains(where: text.contains) }
        // A short throttle of the server, a gateway that can't tell, and a model that the plan never had.
        if mentions("not your usage limit", "spend limit unavailable", "usage credits required", "requires usage credits") { return (.none, nil) }
        // First, because these may also say when the session limit resets.
        if mentions("spend limit", "individual usage limit", "monthly usage limit") { return (.spendLimit, nil) }
        if mentions("shared budget", "group's budget") { return (.budget, nil) }
        if mentions("credit balance") { return (.creditBalance, nil) }
        if mentions("usage credits") { return (.usageCredits, nil) }
        if mentions("session limit") { return (.sessionLimit, nil) }
        if mentions("weekly limit") { return (.weeklyLimit, nil) }
        if let model = text.firstMatch(of: /\b(opus|sonnet|haiku|fable) limit/) { return (.modelLimit, String(model.1).capitalized) }
        if mentions("hit your limit") { return (.hitLimit, nil) }
        if mentions("usage limit") { return (.usageLimit, nil) }
        return (.none, nil)
    }

    private static func soundsLikeTheNetwork(_ text: String) -> Bool {
        let text = text.lowercased()
        return ["connect", "timed out", "timeout", "internet", "network", "can't reach", "socket", "stalled", "stopped arriving", "econn", "enotfound", "went to sleep"].contains(where: text.contains)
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
