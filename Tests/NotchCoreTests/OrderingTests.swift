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
    // The mock-up knows nothing of the first minutes of a meeting.
    #expect(states.count == StateID.allCases.count - 1 && states["begun"] == nil)
    #expect(StateID.begun.spec == StateSpec(.cal, 87, .cal, "now", .steady, StateID.last.spec.color, bursts: 1))
    for id in StateID.allCases where id != .begun {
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
    #expect(DemoMix.all.map { $0.states.map(\.rawValue) } == items.map { $0["states"] as? [String] })
    #expect(DemoMix.all.map(\.minute) == items.map { $0["now"] as? Int })
    #expect(DemoMix.all.map(\.meeting) == items.map { $0["meeting"] as? Int })
}

@Test func partsCanBeSwitchedOff() {
    var settings = Settings()
    settings.enabledParts.remove(.claude)
    #expect(Ordering.visible([.work, .rec], settings) == [.rec])
}
