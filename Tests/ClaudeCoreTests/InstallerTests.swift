import Foundation
import Testing
@testable import ClaudeCore

private let command = HooksInstaller.command(helper: "\"$HOME/x/bin/ithildin-hook\"")

/// As it looks with two other programs in it.
private let theirs = """
{
  "model": "opus",
  "env": {
    "SOME_LIMIT": "1.0"
  },
  "hooks": {
    "SessionStart": [
      {
        "matcher": "*",
        "hooks": [
          {
            "type": "command",
            "command": "python3 ~/.claude/hooks/claude-island-state.py"
          }
        ]
      },
      {
        "matcher": "*",
        "hooks": [
          {
            "type": "command",
            "command": "if [ -n \\"$NARSIL_STATUS\\" ]; then cat > \\"$NARSIL_STATUS\\"; else cat > /dev/null; fi"
          }
        ]
      }
    ],
    "PermissionRequest": [
      {
        "matcher": "*",
        "hooks": [
          {
            "type": "command",
            "command": "python3 ~/.claude/hooks/claude-island-state.py",
            "timeout": 86400
          }
        ]
      }
    ],
    "PreCompact": [
      {
        "matcher": "auto",
        "hooks": []
      }
    ]
  },
  "ratio": 0.10,
  "statusLine": {
    "type": "command",
    "command": "true"
  }
}

"""

private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ithildin-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func files(_ folder: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

private func mode(_ url: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }

@Test func installingAndRemovingRestoresTheFile() throws {
    let old = Data(theirs.utf8)
    #expect(HooksInstaller.status(old, command: command) == .notInstalled)
    let new = try HooksInstaller.transform(old, command: command, remove: false)
    #expect(HooksInstaller.status(new, command: command) == .installed)
    let hooks = try #require(try JSON(new)["hooks"])
    #expect(Set(hooks.members?.map(\.key) ?? []) == Set(HooksInstaller.events + ["PreCompact"]))
    // Those of the others stay where they were, ours comes last.
    #expect(hooks["SessionStart"]?.items?.count == 3 && hooks["PermissionRequest"]?.items?.count == 2)
    #expect(hooks["PermissionRequest"]?.items?.first == (try JSON(old))["hooks"]?["PermissionRequest"]?.items?.first)
    #expect(hooks["PermissionRequest"]?.items?.last?["hooks"]?.items?.first?["timeout"]?.integer == 86400)
    // Twice is the same as once.
    #expect(try HooksInstaller.transform(new, command: command, remove: false) == new)
    let back = try HooksInstaller.transform(new, command: command, remove: true)
    #expect(try JSON(back) == JSON(old))
    // Written the way Claude Code does it, so even the text is the same.
    #expect(back == old)
    #expect(try HooksInstaller.transform(old, command: command, remove: true) == old)
}

/// Every way a file may be written. Nothing but our lines may change, and without them it is the same file again.
@Test(arguments: [
    "{}", "{}\n", "{ }", "{\n}", "{\n\n}\n", "  {} ", "{\r\n}\r\n", "{\"hooks\":{}}", "{\"hooks\": { }, \"a\": 1}",
    "{\n  \"hooks\": {}\n}\n", "{\n  \"hooks\": {\n  }\n}\n", "{\n  \"hooks\": {\n    \"Stop\": [],\n    \"PreToolUse\": [ ]\n  }\n}",
    "{\"hooks\":{\"Stop\":[]}}", "{\n\t\"a\": 1\n}", "{\"a\":1,\"b\":[1,2]}", "{\"a\": 1, \"b\": [1, 2]}\n",
    // Short lists in one line, blank lines, a member behind the hooks.
    "{\n  \"allow\": [\"a\", \"b\"],\n\n  \"hooks\": {\n    \"Stop\": [{\"hooks\": []}]\n  },\n  \"z\": {\"x\":1}\n}\n",
    "{\r\n  \"a\": [1, 2],\r\n  \"hooks\": {\r\n    \"Stop\": [\r\n      {\r\n        \"hooks\": []\r\n      }\r\n    ]\r\n  }\r\n}",
    "{\n  \"a\": \"\\u00e9\\/\\ud83d\\ude80 \\\"]}\",\n  \"b\": 1.0e+2\n}", "{\n  \"a\": 1, \"b\": 2 }",
    "{\"hooks\": {\"Other\": 5, \"Stop\": [ {\"hooks\":[ {\"type\":\"command\",\"command\":\"say \\\"}\\\"\"} ]} ]}}"
])
func everyByteComesBack(text: String) throws {
    let old = Data(text.utf8), new = try HooksInstaller.transform(old, command: command, remove: false)
    #expect(HooksInstaller.status(new, command: command) == .installed)
    #expect(String(decoding: try HooksInstaller.transform(new, command: command, remove: true), as: UTF8.self) == text)
    // An old connection is replaced without a trace as well.
    let before = try HooksInstaller.transform(old, command: HooksInstaller.command(helper: "'/old/bin/ithildin-hook'"), remove: false)
    #expect(try HooksInstaller.transform(before, command: command, remove: false) == new)
    if text.contains("\r\n") { #expect(!String(decoding: new, as: UTF8.self).replacing("\r\n", with: "").contains("\n")) }
    // Claude Code may write the file anew while we are connected. What was empty stays empty even then.
    let again = Data(try JSON(new).pretty(indent: "  ").utf8)
    #expect(try JSON(HooksInstaller.transform(again, command: command, remove: true)) == JSON(old))
}

@Test func newLinesStandLikeTheirNeighbours() throws {
    let new = try HooksInstaller.transform(Data("{\n    \"a\": [1, 2]\n}\n".utf8), command: "x", remove: false)
    let start = """
    {
        "a": [1, 2],
        "hooks": {
            "SessionStart": [
                {
                    "matcher": "*",
                    "hooks": [
                        {
                            "type": "command",
                            "command": "x",
                            "timeout": 5
                        }
                    ]
                }
            ],
            "SessionEnd": [

    """
    #expect(String(decoding: new, as: UTF8.self).hasPrefix(start) && new.suffix(10) == Data("]\n    }\n}\n".utf8))
}

/// Only our own line, of this home or an earlier one.
@Test func othersWithASimilarNameStay() throws {
    for line in [
        command, HooksInstaller.command(helper: "'/tmp/it'\\''s/bin/ithildin-hook'"), "~/Library/x/Ithildin/bin/ithildin-hook",
        "\"$HOME/Library/Application Support/Ithildin/bin/ithildin-hook\""
    ] { #expect(HooksInstaller.isOurs(line, current: command), "\(line)") }
    for line in [
        "/x/my-ithildin-hook-wrapper.sh", "my-ithildin-hook", "/Ithildin/bin/ithildin-hook --more", "echo /Ithildin/bin/ithildin-hook",
        "/opt/bin/ithildin-hook", "/bin/echo /x/Ithildin/bin/ithildin-hook", "/a;/Ithildin/bin/ithildin-hook", command + "; say hi", "h='/a'; rm x; h='/bin/ithildin-hook'; [ -x \"$h\" ] && exec \"$h\" || cat > /dev/null", ""
    ] {
        #expect(!HooksInstaller.isOurs(line, current: command), "\(line)")
        let text = Data(JSON.object([JSON.Member("hooks", .object([JSON.Member("Stop", .array([.object([
            JSON.Member("hooks", .array([.object([JSON.Member("command", .string(line))])]))
        ])]))]))]).compact.utf8)
        #expect(try HooksInstaller.transform(text, command: command, remove: true) == text)
        let new = try HooksInstaller.transform(text, command: command, remove: false)
        #expect(try HooksInstaller.transform(new, command: command, remove: true) == text)
    }
}

@Test func anOldOrBrokenConnectionIsPartial() throws {
    let old = try HooksInstaller.transform(Data(theirs.utf8), command: HooksInstaller.command(helper: "'/old/bin/ithildin-hook'"), remove: false)
    #expect(HooksInstaller.status(old, command: command) == .partial)
    let new = try HooksInstaller.transform(old, command: command, remove: false)
    #expect(HooksInstaller.status(new, command: command) == .installed && !String(decoding: new, as: UTF8.self).contains("/old/"))
    let less = String(decoding: new, as: UTF8.self).replacing("\"Stop\"", with: "\"Other\"")
    #expect(HooksInstaller.status(Data(less.utf8), command: command) == .partial)
}

/// Somebody has put another command into the same group.
@Test func aSharedGroupKeepsTheOthers() throws {
    let text = #"{"hooks":{"Stop":[{"matcher":"*","hooks":[{"type":"command","command":"/a/Ithildin/bin/ithildin-hook"},{"type":"command","command":"say done"}]}]}}"#
    let back = try HooksInstaller.transform(Data(text.utf8), command: command, remove: true)
    #expect(try JSON(back).compact == #"{"hooks":{"Stop":[{"matcher":"*","hooks":[{"type":"command","command":"say done"}]}]}}"#)
}

@Test(arguments: ["{\"a\": 1,}", "[]", "{\"hooks\": []}", "{\"hooks\": {\"Stop\": {}}}", "{\"hooks\": null}", "nonsense"])
func aBrokenFileIsNotTouched(text: String) throws {
    let folder = try temporaryFolder(), url = folder.appendingPathComponent("settings.json")
    defer { try? FileManager.default.removeItem(at: folder) }
    try Data(text.utf8).write(to: url)
    #expect(throws: HooksInstaller.Problem.unreadable) { try HooksInstaller.apply(at: url, command: command, remove: false) }
    #expect(try Data(contentsOf: url) == Data(text.utf8) && files(folder) == ["settings.json"])
}

/// The settings are often a link into a folder with dot files, and not for everybody's eyes.
@Test func linksAndPermissionsStay() throws {
    let folder = try temporaryFolder(), real = folder.appendingPathComponent("dots/claude.json"), link = folder.appendingPathComponent("settings.json")
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(theirs.utf8).write(to: real)
    try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: real.path)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

    let backup = try #require(try HooksInstaller.apply(at: link, command: command, remove: false))
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == real.path)
    #expect(try mode(real) == 0o640 && mode(backup) == 0o640)
    #expect(try Data(contentsOf: backup) == Data(theirs.utf8) && backup.lastPathComponent.contains("claude.json.before-ithildin-"))
    #expect(HooksInstaller.status(try Data(contentsOf: link), command: command) == .installed)
    // Nothing to do, no more copies.
    #expect(try HooksInstaller.apply(at: link, command: command, remove: false) == nil)
    // In the same second, and still not over the first copy.
    #expect(try HooksInstaller.apply(at: link, command: command, remove: true) != nil)
    #expect(try Data(contentsOf: real) == Data(theirs.utf8) && files(real.deletingLastPathComponent()).count == 3)
}

@Test func aChangeInTheMeantimeWins() throws {
    let folder = try temporaryFolder(), url = folder.appendingPathComponent("settings.json"), other = Data("{\"b\": 2}".utf8)
    defer { try? FileManager.default.removeItem(at: folder) }
    try Data("{}".utf8).write(to: url)
    #expect(throws: HooksInstaller.Problem.changedMeanwhile) {
        try HooksInstaller.apply(at: url, command: command, remove: false) { try other.write(to: url) }
    }
    #expect(try Data(contentsOf: url) == other && files(folder) == ["settings.json"])
}

@Test func aMissingFileIsMade() throws {
    let folder = try temporaryFolder(), url = folder.appendingPathComponent("claude/settings.json")
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(try HooksInstaller.apply(at: url, command: command, remove: true) == nil && files(folder).isEmpty)
    #expect(try HooksInstaller.apply(at: url, command: command, remove: false) == nil)
    #expect(HooksInstaller.status(try Data(contentsOf: url), command: command) == .installed)
    #expect(try mode(url) == 0o600)
}

@Test func theLineForTheShellSurvivesStrangeFolders() {
    #expect(HooksInstaller.quoted("/a b/it's") == #"'/a b/it'\''s'"#)
}
