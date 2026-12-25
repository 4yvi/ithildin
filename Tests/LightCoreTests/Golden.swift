import Foundation
import IthildinKit
import Testing
@testable import LightCore

/// Fixtures written from the mock-up by Tools/golden/export.sh.
enum Golden {
    static func json(_ name: String) throws -> Any {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../Fixtures/light/\(name).json").standardizedFileURL
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url))
    }

    struct Case {
        var effect: String
        var geometry: NotchGeometry
        var scale, ms: Double
        var reach: Int
        var list: [[Any]]
        var seed: [Double]
        var name: String { "\(effect) \(geometry.width)x\(geometry.height) at \(ms)" }
    }

    static let colors = [Palette.claude, Palette.white, Palette.blue]

    static func geometry(_ shape: [Double]) -> NotchGeometry {
        NotchGeometry(screenWidth: shape[0], width: shape[1], height: shape[2], radius: shape[3], fillet: shape[4])
    }

    static func cases(_ file: String) throws -> [Case] {
        let root = try #require(try json(file) as? [String: Any])
        let shapes = try #require(root["shapes"] as? [[Double]]), seed = try #require(root["seed"] as? [Double])
        return try #require(root["cases"] as? [[String: Any]]).map { item in
            let shape = shapes[try #require(item["shape"] as? Int)]
            return Case(
                effect: try #require(item["effect"] as? String), geometry: geometry(shape), scale: shape[5],
                ms: try #require(item["ms"] as? Double), reach: item["reach"] as? Int ?? 0,
                list: try #require(item["list"] as? [[Any]]), seed: seed
            )
        }
    }

    /// The first difference larger than a thousandth, nil when there is none.
    static func difference(_ list: [Primitive], _ golden: [[Any]]) -> String? {
        if list.count != golden.count { return "\(list.count) primitives instead of \(golden.count)" }
        for (index, (ours, theirs)) in zip(list, golden).enumerated() {
            let (kind, color, numbers) = summary(ours)
            guard let theirKind = theirs[0] as? String, kind == theirKind else { return "#\(index): another kind" }
            var expected: [Double] = []
            var expectedColor = ""
            for value in theirs.dropFirst() {
                if let number = value as? Double { expected.append(number) }
                if let text = value as? String { expectedColor = text }
                if let lines = value as? [[Double]] { expected += lines.flatMap { $0 } }
            }
            if RGBA(hexString: expectedColor) != color { return "#\(index): colour \(expectedColor)" }
            if numbers.count != expected.count { return "#\(index): \(numbers.count) numbers instead of \(expected.count)" }
            for (a, b) in zip(numbers, expected) where abs(a - b) > 1e-3 { return "#\(index): \(a) instead of \(b)" }
        }
        return nil
    }

    private static func summary(_ primitive: Primitive) -> (String, RGBA, [Double]) {
        switch primitive {
        case .stroke(let lines, let width, let color, let alpha):
            return ("s", color, [width, alpha] + lines.flatMap { line in
                let xs = stride(from: 0, to: line.count, by: 2).map { line[$0] }, ys = stride(from: 1, to: line.count, by: 2).map { line[$0] }
                return [Double(xs.count), xs[0], ys[0], xs[xs.count - 1], ys[ys.count - 1], xs.reduce(0, +), ys.reduce(0, +)]
            })
        case .rect(let x, let y, let w, let h, let color, let alpha):
            return ("r", color, [x, y, w, h, alpha])
        case .shade, .island:
            return ("?", Palette.black, [])
        }
    }
}
