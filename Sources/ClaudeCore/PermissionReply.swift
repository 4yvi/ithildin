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

    /// What "Always" would allow from now on, in the words of Claude Code, and where that would be written. Empty when it
    /// cannot be shown as a whole, then there is no such button.
    static func rules(_ suggestions: [JSON]) -> [ClaudeSession.Rule] {
        var found: [(place: ClaudeSession.Rule.Place, names: [String])] = []
        for suggestion in lasting(suggestions) {
            guard let place = suggestion["destination"]?.text.flatMap(ClaudeSession.Rule.Place.init) else { return [] }
            for rule in suggestion["rules"]?.items ?? [] {
                guard let tool = rule["toolName"]?.text else { return [] }
                let name = rule["ruleContent"]?.text.map { "\(tool)(\($0))" } ?? tool
                if let index = found.firstIndex(where: { $0.place == place }) {
                    found[index].names.append(name)
                } else {
                    found.append((place, [name]))
                }
            }
        }
        let all = found.map { $0.names.joined(separator: ", ") }
        if ShownText(all.joined(separator: "\n"), longest: 200, mostLines: 3).hidden > 0 { return [] }
        return zip(all, found).map { ClaudeSession.Rule(ShownText($0, longest: 200, mostLines: 3).text, $1.place) }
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
