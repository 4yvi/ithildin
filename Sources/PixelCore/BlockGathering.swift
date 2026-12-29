import Foundation
import IthildinKit

/// Pixels fly in from the right and gather in the next block of a bar, over and over. In points: x from the left end of
/// the bar, y from its middle.
public struct BlockGathering: Equatable, Sendable {
    public struct Pixel: Equatable, Sendable {
        /// Where its middle sets out from.
        public var x, y: Double
        /// The part of the way it is ahead of the clock.
        public var phase: Double
    }

    /// The blocks of a bar: how wide one is, and how far it is to the next.
    public static let block = 5.0, step = 7.0
    /// Seconds from the start of a pixel to the block.
    public static let period = 1.3
    public static let size = 2.0
    /// Nothing goes further up or down, there is text above the bar.
    public static let reach = 11.0
    public static let colors = (start: Palette.off.mixed(with: Palette.white, 0.3), end: Palette.off.mixed(with: Palette.white, 0.9))

    /// The middle of the next block.
    public let target: Double
    public let pixels: [Pixel]

    /// Nil when every block is lit.
    public init?(lit: Int, count: Int) {
        if lit >= count { return nil }
        let target = Double(lit) * Self.step + Self.block / 2, end = Self.width(count) - Self.size / 2, number = 16
        // Near the end of the bar all of them set out closer, or they would stand in one column at its edge.
        let farthest = 85.0, room = min(1, (end - target) / farthest)
        var dice = Dice(state: 7)
        self.target = target
        pixels = (0..<number).map { index in
            let distance = (25 + dice.roll() * (farthest - 25)) * room, height = (dice.roll() * 2 - 1) * (Self.reach - Self.size / 2)
            // Spread evenly, or they would come in heaps.
            return Pixel(x: target + distance, y: height, phase: (Double(index) + dice.roll()) / Double(number))
        }
    }

    public static func width(_ count: Int) -> Double { Double(count) * step - (step - block) }

    /// Where a pixel is at a moment, faster and brighter the nearer it comes.
    public func place(of pixel: Pixel, at seconds: Double) -> (x: Double, y: Double, color: RGBA) {
        let way = (seconds / Self.period + pixel.phase).truncatingRemainder(dividingBy: 1), left = 1 - way * way
        return (target + (pixel.x - target) * left, pixel.y * left, Self.colors.start.mixed(with: Self.colors.end, way))
    }
}
