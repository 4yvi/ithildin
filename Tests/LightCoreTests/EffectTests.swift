import Foundation
import IthildinKit
import Testing
@testable import LightCore

@Test func geometryMatchesTheMockup() throws {
    for item in try #require(try Golden.json("geometry") as? [[String: Any]]) {
        let geometry = Golden.geometry(try #require(item["shape"] as? [Double]))
        #expect(abs(geometry.length - (item["length"] as? Double ?? 0)) < 1e-3)
        #expect(abs(geometry.contour - (item["contour"] as? Double ?? 0)) < 1e-3)
        for point in try #require(item["points"] as? [[Double]]) {
            // The fixture rounds distances, so a point may be a rounding step further along the path.
            let place = geometry.point(at: point[0], offset: point[1])
            #expect(abs(place.x - point[2]) < 1e-3 && abs(place.y - point[3]) < 1e-3, "\(point)")
        }
    }
}

@Test(arguments: ["bursts-1", "bursts-2", "bursts-3"])
func burstsMatchTheMockup(file: String) throws {
    let cases = try Golden.cases(file)
    #expect(cases.count == 90)
    for item in cases {
        let effect = try #require(BurstEffect(rawValue: item.effect))
        var pen = Pen(item.geometry, scale: item.scale)
        effect.draw(into: &pen, ms: item.ms, colors: Golden.colors, seed: item.seed)
        #expect(Golden.difference(pen.list, item.list) == nil, "\(item.name)")
    }
}

@Test func burstsLastAsLongAsInTheMockup() throws {
    let durations = try #require(try Golden.json("durations") as? [String: Double])
    #expect(durations.count == BurstEffect.allCases.count)
    for effect in BurstEffect.allCases { #expect(effect.durationMs == durations[effect.rawValue]) }
}

@Test func workEffectsMatchTheMockup() throws {
    let cases = try Golden.cases("work")
    #expect(cases.count == 7 * 3 * 3 * 3)
    for item in cases {
        let effect = try #require(WorkEffect(rawValue: item.effect)), limit = Reach.allCases[item.reach].limit(in: item.geometry)
        var pen = Pen(item.geometry, scale: item.scale)
        let context = WorkContext(limit: limit, thickness: 1.5, glow: 1, progress: 4.0 / 7)
        effect.draw(into: &pen, ms: item.ms, colors: Golden.colors, context: context)
        #expect(Golden.difference(pen.list, item.list) == nil, "\(item.name), reach \(item.reach)")
    }
}

@Test func workLevelsMatchTheMockup() throws {
    let root = try #require(try Golden.json("work") as? [String: Any])
    let levels = try #require(root["levels"] as? [String: [Double]])
    #expect(levels.count == WorkEffect.allCases.count)
    for effect in WorkEffect.allCases {
        for (ms, level) in zip([0.0, 400, 1700, 5200], try #require(levels[effect.rawValue])) {
            #expect(abs(effect.level(ms: ms) - level) < 1e-3)
        }
    }
}

@Test func hoverEffectsMatchTheMockup() throws {
    let cases = try Golden.cases("hover")
    #expect(cases.count == 4 * 3 * 5)
    for item in cases {
        let effect = try #require(HoverEffect(rawValue: item.effect))
        #expect(effect.isDrawn)
        var pen = Pen(item.geometry, scale: item.scale)
        effect.draw(into: &pen, ms: item.ms, pointer: 0.37, seed: item.seed)
        #expect(Golden.difference(pen.list, item.list) == nil, "\(item.name)")
    }
}

@Test func effectsSurviveAnyMoment() {
    // One colour, a tiny preview and moments outside the usual ones.
    let geometry = NotchGeometry(screenWidth: 146, width: 46, height: 14, radius: 5, fillet: 3)
    for ms in [0, 1, 5000, 9_000_000.0] {
        for effect in BurstEffect.allCases {
            var pen = Pen(geometry, scale: 0.8)
            effect.draw(into: &pen, ms: ms, colors: [Palette.red], seed: BurstQueue.randomSeed())
        }
        for effect in HoverEffect.allCases where effect.isDrawn {
            for pointer in [-1, 0, 1.0] {
                var pen = Pen(geometry, scale: 0.8)
                effect.draw(into: &pen, ms: ms, pointer: pointer, seed: BurstQueue.randomSeed())
                #expect(pen.list.count < 150, "\(effect)")
            }
        }
    }
}
