import Foundation
import IthildinKit

/// Turns distances along the light's path into primitives, on both sides of the notch at once.
public struct Pen {
    public let geometry: NotchGeometry
    /// Effects multiply their sizes by it: 1 on the screen, less in the small previews.
    public let scale: Double
    public private(set) var list: [Primitive] = []
    /// While the light spreads from the middle of the notch. Nil: it is everywhere.
    var spread: Spread?

    public var length: Double { geometry.length }
    public var contour: Double { geometry.contour }
    private var middle: Double { geometry.screenWidth / 2 }

    public init(_ geometry: NotchGeometry, scale: Double = 1) {
        self.geometry = geometry
        self.scale = scale
    }

    /// Light that has come as far as `front`. Its tip is soft.
    struct Spread {
        var front, tip, alpha: Double

        /// `part` of the way to `end`. Nil when it is there.
        init?(_ part: Double, end: Double, tip: Double = 90) {
            if part >= 1 { return nil }
            (self.tip, front) = (tip, part * (end + tip))
            alpha = min(1, part * 1.6)
        }

        func share(at s: Double) -> Double { alpha * max(0, min(1, (front - abs(s)) / tip)) }

        /// The stretch from `a` to `b`, both on one side, in pieces of an even light.
        func pieces(_ a: Double, _ b: Double) -> [(a: Double, b: Double, share: Double)] {
            let solid = max(a, front - tip), end = min(b, front)
            if b <= solid { return [(a, b, alpha)] }
            var pieces = solid > a ? [(a: a, b: solid, share: alpha)] : []
            let count = max(1, Int(((end - solid) / tip * 8).rounded(.up))), step = (end - solid) / Double(count)
            if step <= 0 { return pieces }
            for index in 0..<count {
                let from = solid + Double(index) * step
                pieces.append((from, from + step, share(at: from + step / 2)))
            }
            return pieces
        }
    }

    private func share(at s: Double) -> Double { spread?.share(at: s) ?? 1 }

    /// The path from `a` to `b` on one side, bent every 3 points while it goes round the notch.
    private func line(_ a: Double, _ b: Double, _ y: Double, _ side: Double) -> [Double] {
        var points: [Double] = []
        func add(_ s: Double) {
            let p = geometry.point(at: s, offset: y)
            points.append(middle + side * p.x)
            points.append(p.y)
        }
        add(a)
        if a < contour {
            var s = a + 3
            while s < min(b, contour) {
                add(s)
                s += 3
            }
            if b > contour { add(contour) }
        }
        add(b)
        return points
    }

    /// A stretch of the path on both sides, `width` thick, outwards from the offset `y`.
    public mutating func bar(_ from: Double, _ to: Double, y: Double, width: Double, _ color: RGBA, _ alpha: Double) {
        let a = max(0, from), b = min(length, to)
        if b <= a || alpha <= 0 { return }
        for piece in spread?.pieces(a, b) ?? [(a, b, 1)] {
            let points = [line(piece.a, piece.b, y + width / 2, 1), line(piece.a, piece.b, y + width / 2, -1)]
            list.append(.stroke(points: points, width: width, color: color, alpha: min(1, alpha) * piece.share))
        }
    }

    /// A stretch on one side or across the middle: negative distances lie on the left.
    public mutating func one(_ a: Double, _ b: Double, y: Double, width: Double, _ color: RGBA, _ alpha: Double) {
        let offset = y + width / 2
        var points: [[Double]] = []
        if let spread {
            for (side, from, to) in [(-1.0, max(0, -b), -a), (1, max(0, a), b)] where to > from {
                for piece in spread.pieces(from, min(length, to)) {
                    let points = [line(piece.a, piece.b, offset, side)]
                    list.append(.stroke(points: points, width: width, color: color, alpha: min(1, alpha) * piece.share))
                }
            }
            return
        }
        if a < 0 && b > 0 {
            points = [line(0, min(-a, length), offset, -1), line(0, min(b, length), offset, 1)]
        } else {
            let low = min(abs(a), abs(b)), high = min(length, max(abs(a), abs(b)))
            if high > low { points = [line(low, high, offset, a < 0 ? -1 : 1)] }
        }
        list.append(.stroke(points: points, width: width, color: color, alpha: min(1, alpha)))
    }

    /// A square on both sides, on whole points.
    public mutating func dot(_ s: Double, _ y: Double, _ size: Double, _ color: RGBA, _ alpha: Double) {
        let alpha = min(1, alpha) * share(at: s)
        if s < 0 || s > length || alpha <= 0 { return }
        let p = geometry.point(at: s, offset: y + size / 2), top = jsRound(p.y - size / 2)
        list.append(.rect(x: jsRound(middle + p.x - size / 2), y: top, w: size, h: size, color: color, alpha: alpha))
        list.append(.rect(x: jsRound(middle - p.x - size / 2), y: top, w: size, h: size, color: color, alpha: alpha))
    }

    /// A straight tooth from the path outwards, `y` long.
    public mutating func up(_ s: Double, _ y: Double, width: Double, _ color: RGBA, _ alpha: Double) {
        if s < 0 || s > length || y <= 0 { return }
        let p = geometry.point(at: s, offset: 0), q = geometry.point(at: s, offset: y)
        let points = [1.0, -1.0].map { [middle + $0 * p.x, p.y, middle + $0 * q.x, q.y] }
        list.append(.stroke(points: points, width: width, color: color, alpha: min(1, alpha)))
    }

    /// A straight tooth on one side, from the offset `y` outwards: negative distances lie on the left.
    mutating func needle(_ s: Double, y: Double, _ height: Double, width: Double, _ color: RGBA, _ alpha: Double) {
        let alpha = min(1, alpha) * share(at: s)
        if abs(s) > length || height <= 0 || alpha <= 0 { return }
        let p = geometry.point(at: abs(s), offset: y), q = geometry.point(at: abs(s), offset: y + height), side = s < 0 ? -1.0 : 1
        let points = [[middle + side * p.x, p.y, middle + side * q.x, q.y]]
        list.append(.stroke(points: points, width: width, color: color, alpha: alpha))
    }

    /// A line through (distance, offset) pairs on both sides of the middle: negative distances lie on the left.
    mutating func thread(_ knots: [(s: Double, y: Double)], width: Double, _ color: RGBA, _ alpha: Double) {
        let alpha = min(1, alpha) * share(at: knots[knots.count / 2].s)
        if alpha <= 0 { return }
        let points = knots.flatMap { knot in
            let p = geometry.point(at: min(length, abs(knot.s)), offset: knot.y)
            return [middle + (knot.s < 0 ? -1 : 1) * p.x, p.y]
        }
        list.append(.stroke(points: [points], width: width, color: color, alpha: alpha))
    }

    /// A broken line through (distance, offset) pairs.
    public mutating func poly(_ knots: [(s: Double, y: Double)], width: Double, _ color: RGBA, _ alpha: Double) {
        let points = [1.0, -1.0].map { side in
            knots.flatMap { knot in
                let p = geometry.point(at: min(knot.s, length), offset: knot.y)
                return [middle + side * p.x, p.y]
            }
        }
        list.append(.stroke(points: points, width: width, color: color, alpha: min(1, alpha)))
    }

    /// A little crab walking along the edge of the screen.
    public mutating func crab(_ s: Double, _ size: Double, _ color: RGBA, step: Int) {
        let alpha = share(at: s)
        if s < contour || s > length || alpha <= 0 { return }
        let u = size / 52, p = geometry.point(at: s, offset: 2 * scale)
        for side in [1.0, -1.0] {
            let x = middle + side * p.x - 33 * u
            func part(_ a: Double, _ b: Double, _ w: Double, _ h: Double, _ color: RGBA) {
                list.append(.rect(x: x + a * u, y: p.y + b * u, w: w * u, h: h * u, color: color, alpha: alpha))
            }
            part(6, 0, 54, 39, color)
            part(0, 13, 6, 13, color)
            part(60, 13, 6, 13, color)
            for (index, leg) in [6.0, 18, 42, 54].enumerated() {
                part(leg, 39, 6, (index + step) % 2 != 0 ? 16 : 9, color)
            }
            part(12, 13, 6, 7, Palette.black)
            part(48, 13, 6, 7, Palette.black)
        }
    }
}

/// Halves go up, also below zero, as in the mock-up.
func jsRound(_ value: Double) -> Double { (value + 0.5).rounded(.down) }

/// Fast at first, then slower.
func easeOut(_ u: Double) -> Double { 1 - pow(1 - min(1, u), 2.4) }

extension Double {
    /// The remainder with the sign of the left side.
    func mod(_ other: Double) -> Double { truncatingRemainder(dividingBy: other) }
    var floorInt: Int { Int(rounded(.down)) }
}

extension [RGBA] {
    /// Colours repeat when an effect needs more of them.
    func cycled(_ index: Int) -> RGBA { isEmpty ? Palette.white : self[((index % count) + count) % count] }
}
