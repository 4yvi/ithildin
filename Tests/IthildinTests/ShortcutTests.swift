import AppKit
import Carbon.HIToolbox
import HintCore
import Testing
@testable import Ithildin
@testable import NotchCore

/// Nothing gets to the system, and it says what it was asked for.
@MainActor
private final class FakeKeys {
    var given: [UInt32: HotKey] = [:], asked = 0, taken: Set<HotKey> = []

    var registrar: HotKeyRegistrar {
        HotKeyRegistrar(register: { [self] key, number in
            asked += 1
            if taken.contains(key) || given.values.contains(key) { return nil }
            given[number + 1000] = key
            return OpaquePointer(bitPattern: UInt(number + 1000))
        }, unregister: { [self] in given[UInt32(UInt(bitPattern: $0))] = nil })
    }
}

@MainActor
@Test func onlyWhatIsDifferentIsRegistered() {
    let keys = FakeKeys(), center = HotKeyCenter(registrar: keys.registrar)
    var pressed: [ShortcutAction] = []
    center.onPress = { pressed.append($0) }
    let one = HotKey(code: 1, mods: 4096), two = HotKey(code: 2, mods: 4096), three = HotKey(code: 3, mods: 4096)
    func press(_ action: ShortcutAction) { center.pressed(UInt32((ShortcutAction.allCases.firstIndex(of: action) ?? 0) + 1)) }
    keys.taken = [three]
    center.set([.hints: one, .record: two, .panel: three])
    #expect(center.refused == [.panel] && Set(keys.given.values) == [one, two])
    for action in [ShortcutAction.record, .panel, .hints] { press(action) }
    #expect(pressed == [.record, .hints])
    // One key goes from one action to another, the other one is left alone.
    keys.asked = 0
    keys.taken = []
    center.set([.hints: one, .join: two])
    #expect(keys.asked == 1 && center.refused.isEmpty)
    press(.join)
    #expect(pressed.last == .join)
    center.isPaused = true
    press(.hints)
    center.set([.hints: three])
    #expect(keys.given.isEmpty && pressed.count == 3 && center.isFree(one) && keys.given.isEmpty)
    center.isPaused = false
    #expect(Array(keys.given.values) == [three])
}

/// The event of the system finds its way to the action. Nobody presses anything, and nothing is registered.
@MainActor
@Test func theSystemTellsWhichOne() throws {
    let center = HotKeyCenter(registrar: FakeKeys().registrar), action = ShortcutAction.panel
    defer { center.stop() }
    var pressed: [ShortcutAction] = []
    center.onPress = { pressed.append($0) }
    center.listen()
    center.set([action: HotKey(code: 1, mods: 4096)])
    let number = UInt32(try #require(ShortcutAction.allCases.firstIndex(of: action)) + 1)
    for signature: OSType in [0x4974_6864, 1] {
        var event: EventRef?, id = EventHotKeyID(signature: signature, id: number)
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
        SendEventToEventTarget(event, GetApplicationEventTarget())
    }
    #expect(pressed == [action])
}

/// Text at the right edge: the menu must not take the keys itself.
@MainActor
@Test func theMenuOfTheNotchShowsTheKeys() throws {
    let stage = Stage([.idle])
    defer { stage.leave() }
    var items: [NSMenuItem] { stage.controller.islandWindow?.island.menu?.items ?? [] }
    let key = try #require(ShortcutAction.settings.usual?.title)
    #expect(items.map { $0.attributedTitle?.string } == [Phrase.settings(.en) + "\t" + key, nil] && items.allSatisfy(\.keyEquivalent.isEmpty))
    #expect(items.first?.accessibilityLabel() == Phrase.settings(.en))
    stage.model.settings.shortcuts.set(nil, for: .settings)
    #expect(items.count == 2 && items.allSatisfy { $0.attributedTitle == nil })
}

@Test func theGlobeMakesAnotherKey() {
    let globe = 0x20000
    #expect(SystemShortcuts.key(code: 3, mods: globe | HotKey.control) == nil && SystemShortcuts.key(code: 0xffff, mods: 0) == nil)
    #expect(SystemShortcuts.key(code: 123, mods: globe | HotKey.control) == HotKey(code: 123, mods: HotKey.control))
}

/// The real panel in a notch far away from any screen.
@MainActor
private final class Stage {
    let world: DemoWorld, model: IslandModel, panel: PanelHost, controller: NotchController, runner: ShortcutRunner, tracker: ScreenTracker
    var now = Date()

    init(_ states: [StateID], hints: DemoHints.Look? = nil, minute: Int = 738, settings: NotchCore.Settings = DemoWorld.settings) {
        _ = NSApplication.shared
        var scene = DemoWorld.Scene()
        (scene.states, scene.hints, scene.minute) = (states, hints, minute)
        world = DemoWorld(scene)
        world.isRussian = true
        model = IslandModel(services: world.services, settings: settings)
        panel = PanelHost(model: model)
        var metrics = NotchMetrics(screenWidth: 1440, cameraWidth: 200, barHeight: 32, scale: 2)
        metrics.screenFrame.origin = CGPoint(x: -30_000, y: -30_000)
        tracker = ScreenTracker(fixed: metrics)
        controller = NotchController(panel: panel, settings: settings, tracker: tracker, stillness: true)
        runner = ShortcutRunner(model: model, panel: panel, controller: controller)
        AppDelegate.connect(model, panel, controller)
        model.onSettings = { [weak controller] in controller?.settings = $0 }
        model.clock = { [weak self] in self?.now ?? Date() }
        // Other tests open windows at the same time and take the keyboard from this one.
        controller.islandWindow?.onFocusLost = {}
        model.servicesChanged()
    }

    /// Not a run loop inside of this one: the cursor gets into the field with the next turn of the main queue.
    func settle() async throws {
        for _ in 0..<3 {
            panel.view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    func run(_ action: ShortcutAction) async throws {
        runner.run(action)
        try await settle()
    }

    func leave() { controller.islandWindow?.orderOut(nil) }
}

@MainActor
@Test func aPressDoesItsAction() async throws {
    let stage = Stage([.idle], hints: .off), hints = stage.model.services.hints
    defer { stage.leave() }
    // They need the hints to be on. A trial in the settings goes on when there is nothing to do.
    var ended = 0
    stage.runner.endTrial = { ended += 1 }
    for action in [ShortcutAction.mode, .microphone, .clear, .pin, .keep] { try await stage.run(action) }
    #expect(stage.model.settings.hints.mode == .work && ended == 0)
    try await stage.run(.ask)
    #expect(hints.hints.isOn && stage.controller.presentation.mode == .full && stage.controller.presentation.isPinned)
    #expect(stage.panel.draft.isFocused && !stage.panel.draft.isWanted && ended == 1)
    try await stage.run(.mode)
    #expect(stage.model.settings.hints.mode == .interview)
    try await stage.run(.panel)
    #expect(stage.controller.presentation.mode == .shut)
    try await stage.run(.dayForward)
    #expect(stage.controller.presentation.mode == .full && stage.panel.dayOffset == 1)
    try await stage.run(.dayBack)
    try await stage.run(.dayBack)
    #expect(stage.panel.dayOffset == 0)
    try await stage.run(.record)
    #expect(stage.world.active.contains(.rec))
    try await stage.run(.record)
    #expect(!stage.world.active.contains(.rec) && stage.world.active.contains(.trans))
    // A part that is off does nothing until it is switched on, by its own shortcut too.
    try await stage.run(.turnHints)
    #expect(!stage.model.settings.enabledParts.contains(.hint))
    let wasOn = hints.hints.isOn
    try await stage.run(.hints)
    #expect(hints.hints.isOn == wasOn)
    try await stage.run(.turnHints)
    #expect(stage.model.settings.enabledParts.contains(.hint))
}

@MainActor
@Test func cardsArePutAwayExceptThePinnedOnes() async throws {
    let stage = Stage([.hint], hints: .many), hints = stage.model.services.hints
    defer { stage.leave() }
    let last = try #require(hints.cards.last), before = last.isPinned
    try await stage.run(.pin)
    #expect(hints.cards.last?.isPinned == !before)
    if before { try await stage.run(.pin) }
    try await stage.run(.clear)
    #expect(hints.cards.contains { $0.id == last.id } && hints.cards.allSatisfy(\.isPinned))
}

/// A request is answered only when its buttons have been on the screen for a second.
@MainActor
@Test func aRequestIsAnsweredOnlyWhenItIsSeen() async throws {
    let stage = Stage([.ask])
    defer { stage.leave() }
    try await stage.settle()
    #expect(stage.controller.presentation.mode == .card && stage.panel.showsRequest)
    stage.now += 0.9
    try await stage.run(.allow)
    #expect(stage.world.active == [.ask])
    stage.controller.send(.dismiss)
    stage.now += 60
    try await stage.run(.allow)
    #expect(stage.world.active == [.ask])
    try await stage.run(.panel)
    try await stage.run(.deny)
    #expect(stage.world.active == [.ask])
    // It was there all the time while the screen was dark.
    stage.tracker.sleepChanged(true)
    stage.now += 60
    try await stage.run(.allow)
    stage.tracker.sleepChanged(false)
    stage.now += 0.9
    try await stage.run(.allow)
    #expect(stage.world.active == [.ask])
    stage.now += 0.2
    try await stage.run(.allow)
    #expect(stage.world.active == [.work])
}

/// The tooltips tell the very button a shortcut would press.
@MainActor
@Test func theNearestCallIsJoined() {
    func builder(_ minute: Int, _ change: (inout NotchCore.Settings) -> Void = { _ in }) -> ContentBuilder {
        var scene = DemoWorld.Scene(), settings = DemoWorld.settings
        (scene.minute, scene.isFrozen) = (minute, true)
        change(&settings)
        return ContentBuilder(services: DemoWorld(scene).services, settings: settings)
    }
    // In half an hour, in a quarter of an hour, one is on and the next one begins, and in the evening without a link.
    #expect([720, 735, 755, 790, 1130].map { builder($0).nearestCall?.id } == [nil, "1", "1", "2", nil])
    let link = StateAction.openLink("https://zoom.example/architecture")
    #expect(builder(738).target(of: .join) == link && builder(738).shortcutTips.shortcut(of: link) == .join)
    #expect(builder(738) { $0.enabledParts.remove(.cal) }.target(of: .join) == nil)
    #expect(builder(738).target(of: .keep) == nil && builder(738).target(of: .allow) == nil)
    // The recording has a key only while it would work.
    #expect(builder(738).shortcutTips.shortcut(of: .record) == .record && builder(738).shortcutTips.shortcut(of: .stopRecording) == nil)
    #expect(builder(738) { $0.enabledParts.remove(.meet) }.shortcutTips.shortcut(of: .record) == nil)
}
