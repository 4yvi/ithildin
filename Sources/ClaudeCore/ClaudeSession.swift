import Foundation

/// A running Claude Code, as far as its hooks and its own notes tell.
public struct ClaudeSession: Equatable, Sendable, Identifiable {
    public struct Steps: Equatable, Sendable {
        public var done, total: Int

        public init(done: Int, total: Int) {
            self.done = done
            self.total = total
        }
    }

    /// What "Always" would write down.
    public struct Rule: Equatable, Sendable {
        /// Where, in the order Claude Code reads them: this session, the owner's settings of the project, the settings
        /// everybody in the project shares, the owner's settings for everything.
        public enum Place: String, Sendable { case session, localSettings, projectSettings, userSettings }

        /// "Bash(npm run:*)", several with commas between them.
        public var names: String
        public var place: Place

        public init(_ names: String, _ place: Place) { (self.names, self.place) = (names, place) }
    }

    /// A permission that can be given from the notch.
    public struct Request: Equatable, Sendable, Identifiable {
        /// The answer goes to exactly this one, never to what has come instead of it.
        public var id: String
        /// What Claude wants to do.
        public var question: ShownText
        /// What "Always" would allow. Empty when there is nothing to remember.
        public var rules: [Rule]

        public init(id: String, question: ShownText, rules: [Rule] = []) {
            self.id = id
            self.question = question
            self.rules = rules
        }
    }

    public var id: String
    /// The name of the folder.
    public var project: String
    /// What Claude Code or the owner calls the session. Nil: it has no name of its own.
    public var name: String?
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
    /// When it was last at work. Nil: it still waits for its first task.
    public var workedAt: Date?
    /// Not one the owner talks to.
    public var isBackground = false
    /// It has finished, and the owner has not opened it or given it a new task since.
    public var isUnseen = false
    /// Its hooks have said nothing yet, so it is known only from the notes of Claude Code. It is no news.
    public var isSilent = false
    /// The process of Claude Code.
    public var pid: Int32?

    public init(
        id: String, project: String, name: String? = nil, host: String? = nil, status: SessionStatus, steps: Steps? = nil, note: String? = nil,
        request: Request? = nil, updatedAt: Date, workedAt: Date? = nil
    ) {
        self.id = id
        self.project = project
        self.name = name
        self.host = host
        self.status = status
        self.steps = steps
        self.note = note
        self.request = request
        self.updatedAt = updatedAt
        self.workedAt = workedAt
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
