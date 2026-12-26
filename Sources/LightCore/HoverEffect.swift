import Foundation
import IthildinKit

/// What the notch does while the pointer rests on it.
public enum HoverEffect: String, CaseIterable, Codable, Sendable {
    case grow, spring, glow, follow, ripple, glint, stars, magnet, meet, dashes, rainbow, silk

    /// How much the whole notch grows.
    public var magnification: Double { self == .grow || self == .spring ? 1.14 : 1 }

    public var isDrawn: Bool { ![.grow, .spring, .glow].contains(self) }

    /// The outline steps back where the effect draws along it.
    var dimsOutline: Bool { [.follow, .glint, .magnet, .meet, .rainbow, .silk].contains(self) }

    /// `pointer` goes from -1 at the left edge of the notch to 1 at the right. `end` is where the light along the edge of
    /// the screen has died away.
    public func draw(into pen: inout Pen, ms: Double, pointer: Double, seed: [Double], end: Double? = nil) {
        switch self {
        case .grow, .spring, .glow: break
        case .follow: pen.spotlight(pointer)
        case .ripple: pen.ripples(ms)
        case .glint: pen.glint(ms)
        case .stars: pen.stars(ms, seed)
        case .magnet: pen.magnet(ms, pointer)
        case .meet: pen.meeting(ms)
        case .dashes: pen.dashes(ms)
        case .rainbow: pen.rainbow(ms, end ?? pen.geometry.near)
        case .silk: pen.silk(ms, end ?? pen.geometry.near)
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

    /// All the colours of the app flow along the outline and on along the edge of the screen.
    mutating func rainbow(_ t: Double, _ near: Double) {
        let colors = [Palette.blue, Palette.teal, Palette.green, Palette.yellow, Palette.claude, Palette.red]
        // Whole pixels, so that nothing shows between two pieces.
        let step = max(12 * scale, (near / 18).rounded(.up) / 2), count = Int((near / step).rounded(.up))
        // The middle of the glow. It has to fit into the inner corner at the edge of the screen.
        let under = min(5.5 * scale, geometry.fillet)
        for i in -count..<count {
            let a = Double(i) * step, from = max(-near, a), to = min(near, a + step), s = abs(from + to) / 2
            let place = a / (62 * scale) - t / 420, part = place - place.rounded(.down)
            let color = colors.cycled(place.floorInt).mixed(with: colors.cycled(place.floorInt + 1), part)
            let alpha = s <= contour ? 1 : max(0, 1 - (s - contour) / (near - contour))
            band(from, to, y: under, width: 7 * scale, color, 0.25 * alpha)
            band(from, to, y: 1.3 * scale, width: 2.6 * scale, color, alpha)
        }
    }

    /// A piece of a coloured line. Its ends are cut square to the path, or gaps would show between the pieces in the
    /// round corners.
    private mutating func band(_ a: Double, _ b: Double, y: Double, width: Double, _ color: RGBA, _ alpha: Double) {
        let end = min(0.2, (b - a) / 3), inner = Array(stride(from: a + end, to: b - end, by: 2)) + [b - end]
        thread(([a] + inner + [b]).map { (s: $0, y: y) }, width: width, color, alpha)
    }

    /// Three thin threads wind round each other under the notch and along the edge of the screen.
    mutating func silk(_ t: Double, _ near: Double) {
        // Round the notch the light is even, so there it takes pieces only while it spreads.
        let around = spread == nil ? 2 : 12, along = near > contour ? 16 : 0
        func cut(_ from: Double, _ to: Double, _ count: Int) -> [(from: Double, to: Double)] {
            let step = (to - from) / Double(max(1, count))
            return (0..<count).map { (from: from + Double($0) * step, to: from + Double($0 + 1) * step) }
        }
        let cuts = cut(-near, -contour, along) + cut(-contour, contour, around) + cut(contour, near, along)
        for (index, color) in [Palette.white, Palette.teal, Palette.blue].enumerated() {
            let phase = Double(index) * 2.1, pace = 520 + Double(index) * 130
            func offset(_ s: Double) -> Double {
                let wave = sin(s / (30 * scale) - t / pace + phase) * sin(s / (71 * scale) + t / 1900 + phase)
                // The inner corner at the edge of the screen has no room for them.
                let room = 1 - 0.85 * exp(-pow((abs(s) - contour + 5) / (16 * scale), 2))
                return (2 + (6 + 5.5 * wave) * room) * scale
            }
            for cut in cuts {
                let middle = abs(cut.from + cut.to) / 2, bend = (middle <= contour ? 3.5 : 7) * scale
                let knots = max(3, Int(((cut.to - cut.from) / bend).rounded(.up)))
                let alpha = middle <= contour ? 1 : max(0, 1 - (middle - contour) / (near - contour))
                let line = (0...knots).map { cut.from + (cut.to - cut.from) * Double($0) / Double(knots) }.map { (s: $0, y: offset($0)) }
                thread(line, width: 1.3 * scale, color, alpha * (index == 0 ? 0.9 : 0.65))
            }
        }
    }
}
