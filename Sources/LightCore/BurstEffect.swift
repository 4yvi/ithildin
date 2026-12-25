import Foundation
import IthildinKit

/// The flash of light when something has happened.
public enum BurstEffect: String, CaseIterable, Codable, Sendable {
    case rays, line, px, led, wave, pulse, drops, eq, snake, bolt, echo, crabs
    case aurora, salute, morse, check, comet, tide

    public var durationMs: Double {
        switch self {
        case .bolt: 1300
        case .px, .led: 1700
        case .line: 1800
        case .rays, .wave, .eq, .check: 1900
        case .pulse, .echo, .tide: 2000
        case .drops, .snake, .comet: 2100
        case .morse: 2200
        case .salute: 2300
        case .crabs, .aurora: 2600
        }
    }

    /// The moment to paint. After the strike the lightning only flickers, in steps of 70 ms and more, and its long zigzags
    /// are dear: thirty pictures a second are enough for it.
    func visibleMs(_ ms: Double) -> Double {
        if self != .bolt || ms < 260 { return ms }
        let step = 1000 / 30.0
        return max(260, (ms / step).rounded(.down) * step)
    }

    /// Paints the moment `ms` after the start. `seed` is a row of 120 numbers from 0 to 1.
    public func draw(into pen: inout Pen, ms: Double, colors: [RGBA], seed: [Double]) {
        switch self {
        case .rays: pen.rays(ms, colors, seed)
        case .line: pen.singleLine(ms, colors)
        case .px: pen.pixels(ms, colors, seed)
        case .led: pen.lamps(ms, colors)
        case .wave: pen.wave(ms, colors)
        case .pulse: pen.pulse(ms, colors)
        case .drops: pen.drops(ms, colors, seed)
        case .eq: pen.equalizer(ms, colors)
        case .snake: pen.snakes(ms, colors)
        case .bolt: pen.lightning(ms, colors)
        case .echo: pen.echo(ms, colors)
        case .crabs: pen.crabs(ms, colors)
        case .aurora: pen.aurora(ms, colors)
        case .salute: pen.salute(ms, colors, seed)
        case .morse: pen.morse(ms, colors)
        case .check: pen.checkers(ms, colors, seed)
        case .comet: pen.comets(ms, colors)
        case .tide: pen.tide(ms, colors)
        }
    }
}

extension Pen {
    mutating func rays(_ a: Double, _ colors: [RGBA], _ seed: [Double]) {
        let k = scale, offsets: [Double] = [0, 0, 0, 2, 2, 4, 4, 6, 8, 10, 13, 5, 3, 1]
        for i in 0..<14 {
            let t = a - Double(i) * 22 - seed[i] * 150
            if t < 0 { continue }
            let head = t * (0.75 + seed[i + 20] * 0.8) * length / 900 * (1 + t / 1500)
            let tail = max(0, head - (90 + seed[i + 40] * 240) * length / 800)
            let y = offsets[i] * k, end = min(head, length)
            let alpha = (1 - min(1, head / length) * 0.5) * (1 - y / (20 * k))
            for j in 0..<5 {
                let from = tail + (end - tail) * Double(j) / 5, to = tail + (end - tail) * Double(j + 1) / 5
                bar(from, to, y: y, width: (i < 3 ? 2 : 1) * k, colors.cycled(i), alpha * pow(Double(j + 1) / 5, 1.5))
            }
            if head < length { dot(head, y, 2 * k, Palette.white, alpha) }
        }
    }

    mutating func aurora(_ a: Double, _ colors: [RGBA]) {
        let k = scale, envelope = min(1, a / 500) * min(1, (2600 - a) / 900), head = a * length / 900
        var r = 0.0
        while r < min(head, length) {
            let height = (26 + 14 * sin(r / (52 * k) - a / 330) + 9 * sin(r / (19 * k) + a / 210)) * k
            let color = colors.cycled((r / (70 * k) + a / 900).floorInt)
            for j in 1..<4 { up(r, height * Double(j) / 3, width: 9.4 * k, color, 0.17 * envelope) }
            r += 9 * k
        }
        bar(0, head, y: 0, width: 1.5 * k, colors.cycled(0), envelope * 0.9)
    }
}
