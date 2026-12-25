import Foundation
import IthildinKit

/// What the notch does while the pointer rests on it.
public enum HoverEffect: String, CaseIterable, Codable, Sendable {
    case grow, spring, glow, follow, ripple, glint, stars

    /// How much the whole notch grows.
    public var magnification: Double { self == .grow || self == .spring ? 1.14 : 1 }

    public var isDrawn: Bool { [.follow, .ripple, .glint, .stars].contains(self) }

    /// `pointer` goes from -1 at the left edge of the notch to 1 at the right.
    public func draw(into pen: inout Pen, ms: Double, pointer: Double, seed: [Double]) {
        switch self {
        case .grow, .spring, .glow: break
        case .follow: pen.spotlight(pointer)
        case .ripple: pen.ripples(ms)
        case .glint: pen.glint(ms)
        case .stars: pen.stars(ms, seed)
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
}
