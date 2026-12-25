import AppKit
import CalendarCore
import ClaudeCore
import Foundation
import ImageIO
import IthildinKit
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
private func makeController(_ model: IslandModel, stillness: Bool = false) -> NotchController {
    var metrics = NotchMetrics(screenWidth: 1440, cameraWidth: 200, barHeight: 32, scale: 2)
    metrics.screenFrame.origin = CGPoint(x: -30_000, y: -30_000)
    _ = NSApplication.shared
    let controller = NotchController(panel: PanelHost(model: model), tracker: ScreenTracker(fixed: metrics), stillness: stillness)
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
