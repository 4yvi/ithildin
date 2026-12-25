/// The words of the answer to a request. Only a click of the owner may lead here.
public enum PermissionReply {
    /// What the hook prints. Empty: no decision, Claude asks in the terminal.
    public static func stdout(_ decision: PermissionDecision, suggestions: [JSON]) -> String {
        var answer: [JSON.Member] = []
        switch decision {
        case .pass: return ""
        case .allow: answer = [JSON.Member("behavior", .string("allow"))]
        case .always:
            answer = [JSON.Member("behavior", .string("allow"))]
            let rules = lasting(suggestions)
            if !rules.isEmpty { answer.append(JSON.Member("updatedPermissions", .array(rules))) }
        case .deny:
            answer = [JSON.Member("behavior", .string("deny")), JSON.Member("message", .string("The user denied this in Ithildin."))]
        }
        return JSON.object([JSON.Member("hookSpecificOutput", .object([
            JSON.Member("hookEventName", .string("PermissionRequest")), JSON.Member("decision", .object(answer))
        ]))]).compact
    }

    /// Of everything offered only rules that allow something. Folders and another mode of permissions would come along
    /// unseen.
    static func lasting(_ suggestions: [JSON]) -> [JSON] {
        suggestions.filter { $0["type"]?.text == "addRules" && $0["behavior"]?.text == "allow" && $0["rules"]?.items?.isEmpty == false }
    }

    /// What "Always" would allow from now on, in the words of Claude Code. Nil when it cannot be shown as a whole, then
    /// there is no such button.
    static func rules(_ suggestions: [JSON]) -> String? {
        let rules = lasting(suggestions).flatMap { $0["rules"]?.items ?? [] }
        let names = rules.compactMap { rule -> String? in
            guard let tool = rule["toolName"]?.text else { return nil }
            return rule["ruleContent"]?.text.map { "\(tool)(\($0))" } ?? tool
        }
        if names.isEmpty || names.count != rules.count { return nil }
        let shown = ShownText(names.joined(separator: ", "), longest: 200, mostLines: 3)
        return shown.hidden == 0 ? shown.text : nil
    }

    /// What is asked for, as raw text: the command, or the tool with everything it is given.
    static func question(tool: String, input: JSON?) -> String {
        guard let members = input?.members else { return ([tool] + (input.map { [$0.compact] } ?? [])).joined(separator: "\n") }
        func line(_ member: JSON.Member) -> String { member.key + ": " + (member.value.text ?? member.value.compact) }
        guard tool == "Bash", let command = input?["command"]?.text else {
            return ([tool] + members.map(line)).joined(separator: "\n")
        }
        // The description is what the model says about the command, not what will run.
        let rest = members.filter { !["command", "description", "timeout"].contains($0.key) && $0.value != .bool(false) }
        return (rest.map(line) + [command]).joined(separator: "\n")
    }
}
