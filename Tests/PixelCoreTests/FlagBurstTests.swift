import IthildinKit
import Testing
@testable import PixelCore

/// The flag at rest takes over from the film and back, so both have to be whole there.
@Test func theBurstBeginsAndEndsWithAWholeFlag() throws {
    let old = try #require(MenuFlag("DE")), new = try #require(MenuFlag("NL")), burst = try #require(FlagBurst(from: old, to: "NL"))
    func isWhole(_ flag: MenuFlag, at part: Double) -> Bool {
        let squares = burst.squares(at: part, tick: 3)
        return squares.map(\.color) == flag.colors && squares.allSatisfy { $0.size == MenuFlag.unit && $0.opacity == 1 }
    }
    #expect(isWhole(old, at: 0) && isWhole(old, at: FlagBurst.isWhole.before))
    #expect(isWhole(new, at: FlagBurst.isWhole.after + 1e-9) && isWhole(new, at: 1))
    #expect(FlagBurst(from: old, to: "??") == nil)
}

/// Black is a hole in a dark menu bar, but not in the notch.
@Test func theFlagInTheMenuBarHasNoBlack() throws {
    func colors(_ frame: PixelFrame) -> Set<PixelColor> { Set(frame.rects.map(\.color)) }
    let shown = try #require(MenuFlag("DE")).frame(tick: 2), usual = Art.flag.frame(mode: "DE~", tick: 2)
    #expect(colors(shown).subtracting(colors(usual)) == [.fixed(RGBA(hex: 0x3a3a42))] && colors(shown).count == 3)
    #expect(try #require(MenuFlag("NL")).frame(tick: 2) == Art.flag.frame(mode: "NL~", tick: 2))
}

@Test func theBurstStaysInsideItsWindow() throws {
    // One colour and many: there are always three waves.
    for (old, new) in [(MenuFlag("DE"), "NL"), (MenuFlag(grey: Palette.grey), "JP"), (MenuFlag("US"), "ZA")] {
        let old = try #require(old), burst = try #require(FlagBurst(from: old, to: new))
        for step in 0...96 {
            for square in burst.squares(at: Double(step) / 96, tick: step % 8) {
                #expect(abs(square.x) + square.size / 2 < FlagBurst.width / 2 && abs(square.y) + square.size / 2 < FlagBurst.height / 2)
            }
        }
    }
}
