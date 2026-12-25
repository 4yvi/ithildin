/// The list of tasks Claude keeps for itself, put together from its calls.
struct StepList: Equatable, Sendable {
    static let tools: Set = ["TodoWrite", "TaskCreate", "TaskUpdate", "TaskList"]

    private var states: [String: String] = [:]

    /// The one that is being worked on counts as begun.
    func steps(isWorking: Bool) -> ClaudeSession.Steps? {
        if states.isEmpty { return nil }
        let done = states.values.count { $0 == "completed" }
        let isBegun = isWorking && states.values.contains("in_progress")
        return ClaudeSession.Steps(done: done + (isBegun ? 1 : 0), total: states.count)
    }

    /// A finished list says nothing about the next question.
    mutating func beginTurn() {
        if states.values.allSatisfy({ $0 == "completed" }) { states = [:] }
    }

    mutating func read(_ event: HookEvent) {
        // An agent inside the session has a list of its own.
        guard event.name == "PostToolUse", !event.isFromAgent else { return }
        switch event.tool {
        case "TodoWrite":
            if let list = event.input?["todos"]?.items { replace(with: list, id: nil) }
        case "TaskList":
            if let list = event.response?["tasks"]?.items { replace(with: list, id: "id") }
        case "TaskCreate":
            let id = Self.name(event.response?["task"]?["id"]) ?? "new \(states.count)"
            states[id] = "pending"
        case "TaskUpdate":
            guard let id = Self.name(event.input?["taskId"]), let state = event.input?["status"]?.text else { return }
            states[id] = state == "deleted" ? nil : state
        default: break
        }
    }

    private mutating func replace(with list: [JSON], id key: String?) {
        states = [:]
        for (index, item) in list.enumerated() {
            states[key.flatMap { Self.name(item[$0]) } ?? "\(index)"] = item["status"]?.text ?? "pending"
        }
    }

    private static func name(_ json: JSON?) -> String? { json?.text ?? json?.integer.map(String.init) }
}
