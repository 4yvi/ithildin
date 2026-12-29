import Foundation
import IthildinKit
import PixelCore
import Testing
@testable import NotchCore

private func fixture(_ name: String) throws -> Any {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../Fixtures/notch/\(name).json").standardizedFileURL
    return try JSONSerialization.jsonObject(with: Data(contentsOf: url))
}

@Test func statesMatchTheMockup() throws {
    let states = try #require(try fixture("states") as? [String: [String: Any]])
    // This mock-up knows nothing of the first minutes of a meeting, nor of the hints.
    #expect(states.count == StateID.allCases.count - 3 && states["begun"] == nil)
    #expect(StateID.begun.spec == StateSpec(.cal, 87, .cal, "now", .steady, StateID.last.spec.color, bursts: 1))
    for id in StateID.allCases where id != .begun && id.spec.part != .hint {
        let golden = try #require(states[id.rawValue]), spec = id.spec
        #expect(spec.part?.rawValue == golden["part"] as? String, "\(id)")
        #expect(spec.order == golden["order"] as? Int, "\(id)")
        #expect(spec.art.rawValue == golden["art"] as? String, "\(id)")
        if id != .flag { #expect(spec.artMode == golden["artMode"] as? String, "\(id)") }
        // Blinking spoilt the effect that repeats all the last minute.
        #expect(spec.motion.rawValue == (id == .last ? "steady" : golden["motion"] as? String), "\(id)")
        #expect(spec.color == RGBA(hexString: golden["color"] as? String ?? ""), "\(id)")
        #expect(spec.iconColor == (golden["iconColor"] as? String).flatMap { RGBA(hexString: $0) }, "\(id)")
        #expect(spec.bursts == golden["rays"] as? Int, "\(id)")
        #expect(spec.repeatSeconds == golden["repeat"] as? Int, "\(id)")
        #expect(spec.opensCard == golden["auto"] as? Bool, "\(id)")
        #expect(spec.cardSeconds == golden["time"] as? Int, "\(id)")
        #expect(spec.onTimeout?.rawValue == golden["then"] as? String, "\(id)")
    }
}

@Test(arguments: ["mix", "single"])
func newsDoWhatTheMockupDoes(file: String) throws {
    let items = try #require(try fixture(file) as? [[String: Any]])
    #expect(items.count == (file == "mix" ? 22 : 17))
    for item in items {
        let states = try #require(item["states"] as? [String]).compactMap(StateID.init)
        for result in try #require(item["results"] as? [[String: Any]]) {
            func isOn(_ key: String) -> Bool { result[key] as? Bool ?? true }
            var settings = Settings()
            settings.enabledParts.insert(.mirror)
            settings.quiet = isOn("quiet")
            settings.opensWhenAsked = isOn("askopen")
            settings.lightsUpWhenDone = isOn("donefx")
            settings.tellsAboutCountry = isOn("fnote")
            var machine = NotchMachine()
            let effects = machine.handle(.activity(states, byUser: false), settings: settings)
            let comment: Comment = "\(states), quiet \(settings.quiet), askopen \(settings.opensWhenAsked)"
            #expect(machine.active.map(\.rawValue) == result["active"] as? [String], comment)
            #expect(machine.visible.map(\.rawValue) == result["visible"] as? [String], comment)
            #expect(machine.presentation.mode.rawValue == result["mode"] as? String, comment)
            #expect(machine.presentation.cardSecondsLeft == result["left"] as? Int, comment)
            let fired = effects.compactMap { effect -> String? in
                if case .fire(let count, let id) = effect { "\(count) \(id.rawValue)" } else { nil }
            }
            #expect(fired == (result["fired"] as? [[Any]])?.map { "\($0[0]) \($0[1])" }, comment)
        }
    }
}

@Test func demoMixesAreThoseOfTheMockup() throws {
    let items = try #require(try fixture("mix") as? [[String: Any]])
    let mixes = DemoMix.all.prefix(items.count)
    #expect(mixes.map { $0.states.map(\.rawValue) } == items.map { $0["states"] as? [String] })
    #expect(mixes.map(\.minute) == items.map { $0["now"] as? Int })
    #expect(mixes.map(\.meeting) == items.map { $0["meeting"] as? Int })
}

@Test func partsCanBeSwitchedOff() {
    var settings = Settings()
    settings.enabledParts.remove(.claude)
    #expect(Ordering.visible([.work, .rec], settings) == [.rec])
}

/// The microphone of a meeting takes the colour of the hints. Without a meeting they have their own, at the very edge.
@Test func hintsShareTheMicrophone() {
    let bar = { (states: [StateID]) in
        Ordering.bar(Ordering.visible(states, Settings())) { id in
            var content = StateContent(text: id == .rec ? "17:14" : "")
            if id == .rec || id.spec.part == .hint { content.iconColor = Palette.hint }
            return content
        }
    }
    let meeting = bar([.ask, .rec, .hint])
    #expect(meeting.icons.map(\.state) == [.rec, .ask] && meeting.icons[0].art == .hmic && meeting.icons[0].color == Palette.hint)
    // The time of a recording stays red.
    #expect(meeting.values.map(\.state) == [.ask, .rec] && meeting.values[1].color == Palette.red)
    #expect(bar([.work, .hint]).icons.map(\.state) == [.hint, .work])
    let crowd = bar([.ask, .soon, .trans, .sync, .hint])
    #expect(crowd.icons.map(\.state).first == .hint && crowd.icons.count == 4 && crowd.overflow == 0)
}

@Test func aQuestionOfTheOwnerDoesNotHideOthers() {
    #expect(Ordering.visible([.hear, .stop], Settings()).first == .stop)
    #expect(Ordering.visible([.hear, .last], Settings()).first == .hear)
    #expect(Ordering.visible([.hear, .ask], Settings()) == [.ask, .hear])
    #expect(Ordering.visible([.hear, .ready, .work], Settings()) == [.ready, .hear, .work])
    // The card of Claude stays when the owner begins to ask, and it opens while he asks.
    var machine = NotchMachine()
    _ = machine.handle(.activity([.ask], byUser: false), settings: Settings())
    _ = machine.handle(.activity([.hear, .ask], byUser: false), settings: Settings())
    #expect(machine.main == .ask && machine.presentation.mode == .card)
    var other = NotchMachine()
    _ = other.handle(.activity([.hear], byUser: false), settings: Settings())
    _ = other.handle(.activity([.ask, .hear], byUser: false), settings: Settings())
    #expect(other.main == .ask && other.presentation.mode == .card)
}
