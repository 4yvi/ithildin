import CalendarCore
import Foundation
import IthildinKit
import Testing
@testable import Ithildin
@testable import NotchCore

private func fixture(_ name: String) throws -> Any {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../Fixtures/\(name).json").standardizedFileURL
    return try JSONSerialization.jsonObject(with: Data(contentsOf: url))
}

@MainActor
private func model(_ scene: DemoWorld.Scene, _ settings: Settings = Settings()) -> (IslandModel, DemoWorld) {
    let world = DemoWorld(scene)
    return (IslandModel(services: world.services, settings: settings), world)
}

/// Icons, values, marks and colours of the strip in every mix.
@MainActor
@Test(arguments: ["mix", "single"])
func stripMatchesTheMockup(file: String) throws {
    for item in try #require(try fixture("notch/\(file)") as? [[String: Any]]) {
        var scene = DemoWorld.Scene()
        scene.states = try #require(item["states"] as? [String]).compactMap(StateID.init)
        scene.minute = try #require(item["now"] as? Int)
        scene.meeting = try #require(item["meeting"] as? Int)
        scene.isFrozen = true
        let (model, world) = model(scene)
        for result in try #require(item["results"] as? [[String: Any]]) {
            world.set(try #require(result["active"] as? [String]).compactMap(StateID.init))
            let visible = try #require(result["visible"] as? [String]).compactMap(StateID.init)
            let golden = try #require(result["bar"] as? [String: Any]), bar = Ordering.bar(visible, content: model.builder.content)
            let comment: Comment = "\(visible)"
            #expect(bar.overflow == golden["more"] as? Int, comment)
            let icons = try #require(golden["icons"] as? [[Any]])
            #expect(bar.icons.map { "\($0.art.rawValue) \($0.mode) \(Int($0.size))" } == icons.map { "\($0[0]) \($0[1]) \($0[2])" }, comment)
            let values = try #require(golden["values"] as? [[String: String]])
            #expect(bar.values.map { $0.text ?? "" } == values.map { $0["text"] }, comment)
            #expect(bar.values.map { $0.mark?.rawValue ?? "" } == values.map { $0["mark"] }, comment)
            #expect(bar.values.map(\.color) == values.map { RGBA(hexString: $0["color"] ?? "") }, comment)
        }
    }
}

/// What the calendars say about every meeting, at ten moments.
@MainActor
@Test func wordsOfTheCalendarsMatchTheMockup() throws {
    let golden = try #require(try fixture("calendar/layouts") as? [String: Any])
    for item in try #require(golden["cases"] as? [[String: Any]]) {
        let day = try #require(item["day"] as? Int), now = item["now"] as? Int
        let views = try #require(item["views"] as? [String: [String: Any]])
        var scene = DemoWorld.Scene()
        scene.meeting = item["meeting"] as? Int ?? 1
        let (model, _) = model(scene), events = model.services.calendar.events(dayOffset: day - 25)
        let schedule = DaySchedule(events: events, now: now), text = EventText(schedule, .en)
        func lines(_ view: String) -> [String]? { views[view]?["lines"] as? [String] }
        #expect(schedule.events.map(text.when) == lines("road"), "day \(day) at \(now ?? -1)")
        #expect(schedule.events.map(text.status) == lines("board"), "day \(day) at \(now ?? -1)")
        #expect(schedule.events.map(text.block) == lines("tape"), "day \(day) at \(now ?? -1)")
    }
}

/// Every button of the demo leads somewhere.
@MainActor
@Test func buttonsMoveTheDemo() {
    func after(_ states: [StateID], _ press: (IslandModel) -> Void) -> [StateID] {
        var scene = DemoWorld.Scene()
        scene.states = states
        let (model, world) = model(scene)
        model.servicesChanged()
        var isAnswer = false
        model.onStates = { isAnswer = $1 }
        press(model)
        #expect(isAnswer || world.active == states)
        return world.active
    }
    #expect(after([.ask]) { $0.perform(.allow("0")) } == [.work])
    #expect(after([.offer, .work]) { $0.perform(.record) } == [.rec, .work])
    #expect(after([.offer]) { $0.perform(.notNow) } == [.call])
    #expect(after([.call]) { $0.perform(.record) } == [.rec])
    #expect(after([.rec]) { $0.perform(.stopRecording) } == [.trans])
    #expect(after([.stop]) { $0.perform(.keepRecording) } == [.rec])
    #expect(after([.ready]) { $0.perform(.later) } == [.idle])
}

@MainActor
@Test func anUnansweredCardGoesOn() {
    var scene = DemoWorld.Scene()
    scene.states = [.offer]
    let (model, world) = model(scene)
    model.timedOut(.offer)
    #expect(world.active == [.call])
}

/// Starts at "now", goes both ways and stops at the ends.
@MainActor
@Test(arguments: [CalendarStyle.road, .tape, .radio, .sound, .city, .space])
func calendarsScrollBothWays(style: CalendarStyle) {
    var settings = Settings()
    settings.calendarStyle = style
    let (model, _) = model(DemoWorld.Scene(), settings)
    var presentation = Presentation()
    presentation.mode = .full
    let state = model.builder.panel(presentation, visible: [], dayOffset: 0, selected: nil)
    guard let day = state.day else { return #expect(Bool(false)) }
    let strip = StripModel()
    strip.prepare(day, viewport: 590, reveals: false, isAnimated: false)
    let start = strip.offset
    #expect(start > 0 && start < strip.content - 590)
    strip.move(by: -40)
    #expect(strip.offset < start)
    strip.move(by: 80)
    #expect(strip.offset > start)
    // The picture follows the hand: pulling to the right shows what was before.
    strip.drag(by: 30)
    #expect(strip.wasDragged && strip.offset == start + 10)
    strip.move(by: -1_000_000)
    #expect(strip.offset == 0)
    strip.move(by: 1_000_000)
    #expect(strip.offset == strip.content - 590)
}

/// A lone button and those of a meeting stand on the right, several others in a row under the text.
/// The percentage of a transcription is left to its bar.
@MainActor
@Test func aLoneButtonStandsOnTheRight() {
    func main(_ state: StateID) -> PanelState.Item {
        var scene = DemoWorld.Scene()
        scene.states = [state]
        let (model, _) = model(scene)
        return PanelState.Item(id: state, content: model.builder.content(of: state))
    }
    for state in [StateID.rec, .call, .done, .soon, .begun] { #expect(CardView.isBeside(main(state)), "\(state)") }
    for state in [StateID.ask, .offer, .stop, .ready] { #expect(!CardView.isBeside(main(state)), "\(state)") }
    let transcription = main(.trans).content
    #expect(transcription.progress != nil && !(transcription.title + transcription.detail).contains("%"))
}

/// The three newest by their beginning, whatever the notch tells about, and none while others may see the screen.
@MainActor
@Test func theLatestRecordingsInThePanel() {
    var scene = DemoWorld.Scene(), settings = Settings()
    scene.states = [.trans]
    scene.minute = 1000
    scene.isFrozen = true
    let (model, world) = model(scene)
    #expect(world.recent.first?.id == "1" && model.builder.latest.map(\.id) == ["3", "2", "1"])
    #expect(model.builder.latest.map { $0.note ?? "" } == ["", "", "transcribing 64%"])
    #expect(model.builder.latest.map(\.buttons.count) == [2, 2, 0])
    for state in [StateID.rec, .call, .offer, .stop] {
        world.set([state])
        #expect(model.builder.latest.isEmpty && model.builder.recorder == nil)
    }
    world.set([.idle])
    settings.enabledParts.remove(.meet)
    #expect(!model.builder.latest.isEmpty && ContentBuilder(services: world.services, settings: settings).latest.isEmpty)
}

/// A meeting nobody has noticed: one click in the panel records it.
@MainActor
@Test func aRecordingCanBeStartedInThePanel() throws {
    var scene = DemoWorld.Scene()
    (scene.states, scene.isFrozen) = ([.idle], true)
    let (model, world) = model(scene)
    model.perform(try #require(model.builder.recorder).button.action)
    #expect(world.active.contains(.rec) && model.builder.recorder == nil)
}

@MainActor
@Test func aFailedRecordingCanBeTriedAgain() {
    var scene = DemoWorld.Scene()
    scene.hasFailedRecordings = true
    let failed = model(scene).0.builder.latest.filter(\.hasFailed)
    #expect(failed.map(\.note) == ["error"] && failed.first?.buttons.map(\.action) == [.transcribe("release")])
}

/// What needs the owner first, then the latest. The names are for his eyes only.
@MainActor
@Test func theSessionsInThePanel() {
    var scene = DemoWorld.Scene(), presentation = Presentation()
    (scene.states, scene.history, scene.isFrozen) = ([.work, .err, .ask], .many, true)
    presentation.mode = .full
    let (model, world) = model(scene)
    func panel(_ states: [StateID]) -> PanelState {
        world.set(states)
        return model.builder.panel(presentation, visible: Ordering.visible(states, Settings()), dayOffset: 0, selected: nil)
    }
    let rows = panel([.work, .err, .ask]).sessions
    #expect(rows.map(\.state) == [.ask, .err, .work, .idle, .idle, .idle])
    #expect(rows.map(\.detail) == ["needs permission", "error", "working", "5 min ago", "yesterday, 18:05", "Dec 23, 12:18"])
    #expect(rows.allSatisfy { $0.button?.title == "Open" } && rows[3].name == "Tidy up the docs")
    // Of the finished ones only that which nobody has looked at keeps its tick.
    #expect(rows[3...].map(\.mark) == [.tick, nil, nil])
    #expect(panel([.rec, .work]).sessions.map(\.name) == ["moon-base", "moon-base", "star-map", "moon-base"])
    // The list says it already. Only an error has something to add.
    #expect(panel([.done, .work]).items.isEmpty && panel([.work]).items.map(\.id) == [.work] && panel([.err]).items.map(\.id) == [.err])
}

/// A session that waits for its first task is no news, and an empty list leaves no line behind.
@MainActor
@Test func aSessionWithoutWorkIsNotListed() {
    var scene = DemoWorld.Scene(), presentation = Presentation()
    (scene.history, presentation.mode) = (.none, .full)
    let state = model(scene).0.builder.panel(presentation, visible: [], dayOffset: 0, selected: nil)
    #expect(state.isClaudeConnected && !state.hasSessions)
    scene.hasHooks = false
    #expect(model(scene).0.builder.panel(presentation, visible: [], dayOffset: 0, selected: nil).hasSessions)
}

/// The meeting has begun: a blue way in, and a grey word that he is there.
@MainActor
@Test func aBeginningHasTwoWaysOut() {
    func scene(_ states: [StateID], _ minute: Int) -> (IslandModel, DemoWorld) {
        var scene = DemoWorld.Scene()
        (scene.states, scene.minute, scene.isFrozen) = (states, minute, true)
        return model(scene)
    }
    let (island, world) = scene([.begun], 750), content = island.builder.content(of: .begun)
    #expect(content.text == "0:24" && content.repeatsEffect && content.link == "https://zoom.example/architecture")
    #expect(content.buttons.map(\.action) == [.openLink("https://zoom.example/architecture"), .alreadyHere("1")])
    island.perform(.openLink("https://zoom.example/architecture"))
    #expect(world.active == [.offer])

    // No link, and another meeting is being recorded.
    let gym = scene([.begun, .rec], 1140), calm = gym.0.builder.content(of: .begun)
    #expect(calm.buttons.map(\.action) == [.alreadyHere("4")] && !calm.repeatsEffect)
    gym.0.perform(.alreadyHere("4"))
    #expect(gym.1.active == [.rec])
}
