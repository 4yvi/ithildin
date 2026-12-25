import Foundation
import IthildinKit

// The drawings of the bursts. `a` is the time since the start in milliseconds, `head` the place the light has
// reached. The numbers are those of the mock-up, the golden fixtures keep them.

extension Pen {
    mutating func singleLine(_ a: Double, _ colors: [RGBA]) {
        let k = scale, reached = easeOut(a / 900), fade = a < 900 ? 1 : 1 - (a - 900) / 900
        for (i, color) in colors.enumerated() {
            let head = max(0, reached * length - Double(i) * 46 * k)
            bar(0, head, y: Double(i) * 2 * k, width: 1.5 * k, color, fade)
            bar(0, head, y: 0, width: 9 * k, color, fade * 0.12)
        }
        if a < 880 { bar(reached * length - 24 * k, reached * length, y: 0, width: 2 * k, Palette.white, 1) }
    }

    mutating func pixels(_ a: Double, _ colors: [RGBA], _ seed: [Double]) {
        let sizes: [Double] = [2, 2, 3, 4]
        for i in 0..<80 {
            let t = a - seed[i] * 380, life = 700 + seed[i + 7] * 800
            if t < 0 || t > life { continue }
            let r = t * (0.35 + seed[i + 13] * 1.3) * length / 800 * (1 - t / life * 0.35)
            let alpha = (1 - t / life) * ((t / 90 + Double(i)).floorInt % 4 != 0 ? 1 : 0.35)
            dot(r, pow(seed[i + 31], 2) * 22 * scale, sizes[i % 4] * scale, colors.cycled(i), alpha)
        }
    }

    mutating func lamps(_ a: Double, _ colors: [RGBA]) {
        let k = scale, head = a * length / 1000
        var r = 0.0, n = 0
        while r < length {
            let d = (head - r) * 800 / length
            if d >= 0 && d <= 560 {
                let light = exp(-d / 150) + (abs(d - 250) < 30 ? 0.45 : 0)
                bar(r, r + 6 * k, y: 0, width: 3 * k, colors.cycled(n), light)
                if light > 0.4 { bar(r - 1, r + 8 * k, y: 0, width: 11 * k, colors.cycled(n), light * 0.14) }
            }
            r += 9 * k
            n += 1
        }
    }

    mutating func wave(_ a: Double, _ colors: [RGBA]) {
        let k = scale, head = a * length / 1100, tail = length * 0.55
        var r = max(0, head - tail)
        while r < min(head, length) {
            let envelope = sin(.pi * (head - r) / tail), swing = 6 * sin(r / (17 * k) - a / 90) * envelope
            let index = (r / (40 * k)).floorInt
            dot(r, (7 + swing) * k, 2 * k, colors.cycled(index), envelope)
            dot(r, (7 - swing) * k, 2 * k, colors.cycled(1 + index), envelope * 0.4)
            r += 4 * k
        }
    }

    mutating func pulse(_ a: Double, _ colors: [RGBA]) {
        let k = scale, head = a * length / 1150
        let beat: [Double] = [8, 8, 8, 6, 8, 8, 11, 0, 24, 3, 8, 8, 5, 5, 8, 8]
        func knots(_ start: Double) -> [(s: Double, y: Double)] {
            beat.enumerated().compactMap { i, y in
                let r = start - Double(i) * 5 * k
                return r >= 0 ? (r, y * k) : nil
            }
        }
        let first = knots(head)
        if first.count > 1 && head < length + 80 * k { poly(first, width: 2 * k, Palette.white, 0.95) }
        for j in 0..<6 {
            let from = head - 80 * k - length * 0.09 * Double(j + 1), to = head - 80 * k - length * 0.09 * Double(j)
            bar(from, to, y: 8 * k, width: 1.5 * k, colors.cycled(j), 1 - Double(j) / 6)
        }
        for j in 1..<4 {
            let next = knots(head - Double(j) * 130 * k)
            if next.count > 1 { poly(next, width: 1.5 * k, colors.cycled(j), 0.8 - Double(j) * 0.2) }
        }
    }

    mutating func drops(_ a: Double, _ colors: [RGBA], _ seed: [Double]) {
        let k = scale, head = a * length / 900
        bar(head - 60 * k, head, y: 0, width: 2 * k, Palette.white, head < length ? 0.9 : 0)
        for i in 0..<46 {
            let r = (Double(i) + seed[i]) * length / 46, t = a - r * 900 / length
            if t < 0 || t > 800 { continue }
            let y = pow(t / 800, 2) * 64 * k
            for j in 0..<4 {
                let alpha = (1 - t / 800) * (1 - Double(j) * 0.25)
                dot(r, max(0, y - Double(j) * 5 * k), 3 * k, colors.cycled(i), alpha)
            }
        }
    }

    mutating func equalizer(_ a: Double, _ colors: [RGBA]) {
        let k = scale, head = a * length / 950
        var r = 8 * k, n = 0
        while r < length {
            let d = (head - r) / length
            if d >= 0 && d <= 0.7 {
                let height = jsRound(24 * sin(.pi * d / 0.7) * abs(sin(Double(n) * 1.7 + a / 110))) + 2
                up(r, height * k, width: 5 * k, colors.cycled(n), 1 - d)
            }
            r += 8 * k
            n += 1
        }
    }

    mutating func snakes(_ a: Double, _ colors: [RGBA]) {
        let k = scale
        for q in 0..<3 {
            let head = (a - Double(q) * 230) * length / 1250
            if head < 0 { continue }
            for i in 0..<9 {
                let r = head - Double(i) * 8 * k, y: Double = (r / (24 * k)).floorInt % 2 != 0 ? 8 : 1
                let color = i > 0 ? colors.cycled(q + (colors.count > 1 ? i : 0)) : Palette.white
                dot(r, (y + Double(q) * 2) * k, 6 * k, color, 1 - Double(i) * 0.08)
            }
        }
    }

    mutating func lightning(_ a: Double, _ colors: [RGBA]) {
        let k = scale, head = min(1, a / 260) * length
        let flicker = (a / 70).floorInt % 3 != 0 ? 1 : 0.35
        let fade = a < 260 ? 1 : max(0, 1 - (a - 260) / 900) * flicker, shape = (a / 80).rounded(.down)
        for q in 0..<2 {
            var knots: [(s: Double, y: Double)] = []
            var r = 0.0, n = 0.0
            while r <= head {
                knots.append((r, (abs(sin(n * 12.9 + shape * 7.3 + Double(q) * 4)) * (q > 0 ? 22 : 12) + 1) * k))
                r += 15 * k
                n += 1
            }
            if knots.count > 1 {
                poly(knots, width: 6 * k, colors.cycled(q), fade * 0.18)
                poly(knots, width: (q > 0 ? 1 : 2) * k, q > 0 ? colors.cycled(q + 1) : Palette.white, fade)
            }
        }
    }

    mutating func echo(_ a: Double, _ colors: [RGBA]) {
        for q in 0..<5 {
            let t = (a - Double(q) * 190) / 1200
            if t < 0 || t > 1 { continue }
            let end = contour + (length - contour) * easeOut(t * 1.3)
            bar(0, end, y: t * 46 * scale, width: 2 * scale, colors.cycled(q), (1 - t) * 0.95)
        }
    }

    mutating func crabs(_ a: Double, _ colors: [RGBA]) {
        let k = scale, head = a * length / 2000
        bar(0, min(length, a * length / 900), y: 0, width: 1.5 * k, colors.cycled(0), max(0, 1 - a / 1800))
        for q in 0..<4 {
            crab(contour + head - Double(q) * 44 * k, 17 * k, colors.cycled(q), step: (a / 110).floorInt)
        }
    }

    mutating func salute(_ a: Double, _ colors: [RGBA], _ seed: [Double]) {
        let k = scale, head = a * length / 700
        bar(head - 90 * k, head, y: 0, width: 1.5 * k, Palette.white, head < length + 90 * k ? 0.8 : 0)
        for i in 0..<6 {
            let r = contour + (length - contour) * (Double(i) + 0.35 + seed[i] * 0.4) / 6, t = a - r * 700 / length
            if t < 0 || t > 1100 { continue }
            let u = t / 1100, y = (12 + seed[i + 9] * 20) * k, radius = (6 + 24 * easeOut(u)) * k
            for j in 0..<12 {
                let angle = Double(j) * .pi / 6
                dot(
                    r + cos(angle) * radius, y + sin(angle) * radius + u * u * 12 * k, (u < 0.5 ? 3 : 2) * k,
                    colors.cycled(i + j % 2), 1 - u
                )
            }
        }
    }

    mutating func morse(_ a: Double, _ colors: [RGBA]) {
        let k = scale, signs: [Double] = [1, 1, 1, 3, 3, 3, 1, 1, 1, 3, 1, 3]
        var r = a * length / 1300
        for (i, sign) in signs.enumerated() {
            let width = sign * 11 * k
            bar(r - width, r, y: 0, width: 3 * k, colors.cycled(i / 3), 1 - Double(i) * 0.05)
            bar(r - width - 2, r + 2, y: 0, width: 10 * k, colors.cycled(i / 3), 0.13)
            r -= width + 10 * k
        }
    }

    mutating func checkers(_ a: Double, _ colors: [RGBA], _ seed: [Double]) {
        let size = 8 * scale
        var r = 0.0, n = 0
        while r < length {
            for y in 0..<3 where (n + y) % 2 == 0 {
                let t = a - r * 800 / length - Double(y) * 70, life = 380 + seed[(n * 3 + y) % 110] * 650
                if t < 0 || t > life { continue }
                dot(r, Double(y) * size, size - 1, colors.cycled((n + y) >> 1), (1 - t / life) * (1 - Double(y) * 0.22))
            }
            r += size
            n += 1
        }
    }

    mutating func comets(_ a: Double, _ colors: [RGBA]) {
        let k = scale
        for q in 0..<5 {
            let t = a - Double(q) * 210
            if t < 0 { continue }
            let head = t * length / (900 + Double(q) * 90)
            for j in 0..<16 {
                let r = head - Double(j) * 7 * k
                if r < 0 { continue }
                let y = sin(min(1, r / length) * .pi) * (8 + Double(q) * 9) * k
                let alpha = (1 - Double(j) / 16) * (1 - r / length * 0.4)
                dot(r, y, (j < 3 ? 3 : 2) * k, j > 0 ? colors.cycled(q) : Palette.white, alpha)
            }
        }
    }

    mutating func tide(_ a: Double, _ colors: [RGBA]) {
        let k = scale
        for q in 0..<2 {
            let head = (a - Double(q) * 420) * length / 1100
            var r = 0.0, n = 0
            while r < length {
                let d = (r - head) / (90 * k)
                if d <= 0.4 && d >= -3 {
                    let height = (d > 0 ? 1 - d / 0.4 : exp(d * 0.9)) * (q > 0 ? 20 : 34)
                    up(r, height * k, width: 2 * k, colors.cycled(q + n / 8), 0.25 + height / 40)
                }
                r += 6 * k
                n += 1
            }
        }
    }
}
