import Foundation

/// The curves of the mock-up, which are those of CSS.
public enum Easing: Equatable, Sendable {
    case bezier(Double, Double, Double, Double)
    /// Straight lines through (time, value) points.
    case stops([Stop])

    public struct Stop: Equatable, Sendable {
        public var time, value: Double

        public init(_ time: Double, _ value: Double) {
            self.time = time
            self.value = value
        }
    }

    public static let width = Easing.bezier(0.3, 1.25, 0.5, 1)
    public static let height = Easing.bezier(0.3, 1.12, 0.5, 1)
    public static let spring = Easing.stops([
        Stop(0, 0), Stop(0.1, 0.55), Stop(0.24, 1.5), Stop(0.33, 1.2), Stop(0.45, 0.78), Stop(0.6, 1.12),
        Stop(0.76, 0.95), Stop(1, 1)
    ])

    public func value(at progress: Double) -> Double {
        if progress <= 0 { return 0 }
        if progress >= 1 { return 1 }
        switch self {
        case .bezier(let x1, let y1, let x2, let y2):
            var low = 0.0, high = 1.0
            for _ in 0..<30 {
                let middle = (low + high) / 2
                if Self.bezier(middle, x1, x2) < progress { low = middle } else { high = middle }
            }
            return Self.bezier((low + high) / 2, y1, y2)
        case .stops(let stops):
            guard let next = stops.firstIndex(where: { $0.time >= progress }), next > 0 else { return 1 }
            let a = stops[next - 1], b = stops[next]
            return a.value + (b.value - a.value) * (progress - a.time) / (b.time - a.time)
        }
    }

    private static func bezier(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
    }
}

/// Moves the notch from one size to another. Both windows read the same value on the same tick.
public struct IslandAnimator: Equatable, Sendable {
    public private(set) var target: IslandSize
    private var from: IslandSize
    private var startMs = -Double.infinity
    private var isSpring = false

    public init(size: IslandSize) {
        target = size
        from = size
    }

    public var durationMs: Double { isSpring ? 700 : 360 }

    public func isRunning(nowMs: Double) -> Bool { nowMs - startMs < durationMs }

    public mutating func move(to size: IslandSize, spring: Bool, nowMs: Double) {
        if size == target { return }
        from = self.size(nowMs: nowMs)
        target = size
        startMs = nowMs
        isSpring = spring
    }

    public mutating func jump(to size: IslandSize) { self = IslandAnimator(size: size) }

    public func size(nowMs: Double) -> IslandSize {
        if !isRunning(nowMs: nowMs) { return target }
        let progress = (nowMs - startMs) / durationMs
        let along = (isSpring ? Easing.spring : .width).value(at: progress)
        let down = (isSpring ? Easing.spring : .height).value(at: progress)
        func mix(_ a: Double, _ b: Double, _ u: Double) -> Double { a + (b - a) * u }
        return IslandSize(
            width: mix(from.width, target.width, along), height: mix(from.height, target.height, down),
            barWidth: mix(from.barWidth, target.barWidth, along), barScale: mix(from.barScale, target.barScale, along)
        )
    }
}
