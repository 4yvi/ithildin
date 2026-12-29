import Foundation
import IthildinKit

/// One flag becomes another: the old one flies apart in pixels, waves of dots in the colours of the new one go outwards,
/// and the new one gathers. In points around the middle of the flag, y goes down.
public struct FlagBurst: Sendable {
    public struct Square: Equatable, Sendable {
        /// The middle.
        public var x, y: Double
        public var size: Double
        public var color: RGBA
        public var opacity: Double
    }

    /// Seconds.
    public static let duration = 1.6
    /// Everything stays inside.
    public static let width = 56.0, height = 48.0
    /// The old flag has not moved before the first part, the new one is whole after the second.
    public static let isWhole = (before: 0.04, after: 0.88)

    private let old, new: MenuFlag
    private let waves: [RGBA]
    private let chances: [Chance]

    /// What makes one pixel fly unlike the others.
    private struct Chance {
        var angle, distance, delay: Double
    }

    /// Nil when there is no picture of the new flag.
    public init?(from old: MenuFlag, to code: String) {
        guard let new = MenuFlag(code) else { return nil }
        (self.old, self.new) = (old, new)
        let colors = Flags.lightColors(code)
        waves = (0..<3).map { colors[$0 % colors.count] }
        var dice = Dice(state: 7)
        chances = old.colors.indices.map { _ in Chance(angle: dice.roll(), distance: dice.roll(), delay: dice.roll()) }
    }

    /// `part`: 0 is the whole old flag, 1 the whole new one. `tick` is the one of the wave, as for the flag at rest.
    public func squares(at part: Double, tick: Int) -> [Square] {
        var squares: [Square] = []
        // `size` in points.
        func add(_ x: Double, _ y: Double, _ size: Double, _ color: RGBA, _ opacity: Double) {
            // Fainter ones are not seen.
            if opacity >= 0.03 { squares.append(Square(x: x, y: y, size: size, color: color, opacity: min(1, opacity))) }
        }
        for (index, color) in waves.enumerated() {
            let way = (part - 0.14 - Double(index) * 0.12) / 0.5
            if way <= 0 || way >= 1 { continue }
            for dot in Self.outline(Self.slowing(way) * 12) { add(dot.x, dot.y, 1.575 * (1 - way * 0.55), color, pow(1 - way, 0.7)) }
        }
        let leaving = Self.slowing((part - 0.04) / 0.42), fading = 1 - Self.clamped((part - 0.16) / 0.28)
        for (index, chance) in chances.enumerated() {
            let (row, column) = index.quotientAndRemainder(dividingBy: FlagBitmap.width)
            let distance = 5 + chance.distance * 11
            /// The place of the pixel in a flag, and how far away from it the pixel flies.
            func way(_ flag: MenuFlag) -> (x: Double, y: Double, far: (x: Double, y: Double)) {
                let x = (Double(column) - Double(FlagBitmap.width - 1) / 2) * MenuFlag.unit
                let y = (Double(row) - Double(FlagBitmap.height) / 2 + flag.lift(column, tick)) * MenuFlag.unit
                let angle = atan2(y, x) + (chance.angle - 0.5) * 0.5
                return (x, y, (cos(angle) * distance, sin(angle) * distance * 0.8))
            }
            let from = way(old), to = way(new)
            add(from.x + from.far.x * leaving, from.y + from.far.y * leaving, (1 - 0.5 * leaving) * MenuFlag.unit, old.colors[index], fading)
            let since = part - 0.36 - chance.delay * 0.12, left = 1 - Self.springing(since / 0.4)
            add(to.x + to.far.x * left, to.y + to.far.y * left, MenuFlag.unit, new.colors[index], Self.clamped(since / 0.15))
        }
        return squares
    }

    /// Dots along a rectangle with round corners. It begins right around the flag and goes so many points outwards.
    private static func outline(_ gap: Double) -> [(x: Double, y: Double)] {
        let halfWidth = 9 + gap, halfHeight = 6.75 + gap, radius = max(1, min(halfHeight, 3 + gap * 0.9))
        let across = 2 * (halfWidth - radius), down = 2 * (halfHeight - radius), bend = .pi * radius / 2
        let half = across + down + 2 * bend, count = Int(2 * half / 2.6)
        return (0..<count).map { index in
            // The second half is the first one turned around the middle.
            var way = Double(index) / Double(count) * 2 * half
            let turn = way < half ? 1.0 : -1
            if way >= half { way -= half }
            let place: (x: Double, y: Double)
            if way <= across {
                place = (way - across / 2, -halfHeight)
            } else if way <= across + bend {
                let angle = (way - across) / radius
                place = (across / 2 + radius * sin(angle), -down / 2 - radius * cos(angle))
            } else if way <= across + bend + down {
                place = (halfWidth, way - across - bend - down / 2)
            } else {
                let angle = (way - across - bend - down) / radius
                place = (across / 2 + radius * cos(angle), down / 2 + radius * sin(angle))
            }
            return (place.x * turn, place.y * turn)
        }
    }

    private static func clamped(_ value: Double) -> Double { min(1, max(0, value)) }
    private static func slowing(_ value: Double) -> Double { 1 - pow(1 - clamped(value), 3) }

    /// Goes a little too far and comes back.
    private static func springing(_ value: Double) -> Double {
        let rest = clamped(value) - 1
        return 1 + 2.2 * rest * rest * rest + 1.2 * rest * rest
    }

    /// The same numbers every time (SplitMix64).
    private struct Dice {
        var state: UInt64

        mutating func roll() -> Double {
            state &+= 0x9e37_79b9_7f4a_7c15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xbf58_476d_1ce4_e5b9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94d0_49bb_1331_11eb
            return Double((mixed ^ (mixed >> 31)) >> 11) / Double(1 << 53)
        }
    }
}
