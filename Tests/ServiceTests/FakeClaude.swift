import Foundation
import HintCore
import IthildinKit
import Testing
@testable import Ithildin

/// A shell script that talks like Claude Code. `answer` is what it does with a message, `say` an answer.
@MainActor
struct FakeClaude {
    let folder: URL, binary: ClaudeBinary

    init(answer: String, version: String = "2.1.300") throws {
        folder = try temporaryFolder()
        let program = folder.appendingPathComponent("claude")
        let script = """
        #!/bin/sh
        here="${0%/*}"
        if [ "$1" = --version ]; then echo "\(version) (Claude Code)"; exit; fi
        echo $$ >> "$here/starts"
        say() {
          printf '{"type":"stream_event","event":{"delta":{"type":"text_delta","text":"%s"}}}\\n' "$1"
          printf '{"type":"result","is_error":false,"result":"%s","usage":{"input_tokens":5}}\\n' "$1"
        }
        refuse() { printf '{"type":"result","is_error":true,"api_error_status":%s,"result":"no"}\\n' "$1"; }
        while read -r line; do
          case "$line" in *warm*) say NONE; continue;; esac
          printf '%s\\n' "$line" >> "$here/heard"
          \(answer)
        done
        """
        try Data(script.utf8).write(to: program)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
        binary = try #require(ClaudeBinary(home: homeFolder(folder), environment: ["ITHILDIN_CLAUDE": program.path], userHome: folder))
    }

    func lines(_ name: String) -> [String] {
        ((try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    /// Nothing of it may be left.
    func end(_ pool: ClaudePool) async throws {
        pool.stop()
        let ours = Set(lines("starts").compactMap { Int32($0) })
        try await until { ClaudeProcess.running.isDisjoint(with: ours) }
        #expect(ours.allSatisfy { kill($0, 0) != 0 })
        try FileManager.default.removeItem(at: folder)
    }
}
