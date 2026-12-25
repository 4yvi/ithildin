/// What a Claude Code session is doing.
public enum SessionStatus: String, Codable, Sendable {
    case idle, working
    /// Needs a permission, which can be given from the notch.
    case waiting
    /// Has a question that only the terminal can answer.
    case question
    case done, failed
}
