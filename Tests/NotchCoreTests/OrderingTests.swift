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
    #expect(states.count == StateID.allCases.count)
    for id in StateID.allCases {
        let golden = try #require(states[id.rawValue]), spec = id.spec
        #expect(spec.part?.rawValue == golden["part"] as? String, "\(id)")
        #expect(spec.order == golden["order"] as? Int, "\(id)")
        #expect(spec.art.rawValue == golden["art"] as? String, "\(id)")
        if id != .flag { #expect(spec.artMode == golden["artMode"] as? String, "\(id)") }
        #expect(spec.motion.rawValue == golden["motion"] as? String, "\(id)")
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
func orderAndBarMatchTheMockup(file: String) throws {
    let items = try #require(try fixture(file) as? [[String: Any]])
    #expect(items.count == (file == "mix" ? 22 : 17))
    for item in items {
        for result in try #require(item["results"] as? [[String: Any]]) {
            let active = try #require(result["active"] as? [String]).compactMap(StateID.init)
            var settings = Settings()
            settings.quiet = result["quiet"] as? Bool ?? true
            let visible = Ordering.visible(active, settings)
            #expect(visible.map(\.rawValue) == result["visible"] as? [String], "\(active)")

            let golden = try #require(result["bar"] as? [String: Any])
            let bar = Ordering.bar(visible) { DemoContent.content(of: $0, among: active) }
            #expect(bar.overflow == golden["more"] as? Int)
            let icons = try #require(golden["icons"] as? [[Any]])
            #expect(bar.icons.map { "\($0.art.rawValue) \($0.mode) \(Int($0.size))" }
                == icons.map { "\($0[0]) \($0[1]) \($0[2])" }, "\(active)")
            let values = try #require(golden["values"] as? [[String: String]])
            #expect(bar.values.map { $0.mark?.rawValue ?? "" } == values.map { $0["mark"] }, "\(active)")
            #expect(bar.values.map(\.color) == values.map { RGBA(hexString: $0["color"] ?? "") }, "\(active)")
        }
    }
}

@Test func partsCanBeSwitchedOff() {
    var settings = Settings()
    settings.enabledParts.remove(.claude)
    #expect(Ordering.visible([.work, .rec], settings) == [.rec])
}
