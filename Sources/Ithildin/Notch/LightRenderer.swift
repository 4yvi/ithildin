import CoreGraphics
import IthildinKit
import LightCore

extension NotchGeometry {
    /// The black shape, with small ears where it meets the edge of the screen.
    var path: CGPath {
        let path = CGMutablePath(), middle = screenWidth / 2, half = width / 2, f = fillet, r = radius
        path.move(to: CGPoint(x: middle - half - f, y: 0))
        path.addArc(center: CGPoint(x: middle - half - f, y: f), radius: f, startAngle: -.pi / 2, endAngle: 0, clockwise: false)
        path.addLine(to: CGPoint(x: middle - half, y: height - r))
        path.addArc(center: CGPoint(x: middle - half + r, y: height - r), radius: r, startAngle: .pi, endAngle: .pi / 2, clockwise: true)
        path.addLine(to: CGPoint(x: middle + half - r, y: height))
        path.addArc(center: CGPoint(x: middle + half - r, y: height - r), radius: r, startAngle: .pi / 2, endAngle: 0, clockwise: true)
        path.addLine(to: CGPoint(x: middle + half, y: f))
        path.addArc(center: CGPoint(x: middle + half + f, y: f), radius: f, startAngle: .pi, endAngle: .pi * 1.5, clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// Paints primitives in points, with the y axis down: level shapes straight into the memory, the rest with Core
/// Graphics over the same memory.
enum LightRenderer {
    enum IslandStyle {
        case fill
        /// The shape is a layer of its own underneath, only the glow has to be taken out of it.
        case cutOut
    }

    static func draw(
        _ primitive: Primitive, in context: CGContext, canvas: PixelCanvas, screenWidth: Double, island: IslandStyle = .fill
    ) {
        switch primitive {
        case .stroke(let lines, let width, let color, let alpha):
            context.beginPath()
            for line in lines where line.count >= 4 {
                // In a wide stroke the seam between a rectangle and a bend would show.
                let isThin = width <= 9
                add(line, to: context) { from, to in
                    guard isThin || line.count == 4 else { return false }
                    fill(from, to, width: width, color, alpha: alpha, in: canvas)
                    return true
                }
            }
            if context.isPathEmpty { return }
            context.setLineWidth(width)
            context.setStrokeColor(red: color.r, green: color.g, blue: color.b, alpha: color.a * alpha)
            context.strokePath()
        case .rect(let x, let y, let w, let h, let color, let alpha):
            canvas.fill(CGRect(x: x, y: y, width: w, height: h), color, alpha: alpha)
        case .shade(let height, let topAlpha, let alpha):
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            let colors = [CGColor(srgbRed: 0, green: 0, blue: 0, alpha: topAlpha * alpha), CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0)]
            guard let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) else { return }
            context.saveGState()
            context.clip(to: CGRect(x: 0, y: 0, width: screenWidth, height: height))
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: height), options: [])
            context.restoreGState()
        case .island(let geometry):
            context.saveGState()
            if island == .cutOut { context.setBlendMode(.clear) }
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            context.addPath(geometry.path)
            context.fillPath()
            context.restoreGState()
        }
    }

    /// Level and upright lines are rectangles, which are far cheaper than strokes.
    private static func fill(_ a: CGPoint, _ b: CGPoint, width: Double, _ color: RGBA, alpha: Double, in canvas: PixelCanvas) {
        let isLevel = a.y == b.y
        let rect = CGRect(
            x: min(a.x, b.x) - (isLevel ? 0 : width / 2), y: min(a.y, b.y) - (isLevel ? width / 2 : 0),
            width: isLevel ? abs(b.x - a.x) : width, height: isLevel ? width : abs(b.y - a.y)
        )
        canvas.fill(rect, color, alpha: alpha)
    }

    /// Adds a line to the path. Every straight stretch is offered to `fill` as a whole first.
    private static func add(_ line: [Double], to context: CGContext, fill: (CGPoint, CGPoint) -> Bool) {
        let count = line.count / 2
        func point(_ index: Int) -> CGPoint { CGPoint(x: line[index * 2], y: line[index * 2 + 1]) }
        var index = 0, isDrawing = false
        while index < count - 1 {
            let from = point(index)
            var end = index + 1
            let next = point(end)
            if next.x == from.x { while end + 1 < count, line[(end + 1) * 2] == from.x { end += 1 } }
            if next.y == from.y { while end + 1 < count, line[(end + 1) * 2 + 1] == from.y { end += 1 } }
            let to = point(end)
            if (from.x == to.x || from.y == to.y) && (count == 2 || hypot(to.x - from.x, to.y - from.y) > 6) && fill(from, to) {
                isDrawing = false
            } else {
                if !isDrawing { context.move(to: from) }
                context.addLine(to: to)
                isDrawing = true
            }
            index = end
        }
    }

    /// Reports the parts of the picture a primitive can touch: every line of a stroke has its own, as the two
    /// sides of the notch lie far from each other.
    static func touched(by primitive: Primitive, screenWidth: Double, _ report: (CGRect) -> Void) {
        switch primitive {
        case .stroke(let lines, let width, _, _):
            for line in lines where line.count >= 4 {
                var index = 0
                while index + 3 < line.count {
                    let x = line[index], y = line[index + 1]
                    var end = index + 2
                    // A straight stretch goes as a whole.
                    while end + 3 < line.count, line[end] == x && line[end + 2] == x || line[end + 1] == y && line[end + 3] == y { end += 2 }
                    let dx = abs(line[end] - x), dy = abs(line[end + 1] - y)
                    // Sharp bends stick out up to the miter limit. Those of the notch are made of tiny steps and do not.
                    let isGentle = line.count == 4 || dx == 0 || dy == 0 || dx + dy < 8
                    let pad = (isGentle ? width * 0.6 : width * 5) + 1
                    report(CGRect(
                        x: min(x, line[end]) - pad, y: min(y, line[end + 1]) - pad, width: dx + 2 * pad, height: dy + 2 * pad
                    ))
                    index = end
                }
            }
        case .rect(let x, let y, let w, let h, _, _):
            report(CGRect(x: x - 1, y: y - 1, width: w + 2, height: h + 2))
        case .shade(let height, _, _):
            report(CGRect(x: 0, y: 0, width: screenWidth, height: height))
        case .island(let geometry):
            let half = geometry.width / 2 + geometry.fillet + 1
            report(CGRect(x: screenWidth / 2 - half, y: 0, width: half * 2, height: geometry.height + 1))
        }
    }
}
