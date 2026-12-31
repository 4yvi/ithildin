import AppKit
import IthildinKit
import SwiftUI
import Testing
@testable import Ithildin
@testable import NotchCore

/// Beside the button and inside the panel, wherever the button stands.
@Test func thePlateStaysInsideThePanel() {
    let room = CGSize(width: 590, height: 400), size = CGSize(width: 190, height: 26)
    func place(_ button: CGRect, _ others: [CGRect] = [], _ size: CGSize = size) -> CGRect { HoverTips.frame(size, for: button, others: others, room: room) }
    let middle = CGRect(x: 250, y: 100, width: 90, height: 28), below = place(middle)
    #expect(below.minY == middle.maxY + 4 && below.midX == middle.midX)
    // Other buttons under it, and over it too.
    let next = CGRect(x: 250, y: 134, width: 90, height: 28), last = CGRect(x: 250, y: 66, width: 90, height: 28)
    #expect(place(middle, [next]).maxY == middle.minY - 4 && place(middle, [next, last]).maxX == middle.minX - 12)
    for x in [0.0, 18, 300, 500, 552] {
        for y in [0.0, 10, 200, 340, 372] {
            let button = CGRect(x: x, y: y, width: 38, height: 28)
            for size in [size, CGSize(width: 900, height: 26)] {
                let found = place(button, [], size)
                #expect(CGRect(origin: .zero, size: room).contains(found) && !found.intersects(button), "\(button)")
            }
        }
    }
}

/// The other tests keep the main thread busy, so nothing is on time here.
@MainActor
private func until(_ isTrue: () -> Bool) async throws {
    // Tries, not seconds: the others may keep the thread for longer than any limit.
    for _ in 0..<1000 where !isTrue() { try await Task.sleep(for: .milliseconds(20)) }
}

@MainActor
@Test func thePlateComesAndGoes() async throws {
    let tips = HoverTips(), one = UUID(), two = UUID(), plain = UUID(), key = try #require(ShortcutAction.settings.usual)
    tips.room = CGSize(width: 590, height: 400)
    tips.isStill = { true }
    for (id, x) in [(one, 100.0), (two, 200), (plain, 300)] { tips.place(id, CGRect(x: x, y: 50, width: 60, height: 28)) }
    tips.set(one, HoverTip(title: "One", key: key))
    tips.set(two, HoverTip(title: "Two", key: key))
    func pause(_ share: Double) async throws { try await Task.sleep(for: HoverTips.delay * share) }
    let came = ContinuousClock.now
    tips.entered(one)
    #expect(tips.shown == nil)
    try await until { tips.shown != nil }
    #expect(tips.shown?.tip.title == "One" && .now - came >= HoverTips.delay)
    // To the next button there is no waiting, in either order. One without a shortcut has no plate.
    tips.entered(two)
    tips.exited(one)
    #expect(tips.shown?.tip.title == "Two")
    tips.exited(two)
    #expect(tips.shown == nil)
    tips.entered(one)
    #expect(tips.shown?.tip.title == "One")
    tips.exited(one)
    tips.entered(plain)
    try await pause(1.5)
    #expect(tips.shown == nil)
    // After a press only a pointer that comes anew counts, and so it is when the button has moved away.
    for end in [{ tips.close() }, { tips.place(one, CGRect(x: 100, y: 20, width: 60, height: 28)) }] {
        tips.entered(one)
        try await until { tips.shown != nil }
        #expect(tips.shown != nil)
        end()
        try await pause(1.5)
        #expect(tips.shown == nil)
    }
}

/// The real panel in a window that believes the pointer is where the test says.
@MainActor
private final class Desk {
    private final class Window: NSPanel {
        /// Inside from the start: nobody can enter it here.
        var pointer = CGPoint(x: 2, y: 2)
        override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
    }

    let world: DemoWorld, model: IslandModel, panel: PanelHost
    private let window: Window, states: [StateID]
    private var presentation = Presentation()

    init(_ states: [StateID], hints: DemoHints.Look, lang: Lang = .en) {
        var scene = DemoWorld.Scene(), settings = DemoWorld.settings
        (scene.states, scene.hints, scene.minute) = (states, hints, 767)
        settings.speak(lang)
        world = DemoWorld(scene)
        world.isRussian = lang == .ru
        self.states = states
        model = IslandModel(services: world.services, settings: settings)
        panel = PanelHost(model: model)
        panel.tips.isStill = { true }
        presentation.mode = .full
        panel.update(presentation, visible: states)
        let size = CGSize(width: 590, height: panel.height(mode: .full, width: 590, limit: 900))
        window = Window(contentRect: CGRect(origin: CGPoint(x: -30_000, y: -30_000), size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = panel.view
        window.orderFrontRegardless()
    }

    func refresh() { panel.update(presentation, visible: states) }

    func show(_ mode: NotchMode) {
        presentation.mode = mode
        refresh()
    }

    /// As when the screen of the notch goes and comes back.
    func changeWindow() async throws {
        window.contentView = NSView()
        try await Task.sleep(for: .milliseconds(100))
        window.contentView = panel.view
        try await Task.sleep(for: .milliseconds(100))
    }
    func leave() { window.orderOut(nil) }

    /// In the panel, from its top.
    func point(_ x: Double, _ y: Double) throws {
        guard let hosting = panel.view.subviews.first else { return }
        panel.view.layoutSubtreeIfNeeded()
        window.pointer = hosting.convert(CGPoint(x: x, y: y), to: nil)
        let event = NSEvent.mouseEvent(
            with: .mouseMoved, location: window.pointer, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 0, pressure: 0
        )
        hosting.mouseMoved(with: try #require(event))
    }
}

/// The seconds that go by change the panel, but not what the pointer rests on. And the plate takes nothing from the look at
/// the request of Claude.
@MainActor
@Test func thePlateOutlivesTheSeconds() async throws {
    let desk = Desk([.ask, .rec], hints: .meeting), tips = desk.panel.tips
    defer { desk.leave() }
    var now = Date()
    desk.model.clock = { now }
    desk.model.servicesChanged()
    desk.model.buttonsMoved()
    // The first button of the card is the one that allows.
    try await Task.sleep(for: .milliseconds(100))
    try desk.point(40, 128)
    try await until { tips.shown != nil }
    let before = tips.shown, recording = desk.model.builder.content(of: .rec)
    #expect(before?.tip.title == ShortcutAction.allow.title(.en) && desk.panel.showsRequest)
    for _ in 0..<3 {
        now += 0.4
        try await Task.sleep(for: .milliseconds(400))
        desk.refresh()
    }
    #expect(desk.model.builder.content(of: .rec) != recording)
    #expect(tips.shown == before && desk.panel.showsRequest)
    desk.model.performByShortcut(try #require(desk.model.builder.target(of: .allow)))
    #expect(!desk.world.active.contains(.ask))
    try desk.point(2, 2)
    try await until { tips.shown == nil }
    #expect(tips.shown == nil)
}

@MainActor
@Test func thePlateComesBackWithThePanel() async throws {
    let desk = Desk([.ask], hints: .ready), tips = desk.panel.tips
    defer { desk.leave() }
    try await Task.sleep(for: .milliseconds(100))
    try desk.point(40, 128)
    try await until { tips.shown != nil }
    #expect(tips.shown != nil)
    try desk.point(2, 2)
    try await until { tips.shown == nil }
    try await desk.changeWindow()
    try desk.point(40, 128)
    try await until { tips.shown != nil }
    #expect(tips.shown != nil)
    // It fades away, and the pointer comes to a button once more.
    desk.show(.shut)
    #expect(tips.shown == nil)
    try desk.point(2, 2)
    try await Task.sleep(for: .milliseconds(100))
    try desk.point(40, 128)
    try await Task.sleep(for: HoverTips.delay * 2)
    #expect(tips.shown == nil)
    desk.show(.full)
    try desk.point(2, 2)
    try await Task.sleep(for: .milliseconds(100))
    try desk.point(40, 128)
    try await until { tips.shown != nil }
    #expect(tips.shown != nil)
}
