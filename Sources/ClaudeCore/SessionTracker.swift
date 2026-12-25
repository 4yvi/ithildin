import Foundation

/// Follows all the sessions of Claude Code by their events. Knows no sockets and no clock.
public struct SessionTracker: Sendable {
    /// What has to be done with the hooks that wait.
    public struct Outcome: Equatable, Sendable {
        /// The request of this event is shown, its hook has to wait.
        public var isHeld = false
        /// Answered somewhere else: these hooks may go without a decision.
        public var released: [String] = []
    }

    private struct Request: Sendable {
        var shown: ClaudeSession.Request
        var tool: String
        var input: JSON?
        var suggestions: [JSON]
    }

    private struct Entry: Sendable {
        var id: String
        var project: String
        var host: String?
        var pid: Int32
        /// What the session does apart from its requests.
        var base = SessionStatus.idle
        var note: String?
        var list = StepList()
        var requests: [Request] = []
        var since: Date

        var status: SessionStatus { requests.isEmpty ? base : .waiting }

        var session: ClaudeSession {
            ClaudeSession(
                id: id, project: project, host: host, status: status, steps: list.steps(isWorking: status != .done && status != .idle),
                note: requests.isEmpty ? note : nil, request: requests.first?.shown, updatedAt: since
            )
        }
    }

    private static let mostSessions = 50
    /// Their answers need more than yes or no.
    private static let questions: Set = ["AskUserQuestion", "ExitPlanMode"]

    private var entries: [Entry] = []

    public init() {}

    public var sessions: [ClaudeSession] { entries.map(\.session) }
    public var pids: Set<Int32> { Set(entries.map(\.pid)) }

    // MARK: - Events

    /// `request` names the hook that waits for an answer. `canShow`: there is a place to show it at.
    public mutating func apply(_ envelope: HookEnvelope, request: String? = nil, canShow: Bool = true, now: Date) -> Outcome {
        let event = envelope.event
        if event.name == "SessionEnd" { return Outcome(released: remove { $0.id == event.session }) }
        var outcome = Outcome()
        if event.name == "SessionStart" && event.reason != "compact" {
            // The same program has begun another conversation.
            outcome.released = remove { $0.pid == envelope.pid && $0.id != event.session }
        }
        if !entries.contains(where: { $0.id == event.session }) {
            if entries.count >= Self.mostSessions, let oldest = entries.min(by: { $0.since < $1.since })?.id {
                outcome.released += remove { $0.id == oldest }
            }
            let folder = event.cwd.split(separator: "/").last.map(String.init) ?? "Claude Code"
            entries.append(Entry(id: event.session, project: ShownText.name(folder), pid: envelope.pid, since: now))
        }
        change(event.session, now) { entry in
            entry.pid = envelope.pid
            if let host = envelope.host { entry.host = host }
            let before = entry.requests
            outcome.isHeld = Self.apply(event, request: canShow ? request : nil, to: &entry)
            outcome.released += before.map(\.shown.id).filter { id in !entry.requests.contains { $0.shown.id == id } }
        }
        return outcome
    }

    private static func apply(_ event: HookEvent, request: String?, to entry: inout Entry) -> Bool {
        func turn(_ status: SessionStatus, note: String? = nil) { (entry.base, entry.note) = (status, note) }
        /// Only the session as a whole: other tools and agents may go on while one of them waits.
        func endTurn(_ status: SessionStatus, note: String? = nil) {
            entry.requests = []
            turn(status, note: note)
        }
        entry.list.read(event)
        let isOver = entry.base == .done || entry.base == .idle || entry.base == .failed
        switch event.name {
        case "SessionStart":
            if event.reason == "compact" { break }
            endTurn(.idle)
            entry.list = StepList()
        case "UserPromptSubmit":
            endTurn(.working)
            entry.list.beginTurn()
        case "PreToolUse":
            if event.tool.map(questions.contains) == true {
                turn(.question, note: question(event))
            } else if !(event.isFromAgent && isOver) {
                // An agent in the background does not wake up a session that has finished.
                turn(.working)
            }
        case "PostToolUse", "PostToolUseFailure":
            // It has run, so somebody has allowed it.
            if let index = entry.requests.firstIndex(where: { $0.tool == event.tool && $0.input == event.input }) {
                entry.requests.remove(at: index)
            }
            if !(event.isFromAgent && isOver) { turn(.working) }
        case "PermissionRequest": return ask(event, request: request, &entry)
        case "Notification": notify(event, &entry)
        case "Stop": endTurn(.done)
        case "StopFailure": endTurn(.failed, note: event.reason.map { ShownText.name($0.replacing("_", with: " "), longest: 80) })
        default: break
        }
        return false
    }

    private static func ask(_ event: HookEvent, request: String?, _ entry: inout Entry) -> Bool {
        let tool = event.tool ?? ""
        guard let request, !tool.isEmpty, !questions.contains(tool) else {
            // The words of a question are known already.
            if entry.base != .question { (entry.base, entry.note) = (.question, nil) }
            return false
        }
        let text = ShownText(PermissionReply.question(tool: tool, input: event.input))
        entry.base = .working
        entry.note = nil
        entry.requests.append(Request(
            shown: ClaudeSession.Request(id: request, question: text, rules: PermissionReply.rules(event.suggestions)),
            tool: tool, input: event.input, suggestions: event.suggestions
        ))
        return true
    }

    private static func notify(_ event: HookEvent, _ entry: inout Entry) {
        switch event.reason {
        case "permission_prompt", "elicitation_dialog":
            if entry.requests.isEmpty && entry.base != .question { (entry.base, entry.note) = (.question, nil) }
        case "idle_prompt":
            // Also comes a minute after the end. It is news only when the turn was interrupted, which nothing else tells.
            if entry.status == .working || entry.status == .waiting || entry.status == .question {
                entry.requests = []
                (entry.base, entry.note) = (.done, nil)
            }
        default: break
        }
    }

    /// The words of a question, for reading only.
    private static func question(_ event: HookEvent) -> String? {
        event.input?["questions"]?.items?.first?["question"]?.text.map { ShownText.name($0, longest: 160) }
    }

    // MARK: - Requests

    /// What the hook has to print. Nil when the request is not there any more, or was never offered this answer.
    public mutating func answer(_ decision: PermissionDecision, request id: String, now: Date) -> String? {
        guard let entry = entries.first(where: { $0.requests.contains { $0.shown.id == id } }),
              let request = entry.requests.first(where: { $0.shown.id == id }) else { return nil }
        if decision == .always && request.shown.rules.isEmpty { return nil }
        change(entry.id, now) { entry in
            entry.requests.removeAll { $0.shown.id == id }
            if decision == .pass { entry.base = .question }
        }
        return PermissionReply.stdout(decision, suggestions: request.suggestions)
    }

    /// The hook has gone by itself. `wasHeld`: it had been waiting, so the answer was given somewhere else.
    public mutating func close(request id: String, wasHeld: Bool, now: Date) {
        guard let entry = entries.first(where: { $0.requests.contains { $0.shown.id == id } }) else { return }
        change(entry.id, now) { entry in
            entry.requests.removeAll { $0.shown.id == id }
            if !wasHeld { entry.base = .question }
        }
    }

    /// An answer has not got through to the hook, so Claude asks in the terminal.
    public mutating func answerLost(session: String, now: Date) { change(session, now) { ($0.base, $0.note) = (.question, nil) } }

    /// There is nowhere to show them any more. They are left to the terminal.
    public mutating func releaseAll(now: Date) -> [String] {
        let waiting = entries.filter { !$0.requests.isEmpty }
        for entry in waiting {
            change(entry.id, now) { entry in
                entry.requests = []
                entry.base = .question
            }
        }
        return waiting.flatMap { $0.requests.map(\.shown.id) }
    }

    // MARK: - Sessions

    /// The end of a turn has been seen, or was long enough ago. Nil: of all the sessions.
    public mutating func settle(_ session: String? = nil, now: Date) {
        for entry in entries where session == nil ? entry.status == .done : entry.id == session && [.done, .failed].contains(entry.status) {
            change(entry.id, now) { ($0.base, $0.note) = (.idle, nil) }
        }
    }

    /// The program has quit without a word.
    public mutating func quit(pid: Int32) -> [String] { remove { $0.pid == pid } }

    private mutating func remove(_ isGone: (Entry) -> Bool) -> [String] {
        let gone = entries.filter(isGone)
        entries.removeAll(where: isGone)
        return gone.flatMap { $0.requests.map(\.shown.id) }
    }

    private mutating func change(_ session: String, _ now: Date, _ edit: (inout Entry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.id == session }) else { return }
        let before = entries[index]
        edit(&entries[index])
        let after = entries[index]
        if after.status != before.status || after.requests.first?.shown.id != before.requests.first?.shown.id { entries[index].since = now }
    }
}
