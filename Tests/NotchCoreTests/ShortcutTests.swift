import Foundation
import IthildinKit
import Testing
@testable import NotchCore

private func decode(_ text: String) throws -> Settings { try JSONDecoder().decode(Settings.self, from: Data(text.utf8)) }
private func again(_ settings: Settings) throws -> Settings { try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings)) }

@Test func usualShortcutsAreAllDifferent() {
    let usual = ShortcutAction.allCases.compactMap(\.usual)
    #expect(Set(usual).count == usual.count && ShortcutSettings().active.count == usual.count)
    // Programs that arrange windows have these with ⌃⌥: D F G E T U I J K C, the arrows, ↩ and ⌫.
    let windows: Set = [2, 3, 5, 14, 17, 32, 34, 38, 40, 8, 123, 124, 125, 126, 36, 51]
    #expect(usual.allSatisfy { $0.mods & HotKey.shift != 0 || !windows.contains($0.code) })
    for lang in [Lang.en, .ru] { #expect(Set(ShortcutAction.allCases.map { $0.title(lang) }).count == ShortcutAction.allCases.count) }
}

@Test func shortcutsAreKept() throws {
    var settings = Settings()
    let key = HotKey(code: 38, mods: HotKey.control)
    settings.shortcuts.set(key, for: .join)
    settings.shortcuts.set(nil, for: .record)
    let kept = try again(settings)
    #expect(kept == settings && kept.shortcuts[.join] == key && kept.shortcuts[.record] == nil && kept.shortcuts[.hints] == ShortcutAction.hints.usual)
    // What is broken or belongs to another version loses nothing else.
    let read = try decode(#"{"keys": {"rec": "none", "panel": {"code": 70000, "mods": 2048}, "ask": {"code": 4, "mods": 1}, "moon": {"code": 1, "mods": 4096}, "pin": 5, "clear": {"code": 8, "mods": 256}, "mode": {"code": 13, "mods": 0}, "sync": {"code": 16, "mods": 512}, "join": {"code": 38, "mods": 4096}}}"#)
    #expect(read.shortcuts == settings.shortcuts)
    // The same keys as in the field of the settings: F5 alone and ⌘← are allowed.
    #expect([HotKey(code: 96, mods: 0), HotKey(code: 123, mods: 256), HotKey(code: 8, mods: 2048)].allSatisfy { $0.isPossible })
    #expect(try decode(#"{"keys": "rubbish", "glow": 50}"#).shortcuts == ShortcutSettings())
}

/// The only shortcut there was goes to the microphone, once. If it is a usual one of another action, that has none.
@Test func theOldShortcutIsTheMicrophones() throws {
    let old = HotKey(code: 4, mods: 6144)
    var settings = try decode(#"{"hints": {"key": {"code": 4, "mods": 6144}, "glow": 2}}"#)
    #expect(settings.shortcuts[.microphone] == old && settings.shortcuts[.hints] == nil && settings.hints.glow == 2)
    #expect(settings.shortcuts.owner(of: old, besides: .hints) == .microphone && settings.shortcuts.owner(of: old, besides: .microphone) == nil)
    settings.shortcuts.set(nil, for: .microphone)
    #expect(try again(settings).shortcuts[.microphone] == nil)
    #expect(try decode(#"{"hints": {"key": {"code": 4, "mods": 6144}}, "keys": {}}"#).shortcuts == ShortcutSettings())
}
