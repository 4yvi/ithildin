import Foundation

/// Follows all the sessions of Claude Code by their events, and by its own notes where those say more. Knows no sockets and no clock.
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
        var workedAt: Date?
        /// It has begun before our eyes, so nothing was done in it before.
        var isNew = false
        /// Its turn has ended, and nobody has come to it since. It outlives the state .done.
        var isUnseen = false

        var status: SessionStatus { requests.isEmpty ? base : .waiting }

        /// The events are right about what it does, the file knows its name and what was before them.
        func session(_ file: SessionFile?) -> ClaudeSession {
            let isOver = status == .done || status == .idle || status == .failed
            var session = ClaudeSession(
                id: id, project: project, name: file?.name, host: host ?? file?.host, status: status,
                steps: list.steps(isWorking: status != .done && status != .idle), note: requests.isEmpty ? note : nil,
                // Work in progress has no end yet. Its every step would look like a change.
                request: requests.first?.shown, updatedAt: since, workedAt: isOver ? workedAt ?? (isNew ? nil : file?.workedAt) : since
            )
            session.isBackground = file?.isBackground == true
            session.isUnseen = isUnseen
            session.pid = pid
            return session
        }
    }

    private static let mostSessions = 50
    /// Their answers need more than yes or no.
    private static let questions: Set = ["AskUserQuestion", "ExitPlanMode"]

    private var entries: [Entry] = []
    /// The notes of Claude Code, by process.
    private var files: [Int32: SessionFile] = [:]
    /// Sessions that have ended while their process still runs: its file may lag behind.
    private var ended: [Int32: String] = [:]

    public init() {}

    /// Those that have sent events, then those only the files tell about.
    public var sessions: [ClaudeSession] {
        entries.map { entry in entry.session(files[entry.pid].flatMap { $0.session == entry.id ? $0 : nil }) } + silent
    }
    public var pids: Set<Int32> { Set(entries.map(\.pid)).union(files.keys).union(ended.keys) }
    /// Whether the hooks have told anything.
    public var hasEvents: Bool { !entries.isEmpty }

    private var silent: [ClaudeSession] {
        var known = Set(entries.map(\.id)), sessions: [ClaudeSession] = []
        let heard = Set(entries.map(\.pid))
        for file in files.values.sorted(by: { $0.pid < $1.pid }) where !heard.contains(file.pid) && ended[file.pid] != file.session {
            if !known.insert(file.session).inserted { continue }
            var session = ClaudeSession(
                id: file.session, project: file.folder, name: file.name, host: file.host, status: file.isBusy ? .working : .idle,
                updatedAt: file.workedAt ?? .distantPast, workedAt: file.workedAt
            )
            (session.isBackground, session.isSilent) = (file.isBackground, true)
            session.pid = file.pid
            sessions.append(session)
        }
        return sessions
    }

    // MARK: - Files

    /// What a look at the files has found. `isAll`: a process that is not named has none.
    public mutating func learn(_ readings: [Int32: SessionReading], isAll: Bool) {
        var new = isAll ? [:] : files
        for (pid, reading) in readings {
            switch reading {
            case .file(var file):
                // Only a look at the whole folder asks for the program.
                file.host = file.host ?? files[pid]?.host
                new[pid] = file
            // It is being written perhaps. What was known stays.
            case .unclear: new[pid] = files[pid]
            case .none: new[pid] = nil
            }
        }
        files = new
    }

    // MARK: - Events

    /// `request` names the hook that waits for an answer. `canShow`: there is a place to show it at.
    public mutating func apply(_ envelope: HookEnvelope, request: String? = nil, canShow: Bool = true, now: Date) -> Outcome {
        let event = envelope.event
        if event.name == "SessionEnd" {
            ended[envelope.pid] = event.session
            return Outcome(released: remove { $0.id == event.session })
        }
        ended[envelope.pid] = nil
        var outcome = Outcome()
        if event.name == "SessionStart" && event.reason != "compact" {
            // The same program has begun another conversation.
            outcome.released = remove { $0.pid == envelope.pid && $0.id != event.session }
        }
        if !entries.contains(where: { $0.id == event.session }) {
            if entries.count >= Self.mostSessions, let oldest = entries.min(by: { $0.since < $1.since })?.id {
                outcome.released += remove { $0.id == oldest }
            }
            entries.append(Entry(id: event.session, project: ShownText.folder(event.cwd), pid: envelope.pid, since: now))
        }
        change(event.session, now) { entry in
            entry.pid = envelope.pid
            if let host = envelope.host { entry.host = host }
            let before = entry.requests
            outcome.isHeld = Self.apply(event, request: canShow ? request : nil, to: &entry)
            // A notification comes a while after the work it is about.
            if entry.status != .idle && (event.name != "Notification" || entry.workedAt == nil) { entry.workedAt = now }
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
            entry.isUnseen = false
            (entry.workedAt, entry.isNew) = (nil, true)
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

    /// The end of a turn has been seen, or was long enough ago. Nil: of all the sessions, and then nobody has seen it.
    public mutating func settle(_ session: String? = nil, now: Date) {
        for entry in entries where session == nil ? entry.status == .done : entry.id == session {
            change(entry.id, now) { entry in
                if session != nil { entry.isUnseen = false }
                if entry.status == .done || entry.status == .failed { (entry.base, entry.note) = (.idle, nil) }
            }
        }
    }

    /// The program has quit without a word.
    public mutating func quit(pid: Int32) -> [String] {
        (files[pid], ended[pid]) = (nil, nil)
        return remove { $0.pid == pid }
    }

    private mutating func remove(_ isGone: (Entry) -> Bool) -> [String] {
        let gone = entries.filter(isGone)
        entries.removeAll(where: isGone)
        return gone.flatMap { $0.requests.map(\.shown.id) }
    }

    private mutating func change(_ session: String, _ now: Date, _ edit: (inout Entry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.id == session }) else { return }
        let before = entries[index]
        edit(&entries[index])
        // Done sets the mark, going idle keeps it, anything else is news that replaces it.
        switch entries[index].status {
        case .done: entries[index].isUnseen = true
        case .idle: break
        case .working, .waiting, .question, .failed: entries[index].isUnseen = false
        }
        let after = entries[index]
        if after.status != before.status || after.requests.first?.shown.id != before.requests.first?.shown.id { entries[index].since = now }
    }
}
