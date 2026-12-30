import Foundation

/// The pure parts of UsageLimit.swift and `ClaudeError.Reason` before they moved to Blood (limits.blood). They answer when the core fails, and
/// stay for one release.
enum UsageLimitInSwift {
    typealias Phrase = UsageLimit.Phrase

    static func message(_ message: String) -> String? {
        let line = message.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return line.isEmpty ? nil : String(line.prefix(200))
    }

    static func phraseInWords(_ detail: String) -> Phrase {
        let text = detail.lowercased()
        return text.contains("usage limit") ? .usageLimit : text.contains("rate limit") ? .rateLimit
            : text.contains("quota") || text.contains("resource_exhausted") ? .quota : .status
    }

    static func refuses(_ info: RateLimitInfo) -> Bool {
        info.status == "rejected" && info.isUsingOverage != true && info.overageInUse != true && !["allowed", "allowed_warning"].contains(info.overageStatus)
    }

    static func limit(in text: String, status: Int?, info: RateLimitInfo?) -> (limit: UsageLimit, reset: Date?)? {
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
        return (limit, reset)
    }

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

    static func reason(in detail: String, status: Int?, otherwise: ClaudeError.Reason) -> ClaudeError.Reason {
        let text = detail.lowercased()
        func mentions(_ phrases: String...) -> Bool { phrases.contains(where: text.contains) }
        return if status == 529 || mentions("overloaded") { .overloaded }
            else if mentions("prompt is too long") { .tooLong }
            else if mentions("selected model") || mentions("model") && mentions("is not available") { .noModel }
            else if mentions("connection error", "unable to connect", "no connection", "fetch failed", "network error", "enotfound", "econnrefused",
                             "econnreset", "etimedout", "error sending request") { .noConnection }
            else if status.map({ $0 >= 500 }) ?? mentions("internal server error", "api error: 5") { .serverError }
            else if status.map({ (400..<500).contains($0) }) ?? mentions("api error: 4") { .requestRefused }
            else { otherwise }
    }
}
