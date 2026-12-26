import AppKit
import CalendarCore
import ClaudeCore
import Foundation
import ImageIO
import IthildinKit
import PixelCore
import Testing
import UniformTypeIdentifiers
@testable import Ithildin
@testable import NotchCore

/// Answers what it is told to and remembers what it has been asked for.
@MainActor
private final class Spy: StateProviding, ClaudeProviding, CalendarProviding {
    var onChange: () -> Void = {}
    var active: [StateID] = [.idle]
    var now = Date()
    var calendar = Calendar(identifier: .gregorian)
    var opened: [URL] = []
    var answered: [String] = []
    var sessions: [ClaudeSession] = []
    var hookStatus = HookStatus.installed
    var access = AccessState.granted
    var days: [Int: [DayEvent]] = [:]

    func secondPassed() {}
    func open(_ link: URL) { opened.append(link) }
    func answer(_ decision: PermissionDecision, request: String) { answered.append(request) }
    func readHookStatus() {}
    func openHost(session: String) {}
    func connect() throws -> URL? { nil }
    func disconnect() throws -> URL? { nil }
    func events(dayOffset: Int) -> [DayEvent] { days[dayOffset] ?? [] }
    func requestAccess() {}
    func choices(for source: DayEvent.Source) -> [CalendarChoice] { [] }

    var model: IslandModel {
        var services = NoServices.make()
        (services.states, services.claude, services.calendar) = (self, self, self)
        return IslandModel(services: services)
    }

    /// Of 2030-05-06.
    func setTime(_ hour: Int, _ minute: Int, _ second: Int) throws {
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Amsterdam"))
        now = try #require(calendar.date(from: DateComponents(year: 2030, month: 5, day: 6, hour: hour, minute: minute, second: second)))
    }
}

/// An event comes from other people: only pages of the web are opened.
@MainActor
@Test func onlyWebPagesAreOpened() {
    let spy = Spy(), model = spy.model
    for link in ["file:///etc/hosts", "tel:112", "x-moon://base", "", "meet.example/standup"] { model.perform(.openLink(link)) }
    #expect(spy.opened.isEmpty)
    model.perform(.openLink("https://meet.example/standup"))
    #expect(spy.opened.map(\.absoluteString) == ["https://meet.example/standup"])
}

@MainActor
@Test func aMeetingAfterMidnightIsSeenBeforeIt() throws {
    let spy = Spy(), model = spy.model
    func event(_ id: String, _ start: Int, _ end: Int) -> DayEvent {
        DayEvent(id: id, title: id, start: start, end: end, source: .work)
    }
    try spy.setTime(23, 59, 30)
    // The first one runs over midnight, so it is there on both days.
    spy.days = [0: [event("Night shift", 1380, 1440)], 1: [event("Night shift", 0, 60), event("Launch", 0, 30), event("Later", 300, 330)]]
    let last = model.builder.content(of: .last)
    #expect(last.text == "0:30" && last.detail == "Launch")
    try spy.setTime(23, 50, 0)
    let soon = model.builder.content(of: .soon)
    #expect(soon.text == "10 min" && soon.detail == "Launch")
    spy.days[1] = [event("Later", 60, 330)]
    #expect(model.builder.content(of: .soon).title == Phrase.noMoreMeetings(.en))
}

@MainActor
@Test func aMeetingWithoutATitleHasAName() throws {
    let spy = Spy(), model = spy.model
    try spy.setTime(10, 0, 0)
    spy.days = [0: [DayEvent(id: "1", title: " ", start: 610, end: 640, source: .work)]]
    #expect(model.builder.content(of: .soon).detail == "Untitled")
    model.settings.speak(.ru)
    #expect(model.builder.schedule(dayOffset: 0).events.map(\.title) == ["Без названия"])
}

@MainActor
@Test func onlyACallWithAnAddressIsJoinedWithAButton() throws {
    let spy = Spy(), model = spy.model
    try spy.setTime(10, 0, 0)
    var event = DayEvent(id: "1", title: "Demo", start: 610, end: 640, source: .work)
    spy.days = [0: [event]]
    #expect(model.builder.content(of: .soon).buttons.isEmpty)
    let url = try #require(URL(string: "https://calls.example/room"))
    event.link = MeetingLink(url: url, service: .other)
    spy.days = [0: [event]]
    #expect(model.builder.content(of: .soon).buttons.map(\.action) == [.openLink(url.absoluteString)])
}

/// Without a word from the service about which meeting has begun nobody is put into another one.
@MainActor
@Test func aBeginningIsNotGuessed() throws {
    let spy = Spy(), model = spy.model
    try spy.setTime(10, 1, 0)
    spy.days = [0: [DayEvent(id: "1", title: "Demo", start: 570, end: 640, source: .work)]]
    let content = model.builder.content(of: .begun)
    #expect(content.buttons.isEmpty && content.detail.isEmpty && content.text == nil && !content.repeatsEffect)
}

/// Another session is news, other words of the same one are not.
@MainActor
@Test func anotherQuestionIsNews() {
    let spy = Spy(), model = spy.model
    var repeated: [StateID] = [], changes = 0
    model.onRepeated = { repeated.append($0) }
    model.onContent = { changes += 1 }
    func session(_ id: String, _ status: SessionStatus = .waiting, note: String = "npm test") -> ClaudeSession {
        ClaudeSession(id: id, project: "moon-base", status: status, note: note, updatedAt: Date())
    }
    spy.active = [.ask]
    spy.sessions = [session("a"), session("b", .working)]
    spy.onChange()
    #expect(repeated.isEmpty)
    spy.sessions[0] = session("a", note: "npm run build")
    spy.onChange()
    #expect(repeated.isEmpty && changes == 1)
    spy.sessions[1] = session("b")
    spy.onChange()
    #expect(repeated == [.ask])
    spy.sessions.removeFirst()
    spy.onChange()
    #expect(repeated == [.ask])
}

@MainActor
@Test func wholeSecondsChangeOnTheSecond() {
    func next(_ pace: Double, _ time: Double) -> Double {
        NotchController.nextBeat(of: pace, after: Date(timeIntervalSince1970: time)).timeIntervalSince1970
    }
    #expect(abs(next(1, 1000.7) - 1001.01) < 1e-6 && abs(next(1, 1000.02) - 1001.01) < 1e-6)
    #expect(abs(next(60, 1230) - 1260.1) < 1e-6)
}

/// A small file with a huge picture in it is refused before it is unpacked.
@Test func refusesHugePictures() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ithildin-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func file(_ width: Int) throws -> String {
        let url = folder.appendingPathComponent("\(width).png")
        let context = try #require(CGContext(
            data: nil, width: width, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        let image = try #require(context.makeImage())
        let target = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, image, nil)
        #expect(CGImageDestinationFinalize(target))
        return url.path
    }
    #expect(Backdrop.picture(try file(8192))?.width == 8192)
    #expect(Backdrop.picture(try file(8193)) == nil)
    #expect(Backdrop.picture(folder.path) == nil)
}

/// While the window is still as large as the panel was, clicks go to what is under it, whatever else changes.
@MainActor
@Test func theShrinkingWindowTakesNoClicks() {
    let metrics = NotchMetrics(screenWidth: 1440, cameraWidth: 200, barHeight: 32, scale: 2)
    let panel = PanelHost(model: IslandModel(services: NoServices.make()))
    let window = IslandWindow(metrics: metrics, bar: BarView(barHeight: 32, scale: 2), panel: panel)
    window.passClicks(wasOpen: true, isOpen: false)
    #expect(window.ignoresMouseEvents)
    window.passClicks(wasOpen: false, isOpen: false)
    #expect(window.ignoresMouseEvents)
    window.passClicks(wasOpen: false, isOpen: true)
    #expect(!window.ignoresMouseEvents)
    window.passClicks(wasOpen: false, isOpen: false)
    #expect(!window.ignoresMouseEvents)
}

/// The whole notch far away from any screen, whatever this Mac has and is set to.
@MainActor
private func makeController(_ model: IslandModel, panel: PanelHost? = nil, stillness: Bool = false) -> NotchController {
    var metrics = NotchMetrics(screenWidth: 1440, cameraWidth: 200, barHeight: 32, scale: 2)
    metrics.screenFrame.origin = CGPoint(x: -30_000, y: -30_000)
    _ = NSApplication.shared
    let controller = NotchController(panel: panel ?? PanelHost(model: model), tracker: ScreenTracker(fixed: metrics), stillness: stillness)
    controller.content = { model.builder.content(of: $0) }
    return controller
}

/// The window grows before the notch does and shrinks after it, and takes no clicks in between.
@MainActor
@Test(arguments: [false, true]) func theWindowFollowsTheNotch(isStill: Bool) async throws {
    let controller = makeController(IslandModel(services: DemoWorld(DemoWorld.Scene()).services), stillness: isStill)
    let window = try #require(controller.islandWindow), shut = window.fittedSize
    // From the very beginning, or the pointer would never be seen.
    #expect(shut == CGSize(width: 200, height: 32))
    controller.send(.barClicked)
    let open = window.fittedSize
    #expect(open.width > shut.width && open.height > shut.height + 100 && !window.ignoresMouseEvents)
    controller.send(.escape)
    if !isStill {
        #expect(window.fittedSize == open && window.ignoresMouseEvents)
        // The states change while it shrinks. That does not let it take clicks earlier.
        controller.show([.work])
        #expect(window.ignoresMouseEvents)
        for _ in 0..<50 where window.ignoresMouseEvents { try await Task.sleep(for: .milliseconds(100)) }
    }
    #expect(window.fittedSize.height == shut.height)
    #expect(!window.ignoresMouseEvents)
    window.orderOut(nil)
}

/// Going to another page ends a trial, but not a flash of something real.
@MainActor
@Test func onlyATrialIsPutOut() {
    let model = IslandModel(services: NoServices.make()), controller = makeController(model)
    let preview = NotchPreview(model: model, panel: PanelHost(model: model), controller: controller)
    let settings = SettingsModel(island: model, preview: preview)
    controller.fire(.done, count: 1)
    settings.open(.notch)
    #expect(controller.isFlashing)
    preview.show(.flash(.rays, [Palette.red]))
    settings.open(.effects)
    #expect(!controller.isFlashing)
    // Something real comes while the trial is on.
    preview.show(.flash(.rays, [Palette.red]))
    controller.fire(.done, count: 1)
    settings.open(.notch)
    #expect(controller.isFlashing)
    controller.islandWindow?.orderOut(nil)
}

/// The light of a state is seen around the closed notch, also when the state would open its card. Another subject ends it.
@MainActor
@Test func aLightIsTriedOnTheClosedNotch() {
    let model = IslandModel(services: NoServices.make()), panel = PanelHost(model: model), controller = makeController(model, panel: panel)
    defer { controller.islandWindow?.orderOut(nil) }
    AppDelegate.connect(model, panel, controller)
    let settings = SettingsModel(island: model, preview: NotchPreview(model: model, panel: panel, controller: controller))
    settings.open(.effects)
    settings.select(.state(.ask))
    settings.setLight(.work(.dots), of: .ask)
    #expect(controller.main == .ask && controller.presentation.mode == .shut && !controller.isFlashing)
    settings.setLightColor(Palette.pink, of: .ask)
    #expect(controller.main == .ask && settings.settings.shine(of: .ask, content: StateContent()).colors == [Palette.pink])
    settings.setBurstColor(Palette.lime, of: .ask)
    #expect(controller.flashColors == [[Palette.lime]])
    // Without a flash the colour of news is that of their outline.
    settings.select(.state(.done))
    settings.setBurst(.off, of: .done)
    #expect(controller.main == .idle)
    settings.setBurstColor(Palette.violet, of: .done)
    #expect(controller.main == .done && controller.presentation.mode == .shut && !controller.isFlashing)
    #expect(settings.settings.shine(of: .done, content: StateContent()).colors == [Palette.violet])
    settings.select(.state(.rec))
    #expect(controller.main == .idle && model.guest == nil)
}

/// A trial of a light ends by itself, and never covers what is real.
@MainActor
@Test func aLightIsTriedOnlyForAMoment() async throws {
    let spy = Spy(), model = spy.model, panel = PanelHost(model: model), controller = makeController(model, panel: panel)
    defer { controller.islandWindow?.orderOut(nil) }
    AppDelegate.connect(model, panel, controller)
    let preview = NotchPreview(model: model, panel: panel, controller: controller)
    model.servicesChanged()
    preview.lightSeconds = 0.05
    preview.show(.light(.err))
    #expect(controller.main == .err)
    for _ in 0..<50 where model.guest != nil { try await Task.sleep(for: .milliseconds(50)) }
    #expect(model.guest == nil && controller.main == .idle)
    preview.lightSeconds = 60
    preview.show(.light(.rec))
    // The window has gone behind another one.
    preview.endLight()
    #expect(model.guest == nil && controller.main == .idle)
    // Something real comes, and then nothing covers it.
    preview.show(.light(.work))
    spy.active = [.rec]
    spy.onChange()
    #expect(model.guest == nil && controller.main == .rec)
    for trial in [NotchPreview.Trial.light(.ask), .flash(.rays, [Palette.red])] {
        preview.show(trial)
        #expect(model.guest == nil && controller.main == .rec && !controller.isTrying)
    }
    // What never gets to the notch is not tried there.
    spy.active = [.idle]
    spy.onChange()
    model.settings.offersToRecord = false
    model.settings.enabledParts.remove(.claude)
    for state in [StateID.offer, .ask, .sync] {
        preview.show(.light(state))
        #expect(model.guest == nil && controller.main == .idle, "\(state)")
    }
}

/// The flash lights the outline up at once: not in the grey of the notch at rest.
@MainActor
@Test func theFirstFrameHasTheColourOfTheState() {
    let controller = makeController(IslandModel(services: NoServices.make()))
    defer { controller.islandWindow?.orderOut(nil) }
    controller.send(.pointerEntered)
    controller.clock?.onTick(FrameClock.nowMs + 1000)
    #expect(controller.scene?.outline == 1)
    controller.show([.rec])
    #expect(controller.isFlashing && controller.scene?.colors == [Palette.red] && controller.scene?.motion == .breath)
}

/// Another request of a real session comes while the notch shows a made-up one.
@MainActor
@Test func aRealRequestEndsATrial() {
    let spy = Spy(), model = spy.model
    func session(_ id: String) -> ClaudeSession {
        ClaudeSession(id: id, project: "moon-base", status: .waiting, request: .init(id: id, question: ShownText("ls")), updatedAt: Date())
    }
    (spy.active, spy.sessions) = ([.ask], [session("a")])
    model.servicesChanged()
    var scene = DemoWorld.Scene(), repeated: [StateID] = []
    scene.states = [.ask]
    model.onRepeated = { repeated.append($0) }
    model.invite(DemoWorld(scene).services)
    spy.onChange()
    #expect(model.guest != nil)
    spy.sessions.append(session("b"))
    spy.onChange()
    #expect(model.guest == nil && repeated == [.ask])
}

/// A real request behind an offer to record, in a notch that is wired like in the app.
@MainActor
private struct Desk {
    let spy = Spy(), model: IslandModel, controller: NotchController
    private let time = Time()

    private final class Time { var now = Date() }

    init(_ active: [StateID]) {
        model = spy.model
        let panel = PanelHost(model: model)
        controller = makeController(model, panel: panel, stillness: true)
        AppDelegate.connect(model, panel, controller)
        model.clock = { [time] in time.now }
        spy.sessions = [ClaudeSession(
            id: "a", project: "moon-base", status: .waiting, request: .init(id: "1", question: ShownText("ls")), updatedAt: time.now
        )]
        come(active)
    }

    func come(_ active: [StateID]) {
        spy.active = active
        spy.onChange()
    }

    func wait(_ seconds: Double = 0.6) { time.now += seconds }

    /// Whether the press has given the permission.
    func allows() -> Bool {
        spy.answered = []
        model.perform(.allow("1"))
        // The next change is not an answer to this press, so the card stays open.
        model.perform(.allow("0"))
        return !spy.answered.isEmpty
    }
}

/// The click was on its way to "Record".
@MainActor
@Test func aButtonThatHasJustMovedDoesNotAllow() {
    let desk = Desk([.offer, .ask])
    defer { desk.controller.islandWindow?.orderOut(nil) }
    desk.controller.send(.present(.card))
    #expect(!desk.allows())
    desk.wait()
    #expect(desk.allows())
    // The offer has run out, the request is the main thing now.
    desk.come([.ask])
    #expect(desk.controller.presentation.mode == .card && !desk.allows())
    desk.wait(0.4)
    #expect(!desk.allows())
    desk.wait(0.2)
    #expect(desk.allows())
    // Something else has come before it, or under it.
    for active in [[StateID.stop, .ask], [.ask, .rec]] {
        desk.come(active)
        #expect(!desk.allows())
        desk.wait()
        #expect(desk.allows())
    }
    desk.controller.send(.present(.card))
    desk.wait()
    // A second that goes by moves nothing.
    desk.controller.contentChanged()
    #expect(desk.allows())
    // Other words, a larger panel, a panel that has been closed in between.
    desk.spy.sessions[0].request?.question = ShownText("ls\nrm -r moon")
    desk.spy.onChange()
    #expect(desk.controller.presentation.mode == .card && !desk.allows())
    desk.wait()
    for mode in [NotchMode.full, .shut, .card] {
        desk.controller.send(.present(mode))
        if mode != .shut { #expect(!desk.allows()) }
        desk.wait()
    }
    #expect(desk.allows())
}

/// The button or the key went down before the request came, and up long after that.
@MainActor
@Test func aPressBelongsToWhatWasUnderIt() async throws {
    let desk = Desk([.offer, .ask]), window = try #require(desk.controller.islandWindow)
    defer { window.orderOut(nil) }
    desk.controller.send(.present(.card))
    desk.wait()
    func key(_ type: NSEvent.EventType, isRepeat: Bool = false) throws {
        window.sendEvent(try #require(NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: isRepeat, keyCode: 49
        )))
    }
    try key(.keyDown)
    desk.come([.ask])
    desk.wait()
    #expect(!desk.allows())
    try key(.keyDown, isRepeat: true)
    #expect(!desk.allows())
    try key(.keyUp)
    try await Task.sleep(for: .milliseconds(50))
    #expect(desk.allows())
    // It has been held since another window had the keyboard.
    try key(.keyDown, isRepeat: true)
    #expect(!desk.allows())
    try key(.keyDown)
    #expect(desk.allows())
}

/// A real click, through the window and SwiftUI.
@MainActor
@Test func aHeldMouseButtonDoesNotAllow() async throws {
    let desk = Desk([.ask]), window = try #require(desk.controller.islandWindow)
    defer { window.orderOut(nil) }
    desk.controller.send(.present(.card))
    try await Task.sleep(for: .milliseconds(300))
    func mouse(_ type: NSEvent.EventType, _ place: CGPoint) throws {
        window.sendEvent(try #require(NSEvent.mouseEvent(
            with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
        )))
    }
    func click(_ place: CGPoint, between: () -> Void = {}) async throws -> Bool {
        desk.spy.answered = []
        try mouse(.leftMouseDown, place)
        between()
        try mouse(.leftMouseUp, place)
        try await Task.sleep(for: .milliseconds(30))
        return !desk.spy.answered.isEmpty
    }
    // Down the panel until the button is found.
    desk.wait()
    var button: CGPoint?
    for y in stride(from: 10.0, to: window.frame.height - 32, by: 10) where button == nil {
        let place = CGPoint(x: 100, y: y)
        if try await click(place) { button = place }
    }
    let place = try #require(button)
    #expect(try await click(place))
    #expect(try await !click(place) {
        desk.model.buttonsMoved()
        desk.wait()
    })
    #expect(try await click(place))
}

/// On a wide strip the panel is wider than usual. A new second must not scroll the day back.
@MainActor
@Test(arguments: [590.0, 700]) func aNewSecondKeepsThePlaceInTheDay(width: Double) {
    let world = DemoWorld(DemoWorld.Scene())
    var settings = Settings()
    settings.calendarStyle = .tape
    let model = IslandModel(services: world.services, settings: settings), panel = PanelHost(model: model)
    var presentation = Presentation()
    presentation.mode = .full
    panel.update(presentation, visible: [])
    _ = panel.height(mode: .full, width: width, limit: 2000)
    #expect(panel.strip.viewport == width)
    panel.strip.move(by: -10_000)
    // Something on the panel has changed.
    panel.look(at: nil)
    world.isRussian = true
    model.settings.speak(.ru)
    panel.update(presentation, visible: [])
    _ = panel.height(mode: .full, width: width, limit: 2000)
    #expect(panel.strip.offset == 0 && panel.strip.viewport == width)
}

/// The notch stays dark over a program that fills the screen, but not about a recording.
@MainActor
@Test func aRecordingIsSeenOverAFullScreen() throws {
    let model = IslandModel(services: NoServices.make())
    var place = NotchMetrics(screenWidth: 1440, cameraWidth: 200, barHeight: 32, scale: 2)
    place.screenFrame.origin = CGPoint(x: -30_000, y: -30_000)
    _ = NSApplication.shared
    for (metrics, isFull) in [(place, true), (place, false), (nil, true)] as [(NotchMetrics?, Bool)] {
        let controller = NotchController(
            panel: PanelHost(model: model), tracker: ScreenTracker(fixed: metrics, isFullScreen: isFull), stillness: true
        )
        defer { controller.islandWindow?.orderOut(nil) }
        #expect(controller.hasNotch == (metrics != nil))
        controller.set([.work, .rec, .trans], mode: .shut)
        #expect(controller.visibleInBar == (isFull ? [.rec] : [.rec, .trans, .work]))
        controller.set([.work, .soon], mode: .shut)
        #expect(controller.visibleInBar == (isFull ? [] : [.soon, .work]))
        controller.set([.work, .begun, .last], mode: .shut)
        #expect(controller.visibleInBar == (isFull ? [.last, .begun] : [.last, .begun, .work]))
        controller.set([.work, .soon], mode: .shut)
        controller.settings.hidesInFullScreen = false
        #expect(controller.visibleInBar == [.soon, .work])
    }
}

/// The last minute before a meeting: the light goes on until it begins, whatever is clicked. Every flash of it has the
/// colour that was chosen for the flash.
@MainActor
@Test func aClickDoesNotPutOutTheLastMinute() throws {
    let controller = makeController(IslandModel(services: NoServices.make()))
    defer { controller.islandWindow?.orderOut(nil) }
    controller.settings.effects[.last] = .init(burstColor: Palette.lime, lightColor: Palette.pink)
    controller.set([.last], mode: .shut)
    controller.send(.barClicked)
    // Far from any screen nothing ticks by itself.
    let clock = try #require(controller.clock), begin = FrameClock.nowMs
    for second in 1...60 {
        clock.onTick(begin + Double(second) * 1000)
        #expect(controller.isFlashing && clock.isRunning, "second \(second)")
        #expect(controller.flashColors.allSatisfy { $0 == [Palette.lime] } && controller.scene?.colors == [Palette.pink])
    }
    controller.set([.idle], mode: .shut)
    clock.onTick(begin + 70_000)
    #expect(!controller.isFlashing)
}

/// A state leaves with its own light. Then the notch is at rest and nothing ticks.
@MainActor
@Test func aStateLeavesSoftly() throws {
    var settings = NotchCore.Settings()
    settings.effects[.rec].light = .work(.crabs)
    settings.effects[.last].burst = .off
    let model = IslandModel(services: NoServices.make(), settings: settings), controller = makeController(model)
    defer { controller.islandWindow?.orderOut(nil) }
    controller.settings = settings
    let clock = try #require(controller.clock), film = try #require(controller.film)
    func pass(_ ms: Double) { clock.onTick(FrameClock.nowMs + ms) }
    controller.set([.rec], mode: .shut)
    #expect(clock.isRunning)
    pass(600)
    // From now on the system plays it, as it does with work.
    #expect(film.isPlaying && !clock.isRunning)
    controller.set([.idle], mode: .shut)
    #expect(!film.isPlaying && clock.isRunning)
    pass(700)
    #expect(!film.isPlaying && !clock.isRunning)
    // No flash was wanted, so nothing repeats either.
    controller.set([.last], mode: .shut)
    pass(1400)
    #expect(!controller.isFlashing && !clock.isRunning)
}

/// The voices are asked only while a recording is seen, and nobody is told about silence.
@MainActor
@Test(arguments: [false, true]) func voicesAreAskedOnlyWhileTheyAreSeen(isStill: Bool) {
    let model = IslandModel(services: DemoWorld(DemoWorld.Scene()).services), panel = PanelHost(model: model)
    let controller = makeController(model, panel: panel, stillness: isStill), beat = controller.voiceBeat
    var voices = Voices(me: 0, others: 0), pictures = 0
    controller.voices = { voices }
    #expect(!beat.isRunning)
    controller.show([.rec])
    #expect(beat.isRunning == !isStill && beat.picture == .rest)
    if !isStill {
        let show = beat.onPicture
        beat.onPicture = {
            pictures += 1
            show($0)
        }
        let start = FrameClock.nowMs
        for index in 0..<24 { beat.beat(nowMs: start + Double(index) * 80) }
        #expect(pictures == 0)
        voices = Voices(me: 0.1, others: 0)
        beat.beat(nowMs: start + 2000)
        #expect(pictures == 1 && beat.picture.level > 3)
    }
    // With reduced motion there is the usual picture, not the one of silence.
    controller.send(.barClicked)
    #expect(panel.voice.frame == (isStill ? nil : beat.picture.frame))
    controller.send(.escape)
    let bar = BarView(barHeight: 32, scale: 2, reduceMotion: isStill)
    bar.show(Ordering.bar([.rec], content: model.builder.content))
    #expect(bar.followsVoices == !isStill)
    controller.show([.idle])
    #expect(!beat.isRunning && beat.picture == .rest)
}

/// What the thread of the sound leaves is the loudest since the last question.
@Test func theLoudestIsTakenOnce() {
    let loudest = Loudest()
    #expect(loudest.take() == nil)
    for value: Float in [0.25, 0.5, 0.125, .nan, 0] { loudest.add(value) }
    #expect(loudest.take() == 0.5 && loudest.take() == nil)
    loudest.add(0)
    #expect(loudest.take().map { $0 < 0.001 } == true)
}
