import Foundation
import IthildinKit

public struct Burst: Equatable, Sendable {
    public var startMs: Double
    public var effect: BurstEffect
    public var colors: [RGBA]
    public var seed: [Double]
}

/// The flashes that are on the screen or wait for their turn.
public struct BurstQueue: Sendable {
    public static let stepMs = 520.0
    public static let limit = 4

    public private(set) var bursts: [Burst] = []

    public init() {}

    public var isEmpty: Bool { bursts.isEmpty }

    public static func randomSeed() -> [Double] { (0..<120).map { _ in Double.random(in: 0..<1) } }

    /// `count` flashes one after another. The oldest ones give way when there are too many.
    public mutating func fire(
        count: Int, effect: BurstEffect, colors: [RGBA], nowMs: Double, seed: () -> [Double] = BurstQueue.randomSeed
    ) {
        for index in 0..<max(0, count) {
            let start = nowMs + Double(index) * Self.stepMs
            bursts.append(Burst(startMs: start, effect: effect, colors: colors, seed: seed()))
        }
        if bursts.count > Self.limit { bursts.removeFirst(bursts.count - Self.limit) }
    }

    public mutating func prune(nowMs: Double, speed: Double) {
        bursts.removeAll { (nowMs - $0.startMs) * speed >= $0.effect.durationMs }
    }

    public mutating func removeAll() { bursts.removeAll() }

    /// The last minute flashes without a pause: the next burst starts when all the others are past their middle.
    public func wantsAnother(nowMs: Double, speed: Double) -> Bool {
        !bursts.contains { (nowMs - $0.startMs) * speed < $0.effect.durationMs * 0.5 }
    }
}
