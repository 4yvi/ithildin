import Foundation
import HintCore
import IthildinKit

/// Where Claude Code is and how it is started for the hints: without tools, hooks, connections and a kept session.
struct ClaudeBinary: Sendable {
    enum Role: String, Sendable {
        case gate, answer, deep
        /// Tells questions from the rest and answers them in one go.
        case direct
        /// Watches a work meeting for topics worth a card.
        case topic

        /// What wakes it up.
        var warmUp: String { self == .gate ? GatePrompt.warmUp : AnswerPrompt.warmUp }
    }

    /// The first one that knows `--restricted`.
    static let oldest = [2, 1, 248]

    var program: URL
    var environment: [String: String]
    /// An empty folder of our own, so that nothing of a project is picked up.
    var folder: URL

    /// Nil when there is none. `ITHILDIN_CLAUDE` counts only together with a home of its own.
    init?(home: HomeFolder, environment: [String: String], userHome: URL) {
        let known = [".local/bin/claude", ".claude/local/claude"].map { userHome.appendingPathComponent($0).path } + ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        let own = home.isOverridden ? environment["ITHILDIN_CLAUDE"].flatMap { $0.isEmpty ? nil : $0 } : nil
        guard let path = (own.map { [$0] } ?? known).first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        program = URL(fileURLWithPath: path)
        folder = home.url.appendingPathComponent("hints/cwd", isDirectory: true)
        // Nothing else of CLAUDE* and ANTHROPIC*, so a key of the API is never used by accident.
        self.environment = environment.filter {
            ["USER", "TMPDIR", "CLAUDE_CONFIG_DIR", "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY"].contains($0.key.uppercased()) && !$0.value.isEmpty
        }
        self.environment["HOME"] = userHome.path
        self.environment["LANG"] = "en_US.UTF-8"
        self.environment["PATH"] = "\(program.deletingLastPathComponent().path):/usr/bin:/bin:/usr/sbin:/sbin"
        self.environment["DISABLE_AUTOUPDATER"] = "1"
    }

    func launch(_ role: Role) throws -> ChildProcess.Launch {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var environment = environment
        // It has to be quick more than clever.
        if role == .gate { environment["MAX_THINKING_TOKENS"] = "0" }
        return ChildProcess.Launch(program: program, arguments: Self.arguments(role), environment: environment, folder: folder)
    }

    static func arguments(_ role: Role) -> [String] {
        let system = switch role {
        case .gate: GatePrompt.system
        case .answer: AnswerPrompt.system
        case .deep: DeepPrompt.system
        case .direct: DirectPrompt.system
        case .topic: TopicPrompt.system
        }
        return [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--include-partial-messages", "--verbose",
            "--restricted", "--strict-mcp-config", "--tools", "", "--disallowedTools", "mcp__*", "--no-session-persistence",
            "--settings", #"{"disableAllHooks":true}"#
        ] + (role == .gate ? ["--model", "haiku"] : ["--model", "sonnet", "--effort", "low"]) + ["--system-prompt", system]
    }

    /// False only when it surely is too old: one that does not say its version in time gets its chance.
    func isNewEnough(patience: Duration = .seconds(5)) async -> Bool {
        let said = AsyncStream<Data>.makeStream()
        guard let child = try? ChildProcess(
            ChildProcess.Launch(program: program, arguments: ["--version"], environment: environment),
            onLine: { said.continuation.yield($0) }, onEnd: { _ in said.continuation.finish() }
        ) else { return true }
        let timer = Task {
            try? await Task.sleep(for: patience)
            said.continuation.finish()
        }
        defer {
            timer.cancel()
            child.stop()
        }
        for await line in said.stream {
            guard let found = String(decoding: line, as: UTF8.self).firstMatch(of: /(\d+)\.(\d+)\.(\d+)/) else { continue }
            return ![found.1, found.2, found.3].compactMap { Int($0) }.lexicographicallyPrecedes(Self.oldest)
        }
        return true
    }
}
