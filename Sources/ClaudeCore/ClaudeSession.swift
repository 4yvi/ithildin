import Foundation

/// A running Claude Code, as far as its hooks tell.
public struct ClaudeSession: Equatable, Sendable, Identifiable {
    public struct Steps: Equatable, Sendable {
        public var done, total: Int

        public init(done: Int, total: Int) {
            self.done = done
            self.total = total
        }
    }

    /// A permission that can be given from the notch.
    public struct Request: Equatable, Sendable, Identifiable {
        /// The answer goes to exactly this one, never to what has come instead of it.
        public var id: String
        /// What Claude wants to do.
        public var question: ShownText
        /// What "Always" would allow. Nil when there is nothing to remember.
        public var rules: String?

        public init(id: String, question: ShownText, rules: String? = nil) {
            self.id = id
            self.question = question
            self.rules = rules
        }
    }

    public var id: String
    /// The name of the folder.
    public var project: String
    /// The bundle identifier of the program the session runs in.
    public var host: String?
    public var status: SessionStatus
    public var steps: Steps?
    /// What it asks or what went wrong, in one line.
    public var note: String?
    /// The oldest one that waits.
    public var request: Request?
    /// When the status or the request became what it is.
    public var updatedAt: Date

    public init(
        id: String, project: String, host: String? = nil, status: SessionStatus, steps: Steps? = nil, note: String? = nil,
        request: Request? = nil, updatedAt: Date
    ) {
        self.id = id
        self.project = project
        self.host = host
        self.status = status
        self.steps = steps
        self.note = note
        self.request = request
        self.updatedAt = updatedAt
    }
}

public enum PermissionDecision: Equatable, Sendable {
    case allow, always, deny
    /// No answer: Claude asks in the terminal.
    case pass
}

/// Whether Claude Code reports to the app.
public enum HookStatus: Equatable, Sendable {
    case notInstalled, partial, installed
}
