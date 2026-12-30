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

/// It counts in the Dock like the others, speaks the new language while it is open and keeps nothing once it is closed.
@MainActor
@Test func theWindowAboutTheAppIsOneOfThem() throws {
    _ = NSApplication.shared
    var policies: [NSApplication.ActivationPolicy] = []
    let dock = DockPresence { policies.append($0) }, about = AboutWindowController(dock: dock), window = about.makeWindow(.en)
    dock.opened(window)
    #expect(policies == [.regular] && dock.lastWindow === window && window.title == "About Ithildin")
    let top = window.frame.maxY
    about.languageChanged(.ru)
    #expect(about.window === window && window.title == "О программе Ithildin")
    #expect(window.frame.width == 460 && window.frame.maxY == top)
    #expect(try window.frame.height == #require(window.contentView).fittingSize.height)
    window.cancelOperation(nil)
    #expect(policies == [.regular, .accessory] && dock.lastWindow == nil && about.window == nil && window.contentView?.subviews.isEmpty != false)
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

/// Dragged to another screen while it is large, it fills that one, and then gets its usual size there.
@MainActor
@Test func theWindowGrowsOnTheScreenWhereItIs() {
    _ = NSApplication.shared
    let first = CGRect(x: 0, y: 0, width: 1400, height: 800), usual = CGRect(x: 100, y: 80, width: 860, height: 420)
    // One of another size, and one just as large.
    for second in [CGRect(x: 1400, y: 0, width: 1900, height: 1000), CGRect(x: 1400, y: 0, width: 1400, height: 800)] {
        let window = SettingsWindow(size: SettingsWindowController.size)
        window.setFrame(usual, display: false)
        window.area = { first }
        window.zoom(nil)
        window.setFrameOrigin(CGPoint(x: 1500, y: 20))
        window.area = { second }
        window.zoom(nil)
        #expect(window.frame == second && window.restingFrame == usual)
        window.zoom(nil)
        #expect(second.contains(window.frame) && window.frame.size == usual.size && window.restingFrame == window.frame)
    }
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
    // As when the app quits.
    reader.remember()
    #expect(defaults.string(forKey: "reader.frame").map(NSRectFromString) == usual)
    window.close()
    #expect(reader.window == nil && defaults.string(forKey: "reader.frame").map(NSRectFromString) == usual)
    #expect(reader.makeWindow().frame == usual)
}

/// The cards of the hints: whoever is writing goes on, and a click beside them gets to what is under them.
@MainActor
@Test func theCardsTakeNoMoreThanTheirPlace() throws {
    _ = NSApplication.shared
    var scene = DemoWorld.Scene()
    (scene.hints, scene.states, scene.isFrozen) = (.many, [.rec, .hint], true)
    let world = DemoWorld(scene)
    world.isRussian = true
    let model = IslandModel(services: world.services, settings: DemoWorld.settings)
    let metrics = NotchMetrics(screenWidth: 1440, cameraWidth: 190, barHeight: 33, scale: 2), stack = HintStackController(model: model, metrics: { metrics }, stillness: true)
    stack.update()
    let window = try #require(stack.window), column = CardMetrics.column(metrics)
    #expect(window.sharingType == .none && !window.canBecomeKey && !window.canBecomeMain && window.styleMask.contains(.nonactivatingPanel))
    #expect(stack.views.count == 4 && window.frame.height == stack.layout.height.rounded(.up) && window.frame.width == column.width)
    #expect(window.frame.maxY == column.maxY && window.frame.maxX == column.maxX)
    let hints = model.services.hints
    hints.cards.map(\.id).forEach(hints.close)
    stack.close()
    #expect(stack.window == nil && stack.views.isEmpty)
}

/// What is typed into the panel outlives the panel, and is gone once it is asked.
@MainActor
@Test func aQuestionIsTypedIntoThePanel() throws {
    _ = NSApplication.shared
    var scene = DemoWorld.Scene()
    (scene.hints, scene.states) = (.ready, [.hint])
    let world = DemoWorld(scene)
    world.isRussian = true
    let model = IslandModel(services: world.services, settings: DemoWorld.settings), panel = PanelHost(model: model)
    var machine = NotchMachine(), isTyping = false
    _ = machine.handle(.activity([.hint], byUser: false), settings: model.settings)
    _ = machine.handle(.present(.full), settings: model.settings)
    panel.update(machine.presentation, visible: machine.visible)
    panel.draft.onTyping = { isTyping = $0 }
    _ = panel.height(mode: .full, width: 590, limit: 700)
    let window = SettingsWindow(size: CGSize(width: 590, height: 700))
    window.contentView = panel.view
    func settle() {
        panel.view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    func fields(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields) }
    settle()
    let field = try #require(fields(panel.view).first { $0.isEditable })
    window.makeFirstResponder(field)
    field.currentEditor()?.insertText("Что такое CAP?")
    settle()
    #expect(panel.draft.text == "Что такое CAP?" && isTyping)
    panel.actions.hint(.mode(.interview))
    #expect(model.settings.hints.mode == .interview && panel.draft.text == "Что такое CAP?")
    field.currentEditor()?.doCommand(by: #selector(NSResponder.insertNewline))
    settle()
    #expect(panel.draft.text.isEmpty && !isTyping && model.services.hints.cards.map(\.question) == ["Что такое CAP?"])
}

/// An interview is chosen for one time, and the microphone of the panel listens outside a meeting.
@MainActor
@Test func theHintsAlwaysBeginWithWork() {
    var scene = DemoWorld.Scene()
    (scene.hints, scene.states) = (.ready, [.hint])
    let model = IslandModel(services: DemoWorld(scene).services, settings: DemoWorld.settings), hints = model.services.hints
    model.servicesChanged()
    var open = Presentation()
    open.mode = .full
    func shown() -> PanelState.Hints? { model.builder.panel(open, visible: [.hint], dayOffset: 0, selected: nil, recordings: 3).hints }
    #expect(shown()?.isListening == true && shown()?.microphone == Phrase.doNotListen(model.settings.language) && model.hearsRoom)
    model.perform(.microphone)
    #expect(shown()?.isListening == false && hints.hints.phase == .ready)
    model.perform(.mode(.interview))
    #expect(model.settings.hints.mode == .interview)
    model.perform(.toggle)
    #expect(!hints.hints.isOn && model.settings.hints.mode == .work)
}

/// Blue, green and red of a loud window with a dark card on it, or without.
@Test func aCapturedCardIsToldFromTheWindowBehindIt() {
    let card = CGRect(x: 100, y: 0, width: 100, height: 60)
    func sight(_ color: (Int, Int) -> [UInt8]) -> CaptureProbeCommand.Sight {
        let bytes = (0..<120).flatMap { y in (0..<200).flatMap { x in color(x, y) } }
        return CaptureProbeCommand.sight(of: .init(bytes: bytes, width: 200, height: 120), card: card)
    }
    let loud: [UInt8] = [255, 0, 255, 255], dark: [UInt8] = [20, 20, 20, 255]
    #expect(sight { x, y in card.contains(CGPoint(x: x, y: y)) ? dark : loud } == .init(ordinary: true, card: true))
    #expect(sight { _, _ in loud } == .init(ordinary: true, card: false) && sight { _, _ in dark } == .init(ordinary: false, card: nil))
}
