import AppKit
import NotchCore
import RecorderCore
import Testing
@testable import Ithildin

@MainActor
private func wait(_ isDone: () -> Bool) async throws {
    for _ in 0..<2000 where !isDone() { try await Task.sleep(for: .milliseconds(5)) }
    #expect(isDone())
}

@MainActor
private func key(_ code: UInt16, _ letter: String, in window: NSWindow, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
    try #require(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil,
        characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code
    ))
}

/// The window without the screen, on a pasteboard of its own.
@MainActor
@Test func theWindowWithAText() async throws {
    _ = NSApplication.shared
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("ithildin-test-\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }
    let world = DemoWorld(DemoWorld.Scene()), island = IslandModel(services: world.services, settings: DemoWorld.settings)
    let model = ReaderModel(island: island, pasteboard: pasteboard), window = ReaderWindow(size: CGSize(width: 760, height: 400))
    let id = try #require(world.recent.first?.id)
    model.open(.transcript, of: id)
    window.fill(ReaderView(model: model))
    (window.onCopyAll, window.canCopyAll) = ({ model.copyAll() }, { model.canCopy })
    try await wait { !model.isLoading }
    window.contentView?.layoutSubtreeIfNeeded()
    try await wait { window.text?.string.contains("Good morning") == true }
    let text = try #require(window.text)

    // The names of the speakers have been understood, and every one has a colour.
    #expect(text.string.contains("00:04  Others\nGood morning.") && text.string.contains("00:23  Me\n"))
    // It begins at its top.
    #expect(text.visibleRect.minY == 0)
    window.setContentSize(CGSize(width: 480, height: 360))
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(text.visibleRect.minY == 0)
    #expect(!text.isEditable && text.writablePasteboardTypes == [.string])

    // The whole file as it is, not what is on the screen.
    let menu = NSMenuItem(title: "", action: #selector(ReaderWindow.copyAll), keyEquivalent: "")
    #expect(window.validateMenuItem(menu))
    window.copyAll(nil)
    try await wait { model.copied == .transcript }
    guard case .text(let source, _) = await world.read(.transcript, of: id, limit: .max) else { return #expect(Bool(false)) }
    #expect(pasteboard.string(forType: .string) == source && source.contains("[00:04] Others: Good") && pasteboard.types?.contains(.rtf) != true)

    // Without a text the pasteboard is left alone.
    model.open(.summary, of: "call")
    try await wait { !model.isLoading }
    #expect(!window.validateMenuItem(menu))
    window.copyAll(nil)
    #expect(pasteboard.string(forType: .string) == source)
}

@MainActor
@Test func escapeClosesTheWindow() throws {
    _ = NSApplication.shared
    for isInText in [true, false] {
        let window = ReaderWindow(size: ReaderWindowController.size), text = ReaderTextView.make()
        window.contentView = text
        window.makeFirstResponder(isInText ? text : nil)
        var closed = 0
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { _ in
            MainActor.assumeIsolated { closed += 1 }
        }
        window.sendEvent(try key(53, "\u{1B}", in: window))
        NotificationCenter.default.removeObserver(observer)
        #expect(closed == 1)
    }
}

@Test func nothingInATextCanBePressed() {
    let text = ReaderStyle.text(Markdown.blocks("# \n[a](https://example.com) https://example.com mira@example.com\n![x](file:///x.png)"))
    #expect(text.string.contains("[a](https://example.com) https://example.com mira@example.com\n![x](file:///x.png)"))
    text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, _, _ in
        #expect(attributes[.link] == nil && attributes[.attachment] == nil)
    }
}
