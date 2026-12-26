import Foundation

/// How much of a light is there, above all of the answer to the pointer. It comes and goes softly, also when it turns
/// back halfway.
public struct HoverFade: Equatable, Sendable {
    private static let comingMs = 460.0, leavingMs = 380.0

    private var isOn = false
    private var part = 0.0, movedMs = 0.0
    /// When it has begun: every effect starts from its beginning.
    public private(set) var sinceMs = 0.0

    public init() {}

    public mutating func move(to isOn: Bool, nowMs: Double, isStill: Bool = false) {
        if isOn != self.isOn {
            part = part(nowMs: nowMs)
            if isOn && part == 0 { sinceMs = nowMs }
            (self.isOn, movedMs) = (isOn, nowMs)
        }
        if isStill { part = isOn ? 1 : 0 }
    }

    /// From 0 to 1, slow at both ends.
    public func value(nowMs: Double) -> Double {
        let part = part(nowMs: nowMs)
        return part * part * (3 - 2 * part)
    }

    public func isRunning(nowMs: Double) -> Bool { part(nowMs: nowMs) != (isOn ? 1 : 0) }

    private func part(nowMs: Double) -> Double {
        let passed = max(0, nowMs - movedMs)
        return isOn ? min(1, part + passed / Self.comingMs) : max(0, part - passed / Self.leavingMs)
    }
}
