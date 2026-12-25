/// What a Claude Code session is doing.
public enum SessionStatus: String, Codable, Sendable {
    case idle, working, waiting, question, done, failed
}
