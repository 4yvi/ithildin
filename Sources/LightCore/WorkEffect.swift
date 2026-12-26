import Foundation
import IthildinKit

/// How far the light reaches.
public enum Reach: String, CaseIterable, Codable, Sendable {
    case notch = "c", near = "n", edge = "e"

    public func limit(in geometry: NotchGeometry) -> Double {
        switch self {
        case .notch: geometry.contour
        case .near: min(geometry.length, geometry.contour + 260)
        case .edge: geometry.length
        }
    }
}

public struct WorkContext: Sendable {
    public var limit, thickness, glow, progress: Double

    public init(limit: Double, thickness: Double, glow: Double, progress: Double) {
        self.limit = limit
        self.thickness = thickness
        self.glow = glow
        self.progress = progress
    }
}

extension WorkContext {
    /// In place of a progress nobody knows: there and back, once in 12 seconds.
    static func swinging(ms: Double) -> Double { 0.5 - 0.5 * cos(ms * 2 * .pi / 12_000) }
}

/// How the light moves while work is going on, always from the middle of the notch to both sides.
public enum WorkEffect: String, CaseIterable, Codable, Sendable {
    case spark, breath, dash, wave, dots, fill, meter, crabs, still

    /// The brightness of the contour under the movement.
    public func level(ms: Double) -> Double {
        switch self {
        case .spark: 0.36
        case .breath: 0.3 + 0.7 * (0.5 + 0.5 * sin(ms / 520))
        case .dash: 0.16
        case .wave, .fill, .meter: 0.14
        case .dots: 0.3
        case .crabs: 0.5
        case .still: 0.75
        }
    }

    /// Whether anything is painted over the contour. If not, the contour alone tells the story.
    public var isDrawn: Bool { self != .breath && self != .still }

    /// The slow ones move by a point or two in this time, more frames would not be seen.
    public var framesPerSecond: Double {
        switch self {
        case .dash, .wave, .meter, .crabs: 30
        case .spark, .breath, .dots, .fill, .still: 60
        }
    }

    public func draw(into pen: inout Pen, ms: Double, colors: [RGBA], context: WorkContext) {
        switch self {
        case .spark: pen.spark(ms, colors, context)
        case .breath, .still: break
        case .dash: pen.dashes(ms, colors, context)
        case .wave: pen.lightWaves(ms, colors, context)
        case .dots: pen.dots(ms, colors, context)
        case .fill: pen.filling(ms, colors, context)
        case .meter: pen.meter(ms, colors, context)
        case .crabs: pen.walkingCrab(ms, colors, context)
        }
    }
}

extension Pen {
    /// A stretch of the contour with a little glow around it.
    mutating func glowBar(_ a: Double, _ to: Double, _ color: RGBA, _ alpha: Double, _ context: WorkContext) {
        let b = min(to, context.limit)
        if b <= a || b <= 0 { return }
        bar(a, b, y: 0, width: 7 * scale, color, alpha * 0.2 * context.glow)
        bar(a, b, y: 0, width: context.thickness + 0.4, color, alpha)
    }

    /// The light dies away towards its limit, but not when it runs off the screen.
    func fade(_ s: Double, _ context: WorkContext) -> Double {
        context.limit >= length - 1 ? 1 : max(0, 1 - pow(s / context.limit, 3))
    }

    mutating func spark(_ t: Double, _ colors: [RGBA], _ context: WorkContext) {
        let turn = context.limit + 260 * scale, step = 26 * scale
        let head = (t * 0.34 * pow(scale, 0.5)).mod(turn), alpha = fade(head, context)
        for j in 0..<8 {
            let from = max(0, head - Double(8 - j) * step), to = head - Double(7 - j) * step + 0.4
            glowBar(from, to, colors.cycled(0), pow(Double(j + 1) / 8, 1.6) * alpha, context)
        }
        if head < context.limit {
            bar(head - 9 * scale, head, y: 0, width: context.thickness + 0.8, Palette.white, alpha)
        }
    }

    mutating func dashes(_ t: Double, _ colors: [RGBA], _ context: WorkContext) {
        let step = 16 * scale
        var r = (t * 0.045).mod(step) - step
        while r < context.limit {
            glowBar(max(0, r), r + 7 * scale, colors.cycled(0), 0.95 * fade(r, context), context)
            r += step
        }
    }

    mutating func lightWaves(_ t: Double, _ colors: [RGBA], _ context: WorkContext) {
        let step = 7 * scale
        var r = 0.0
        while r < context.limit {
            let v = pow(max(0, sin(r / (46 * scale) - t / 420)), 2)
            if v > 0.04 { glowBar(r, r + step + 0.4, colors.cycled(0), v * fade(r, context), context) }
            r += step
        }
    }

    mutating func dots(_ t: Double, _ colors: [RGBA], _ context: WorkContext) {
        for j in 0..<4 {
            let head = (t * 0.3 * pow(scale, 0.5) - Double(j) * 20 * scale).mod(context.limit + 80 * scale)
            if head > 0 && head < context.limit {
                let color = j > 0 ? colors.cycled(0) : Palette.white
                dot(head, 0, Double(5 - j) * scale, color, (1 - Double(j) * 0.2) * fade(head, context))
            }
        }
    }

    mutating func filling(_ t: Double, _ colors: [RGBA], _ context: WorkContext) {
        let u = t.mod(2600) / 2600
        glowBar(0, easeOut(u / 0.62) * context.limit, colors.cycled(0), u < 0.62 ? 1 : 1 - (u - 0.62) / 0.38, context)
    }

    mutating func meter(_ t: Double, _ colors: [RGBA], _ context: WorkContext) {
        let end = context.progress * context.limit, step = 15 * scale
        var r = 0.0
        while r < end {
            let alpha = 0.75 + 0.25 * sin(r / 40 - t / 300)
            glowBar(r, min(end, r + step - 3 * scale), colors.cycled(0), alpha, context)
            r += step
        }
        if (t / 400).floorInt % 2 != 0 { glowBar(end, end + step - 3 * scale, colors.cycled(0), 0.9, context) }
    }

    mutating func walkingCrab(_ t: Double, _ colors: [RGBA], _ context: WorkContext) {
        let turn = context.limit - contour + 60 * scale
        crab(contour + (t * 0.07).mod(turn), 15 * scale, colors.cycled(0), step: (t / 120).floorInt)
    }
}
