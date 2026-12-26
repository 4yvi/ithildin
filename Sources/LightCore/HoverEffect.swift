import Foundation
import IthildinKit

/// What the notch does while the pointer rests on it.
public enum HoverEffect: String, CaseIterable, Codable, Sendable {
    case grow, spring, glow, follow, ripple, glint, stars, magnet, meet, dashes, rainbow, crabs

    /// How much the whole notch grows.
    public var magnification: Double { self == .grow || self == .spring ? 1.14 : 1 }

    public var isDrawn: Bool { ![.grow, .spring, .glow].contains(self) }

    /// The outline steps back where the effect draws along it.
    var dimsOutline: Bool { [.follow, .glint, .magnet, .meet, .rainbow].contains(self) }

    /// `pointer` goes from -1 at the left edge of the notch to 1 at the right.
    public func draw(into pen: inout Pen, ms: Double, pointer: Double, seed: [Double]) {
        switch self {
        case .grow, .spring, .glow: break
        case .follow: pen.spotlight(pointer)
        case .ripple: pen.ripples(ms)
        case .glint: pen.glint(ms)
        case .stars: pen.stars(ms, seed)
        case .magnet: pen.magnet(ms, pointer)
        case .meet: pen.meeting(ms)
        case .dashes: pen.dashes(ms)
        case .rainbow: pen.rainbow(ms)
        case .crabs: pen.crabs(ms)
        }
    }
}

extension Pen {
    mutating func spotlight(_ pointer: Double) {
        let center = pointer * contour
        for j in 1...7 {
            let reach = Double(j) * 11 * scale, isCore = j < 3
            one(
                max(-contour, center - reach), min(contour, center + reach), y: 0, width: (isCore ? 2.4 : 5) * scale,
                isCore ? Palette.white : Palette.ice, isCore ? 0.8 : 0.16
            )
        }
    }

    mutating func ripples(_ t: Double) {
        for q in 0..<3 {
            let u = (t / 1500 + Double(q) / 3).mod(1)
            bar(0, contour, y: u * 24 * scale, width: 1.4 * scale, Palette.white, pow(1 - u, 1.5) * 0.8)
        }
    }

    mutating func glint(_ t: Double) {
        let turn = 2 * contour + 260 * scale, center = (t * 0.42 * scale).mod(turn) - contour - 60 * scale
        for j in 0..<6 {
            let a = max(-contour, center - Double(6 - j) * 13 * scale), b = min(contour, center - Double(5 - j) * 13 * scale)
            if b > a { one(a, b, y: 0, width: (j > 3 ? 2.6 : 1.8) * scale, Palette.white, pow(Double(j + 1) / 6, 1.5)) }
        }
    }

    mutating func stars(_ t: Double, _ seed: [Double]) {
        for i in 0..<26 {
            let u = (t / (900 + seed[i + 40] * 900) + seed[i]).mod(1)
            // Every star is born in a new place.
            let r = (seed[i + 70] + (t / 1400 + seed[i]).rounded(.down) * 0.37).mod(1) * contour
            let twinkle = 0.4 + 0.6 * Double((t / 110 + Double(i)).floorInt % 2)
            dot(
                r, (2 + u * 20) * scale, (i % 3 != 0 ? 2 : 3) * scale, i % 4 != 0 ? Palette.white : Palette.ice,
                sin(u * .pi) * twinkle
            )
        }
    }

    /// Needles stand up around the pointer, the closer the taller.
    mutating func magnet(_ t: Double, _ pointer: Double) {
        let center = pointer * contour, step = 5 * scale
        let count = Int(contour / step)
        for i in -count...count {
            let s = Double(i) * step, near = exp(-pow((s - center) / (30 * scale), 2))
            let height = (1.5 + 15 * near * (0.85 + 0.15 * sin(t / 130 + Double(i)))) * scale
            needle(s, y: 2 * scale, height, width: 1.6 * scale, near > 0.5 ? Palette.white : Palette.ice, 0.2 + 0.75 * near)
        }
    }

    /// Two lights run down both sides, meet in the middle and send a wave back.
    mutating func meeting(_ t: Double) {
        let u = (t / 1700).mod(1), run = min(1, u / 0.62)
        let head = contour * (1 - run * run)
        if u < 0.62 {
            for j in 0..<7 {
                let a = head + Double(j) * 8 * scale
                bar(a, min(contour, a + 8 * scale), y: 0, width: (j < 2 ? 3 : 2) * scale, Palette.white, pow(1 - Double(j) / 7, 1.5))
            }
        } else {
            let v = (u - 0.62) / 0.38
            bar(0, contour * easeOut(v), y: v * 16 * scale, width: 2 * scale, Palette.white, pow(1 - v, 1.4))
            bar(0, contour * 0.35 * (1 - v), y: 0, width: 3 * scale, Palette.ice, 1 - v)
        }
    }

    /// Two dashed lines go round in opposite directions.
    mutating func dashes(_ t: Double) {
        for (row, color, alpha) in [(0.0, Palette.white, 0.9), (1, Palette.ice, 0.4)] {
            let step = 15 * scale, shift = (t * 0.028 * scale).mod(step)
            var s = -contour - step + (row == 0 ? shift : step - shift)
            while s < contour {
                let a = max(-contour, s), b = min(contour, s + 8 * scale)
                if b > a { one(a, b, y: (4 + row * 6) * scale, width: 1.8 * scale, color, alpha) }
                s += step
            }
        }
    }

    /// All the colours of the app flow along the outline.
    mutating func rainbow(_ t: Double) {
        let colors = [Palette.blue, Palette.teal, Palette.green, Palette.yellow, Palette.claude, Palette.red], count = 24
        for i in 0..<count {
            let a = -contour + 2 * contour * Double(i) / Double(count), b = a + 2 * contour / Double(count)
            let place = Double(i) / Double(count) * 6 + t / 420, index = place.floorInt, part = place - place.rounded(.down)
            let from = colors.cycled(-index), to = colors.cycled(-index - 1)
            let color = RGBA(
                r: from.r + (to.r - from.r) * part, g: from.g + (to.g - from.g) * part, b: from.b + (to.b - from.b) * part
            )
            one(a, b, y: 2 * scale, width: 7 * scale, color, 0.25)
            one(a, b, y: 0, width: 2.6 * scale, color, 1)
        }
    }

    /// A crab on each side takes a few steps away and comes back.
    mutating func crabs(_ t: Double) {
        let size = 13 * scale, way = 0.5 - 0.5 * cos(t / 900)
        crab(contour + 14 * scale + way * 30 * scale, size, Palette.claude, step: (t / 130).floorInt)
    }
}
