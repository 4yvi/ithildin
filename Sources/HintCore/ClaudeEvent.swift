import Foundation

/// One line of what `claude -p --output-format stream-json` prints. The form is not promised to stay, so everything that is
/// not understood is `other`.
public enum ClaudeEvent: Equatable, Sendable {
    /// Comes after the first message, not at the start.
    case ready(tools: Int, servers: Int)
    case text(String)
    case retry(error: String, status: Int?, resetsAt: Date?)
    /// How it stands with the limit of the subscription. Comes also while everything is well.
    case limit(isReached: Bool, resetsAt: Date?)
    case result(ClaudeResult)
    case other

    /// Nil for a line that is not JSON.
    public init?(line: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        func date(_ value: Any?) -> Date? { (value as? Double).map(Date.init(timeIntervalSince1970:)) }
        self = .other
        switch (json["type"] as? String, json["subtype"] as? String) {
        case ("system", "init"):
            self = .ready(tools: (json["tools"] as? [Any])?.count ?? 0, servers: (json["mcp_servers"] as? [Any])?.count ?? 0)
        case ("system", "api_retry"):
            let limit = json["usage_limit"] as? [String: Any]
            self = .retry(error: json["error"] as? String ?? "", status: json["error_status"] as? Int, resetsAt: date(limit?["resets_at"]))
        case ("rate_limit_event", _):
            let info = json["rate_limit_info"] as? [String: Any]
            self = .limit(isReached: info?["status"] as? String == "rejected", resetsAt: date(info?["resetsAt"]))
        case ("stream_event", _):
            let delta = (json["event"] as? [String: Any])?["delta"] as? [String: Any]
            if delta?["type"] as? String == "text_delta", let text = delta?["text"] as? String { self = .text(text) }
        case ("result", _):
            let usage = json["usage"] as? [String: Any]
            let tokens = ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"].compactMap { usage?[$0] as? Int }
            self = .result(ClaudeResult(
                text: json["result"] as? String ?? "", isError: json["is_error"] as? Bool ?? false, status: json["api_error_status"] as? Int,
                inputTokens: tokens.isEmpty ? nil : tokens.reduce(0, +), cachedTokens: usage?["cache_read_input_tokens"] as? Int ?? 0,
                outputTokens: usage?["output_tokens"] as? Int ?? 0
            ))
        default: break
        }
    }
}

/// The end of one answer.
public struct ClaudeResult: Equatable, Sendable {
    public var text: String
    public var isError: Bool
    public var status: Int?
    /// All it has read for this answer, from its cache too.
    public var inputTokens: Int?
    /// Of these, what came from its cache.
    public var cachedTokens: Int
    public var outputTokens: Int

    public init(text: String, isError: Bool = false, status: Int? = nil, inputTokens: Int? = nil, cachedTokens: Int = 0, outputTokens: Int = 0) {
        self.text = text
        self.isError = isError
        self.status = status
        self.inputTokens = inputTokens
        (self.cachedTokens, self.outputTokens) = (cachedTokens, outputTokens)
    }
}

/// Why there is no answer, as far as the words of Claude Code tell.
public enum ClaudeRefusal: Equatable, Sendable {
    case login, limit(until: Date?), busy

    /// `limit`: the last that was said about it before.
    public init(_ result: ClaudeResult, limit: (isReached: Bool, resetsAt: Date?)? = nil) {
        let text = result.text.lowercased()
        if result.status == 401 || result.status == 403 || text.contains("/login") || text.contains("invalid api key") {
            self = .login
        } else if result.status == 429 || limit?.isReached == true || text.contains("usage limit") || text.contains("hit your limit") {
            self = .limit(until: limit?.resetsAt)
        } else {
            self = .busy
        }
    }

    /// Of a try that will be repeated. Nil when it is worth waiting for.
    public init?(retry error: String, status: Int?, resetsAt: Date?) {
        if ["authentication_failed", "oauth_org_not_allowed"].contains(error) || status == 401 || status == 403 {
            self = .login
        } else if ["rate_limit", "billing_error"].contains(error) || status == 429 {
            self = .limit(until: resetsAt)
        } else {
            return nil
        }
    }
}
