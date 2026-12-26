import AppKit
import NotchCore
import SwiftUI
import Testing
@testable import Ithildin

/// The windows stay off the screen, and the process never gets into the Dock.
@MainActor
@Test func theDockCountsTheWindows() {
    _ = NSApplication.shared
    var policies: [NSApplication.ActivationPolicy] = []
    let dock = DockPresence { policies.append($0) }
    let settings = SettingsWindow(size: SettingsWindowController.size), reader = ReaderWindow(size: ReaderWindowController.size)
    for window in [settings, reader] {
        window.dock = dock
        dock.opened(window)
    }
    #expect(policies == [.regular] && dock.lastWindow === reader)
    dock.used(settings)
    #expect(dock.lastWindow === settings)
    settings.close()
    #expect(policies == [.regular] && dock.lastWindow === reader)
    reader.close()
    // Closing twice, or the keyboard coming to a closed window, changes nothing.
    reader.close()
    dock.used(reader)
    #expect(policies == [.regular, .accessory] && dock.lastWindow == nil)
    dock.opened(reader)
    #expect(policies == [.regular, .accessory, .regular])
    reader.close()
}

/// Two clicks anywhere on the header, the title too, and two more bring the same frame back.
@MainActor
@Test func theHeaderMakesTheWindowLarge() throws {
    _ = NSApplication.shared
    guard let area = NSScreen.main?.visibleFrame else { return }
    let model = SettingsModel(island: IslandModel(services: DemoWorld(DemoWorld.Scene()).services, settings: DemoWorld.settings))
    let window = SettingsWindow(size: SettingsWindowController.size), usual = CGRect(x: area.minX + 40, y: area.minY + 30, width: 860, height: 420)
    window.fill(SettingsView(model: model, window: window.actions))
    window.setFrame(usual, display: false)
    let content = try #require(window.contentView)
    content.layoutSubtreeIfNeeded()
    for x in [120.0, 400, 820] {
        #expect(content.hitTest(CGPoint(x: x, y: content.bounds.height - 24)) is DragArea.View, "\(x)")
    }
    #expect(!(content.hitTest(CGPoint(x: 400, y: 200)) is DragArea.View))

    window.headerDoubleClicked(action: "None")
    #expect(window.frame == usual)
    window.headerDoubleClicked(action: "Fill")
    #expect(window.frame == area && window.restingFrame == usual)
    window.headerDoubleClicked(action: nil)
    #expect(window.frame == usual)
    // One that was dragged away while it was large still knows its size.
    window.performZoom(nil)
    window.setFrameOrigin(CGPoint(x: area.minX + 100, y: area.minY - 50))
    #expect(window.restingFrame == usual)
    window.performZoom(nil)
    #expect(window.frame == usual)
}

@MainActor
@Test func theSizeOfTheScreenIsNotRemembered() throws {
    _ = NSApplication.shared
    guard let area = NSScreen.main?.visibleFrame else { return }
    let suite = "ithildin-test-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let island = IslandModel(services: DemoWorld(DemoWorld.Scene()).services, settings: DemoWorld.settings)
    let reader = ReaderWindowController(model: ReaderModel(island: island), defaults: defaults), window = reader.makeWindow()
    let usual = CGRect(x: area.minX + 40, y: area.minY + 30, width: 600, height: 400)
    window.setFrame(usual, display: false)
    window.zoom(nil)
    #expect(window.frame == area)
    window.close()
    #expect(reader.window == nil && defaults.string(forKey: "reader.frame").map(NSRectFromString) == usual)
    #expect(reader.makeWindow().frame == usual)
}
