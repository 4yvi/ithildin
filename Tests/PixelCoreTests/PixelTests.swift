import Foundation
import IthildinKit
import Testing
@testable import PixelCore

private func fixture(_ name: String) throws -> Any {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../Fixtures/pixel/\(name).json").standardizedFileURL
    return try JSONSerialization.jsonObject(with: Data(contentsOf: url))
}

private func matches(_ rects: [PixelRect], _ golden: [[Any]]) -> Bool {
    rects.count == golden.count && zip(rects, golden).allSatisfy { rect, theirs in
        let numbers = [theirs[0], theirs[1], theirs[2], theirs[3], theirs[5]].map { $0 as? Double ?? .nan }
        let color = (theirs[4] as? String).flatMap { RGBA(hexString: $0) }.map(PixelColor.fixed) ?? .current
        return rect.color == color
            && zip([rect.x, rect.y, rect.w, rect.h, rect.opacity], numbers).allSatisfy { abs($0 - $1) < 1e-3 }
    }
}

private struct Film {
    var name: String
    var index: [Int]
    var frames: [[[Any]]]

    init(_ item: [String: Any], _ name: String) throws {
        self.name = name
        index = try #require(item["index"] as? [Int])
        frames = try #require(item["frames"] as? [[[Any]]])
    }
}

@Test func iconsMatchTheMockup() throws {
    let items = try #require(try fixture("art") as? [[String: Any]])
    #expect(items.count == 19)
    for item in items {
        let art = try #require(Art(rawValue: item["art"] as? String ?? "")), mode = try #require(item["mode"] as? String)
        let film = try Film(item, "\(art) \(mode)"), box = art.viewBox
        #expect(item["viewBox"] as? [Double] == [box.x, box.y, box.width, box.height])
        for (tick, index) in film.index.enumerated() {
            #expect(matches(art.frame(mode: mode, tick: tick).rects, film.frames[index]), "\(film.name) at \(tick)")
        }
    }
}

@Test func marksMatchTheMockup() throws {
    let items = try #require(try fixture("marks") as? [[String: Any]])
    #expect(items.count == Mark.allCases.count)
    for item in items {
        let mark = try #require(Mark(rawValue: item["mark"] as? String ?? "")), film = try Film(item, mark.rawValue)
        for (tick, index) in film.index.enumerated() {
            #expect(matches(mark.frame(tick: tick).rects, film.frames[index]), "\(film.name) at \(tick)")
        }
    }
}

@Test func iconsRepeatAfterTheirPeriod() {
    let modes: [Art: [String]] = [
        .crab: ["still", "work", "ask", "done", "err"], .mic: ["rec", "still"], .doc: ["type", ""], .cal: ["", "now"],
        .syn: ["run", ""], .flag: ["NL", "NL~"], .rock: ["fly"], .tel: [""], .moff: ["still"]
    ]
    for (art, modes) in modes {
        for mode in modes where mode != "still" {
            let period = art.period(mode: mode)
            for tick in 0..<period {
                #expect(art.frame(mode: mode, tick: tick) == art.frame(mode: mode, tick: tick + period), "\(art) \(mode) \(tick)")
            }
        }
    }
    for mark in Mark.allCases where mark.repeats && mark != .eq {
        for tick in 0..<mark.period { #expect(mark.frame(tick: tick) == mark.frame(tick: tick + mark.period)) }
    }
}

@Test func everyFlagIsThere() throws {
    let colors = try #require(try fixture("flag-colors") as? [String: [String]])
    #expect(Flags.codes.count == 250)
    #expect(Set(Flags.codes) == Set(colors.keys.map { $0.uppercased() }))
    for (code, expected) in colors {
        let ours = Flags.lightColors(code).map { color in
            "rgb(\([color.r, color.g, color.b].map { String(Int(($0 * 255).rounded())) }.joined(separator: ",")))"
        }
        #expect(ours == expected, "\(code)")
    }
    #expect(Flags.bitmap("??") == nil)
    #expect(Flags.lightColors("??") == [Palette.white])
}

@Test func everyLetterIsThere() throws {
    let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    var pictures = Set<PixelFrame>()
    for letter in alphabet {
        let frame = try #require(Letters.frame("\(letter)\(letter)", scale: 2)), width = try #require(Letters.width("\(letter)\(letter)"))
        #expect(!frame.rects.isEmpty && width > 5 && width < Letters.boxSize, "\(letter)")
        pictures.insert(frame)
    }
    #expect(pictures.count == alphabet.count)
    for code in ["", "N", "NLD", "nl", "N1", "ÜB"] { #expect(Letters.width(code) == nil && Letters.frame(code, scale: 2) == nil, "\(code)") }
}
