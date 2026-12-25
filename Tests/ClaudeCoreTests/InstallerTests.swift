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

@Test(arguments: ["{}", "{\n\t\"a\": 1\n}", "{\n    \"hooks\": {\n        \"Stop\": [\n            {\n                \"hooks\": []\n            }\n        ]\n    }\n}\n"])
func otherFilesAreRestoredToo(text: String) throws {
    let old = Data(text.utf8), new = try HooksInstaller.transform(old, command: command, remove: false)
    #expect(HooksInstaller.status(new, command: command) == .installed)
    #expect(String(decoding: try HooksInstaller.transform(new, command: command, remove: true), as: UTF8.self) == text)
}

@Test func anOldOrBrokenConnectionIsPartial() throws {
    let old = try HooksInstaller.transform(Data(theirs.utf8), command: "/old/ithildin-hook", remove: false)
    #expect(HooksInstaller.status(old, command: command) == .partial)
    let new = try HooksInstaller.transform(old, command: command, remove: false)
    #expect(HooksInstaller.status(new, command: command) == .installed && !String(decoding: new, as: UTF8.self).contains("/old/"))
    var json = try JSON(new), hooks = try #require(json["hooks"])
    hooks.set("Stop", to: nil)
    json.set("hooks", to: hooks)
    #expect(HooksInstaller.status(Data(json.compact.utf8), command: command) == .partial)
}

/// Somebody has put another command into the same group.
@Test func aSharedGroupKeepsTheOthers() throws {
    let text = #"{"hooks":{"Stop":[{"matcher":"*","hooks":[{"type":"command","command":"/a/ithildin-hook"},{"type":"command","command":"say done"}]}]}}"#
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
