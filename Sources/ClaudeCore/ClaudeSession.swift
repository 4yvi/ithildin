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

    public var id: String
    /// The name of the folder.
    public var project: String
    /// The bundle identifier of the program the session runs in.
    public var host: String?
    public var status: SessionStatus
    public var steps: Steps?
    /// What it asks for or what went wrong, in one line.
    public var note: String?
    /// Whether "Always" has something to remember.
    public var canAllowAlways: Bool
    public var updatedAt: Date

    public init(
        id: String, project: String, host: String? = nil, status: SessionStatus, steps: Steps? = nil, note: String? = nil,
        canAllowAlways: Bool = false, updatedAt: Date
    ) {
        self.id = id
        self.project = project
        self.host = host
        self.status = status
        self.steps = steps
        self.note = note
        self.canAllowAlways = canAllowAlways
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
