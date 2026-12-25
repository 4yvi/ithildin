import Foundation

/// What Claude Code tells a hook. Only the parts that are needed, everything unknown is let through.
public struct HookEvent: Equatable, Sendable {
    public var name: String
    public var session: String
    public var cwd: String
    public var tool: String?
    public var input: JSON?
    /// What a tool has answered. Kept only for the lists of tasks, the others may be as large as a file.
    public var response: JSON?
    /// Rules Claude Code offers to remember.
    public var suggestions: [JSON]
    /// The kind of a notification, the source of a start or the error of a failure.
    public var reason: String?
    /// Comes from a helper agent inside the session.
    public var isFromAgent: Bool

    /// Nil when it is not an event of a session.
    public init?(_ json: JSON) {
        guard let name = json["hook_event_name"]?.text, let session = json["session_id"]?.text, !session.isEmpty else { return nil }
        self.name = name
        self.session = session
        cwd = json["cwd"]?.text ?? ""
        tool = json["tool_name"]?.text
        input = json["tool_input"]
        response = tool.map(StepList.tools.contains) == true ? json["tool_response"] : nil
        suggestions = json["permission_suggestions"]?.items ?? []
        reason = (json["notification_type"] ?? json["source"] ?? json["error"])?.text
        isFromAgent = json["agent_id"]?.text != nil
    }
}

/// An event with the place it comes from, as `ithildin-hook` sends it: one line of JSON.
public struct HookEnvelope: Equatable, Sendable {
    public static let version = 1

    /// Claude Code itself.
    public var pid: Int32
    /// The program the session runs in.
    public var host: String?
    public var event: HookEvent

    public init(pid: Int32, host: String?, event: HookEvent) {
        self.pid = pid
        self.host = host
        self.event = event
    }

    public init?(line: Data) {
        guard let json = try? JSON(line), json["v"]?.integer == Self.version, let event = json["event"].flatMap(HookEvent.init),
              let pid = json["pid"]?.integer.flatMap(Int32.init(exactly:)), pid > 1 else { return nil }
        self.init(pid: pid, host: json["hostBundleID"]?.text, event: event)
    }
}
