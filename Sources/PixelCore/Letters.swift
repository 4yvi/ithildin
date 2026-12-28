import Foundation

/// The two letters of a country in pixels, for the right of the notch. Taken from the font Handjet, which draws them with
/// equal squares on a grid.
public enum Letters {
    /// In points, as the font would be set.
    static let fontSize = 19.0
    /// One unit is half a step of the grid.
    private static let unitsInFontSize = 34.0
    private static let side = 3.2, lead = 0.6, capHeight = 23.2
    /// The side of the box a code is drawn in, from its left edge. Two of the widest letters have room.
    public static let boxSize = 24.0

    private struct Letter: Sendable {
        var width: Int
        var squares: [(column: Int, row: Int)]
    }

    private static let all: [Character: Letter] = LetterData.text.split(separator: "\n").reduce(into: [:]) { all, line in
        let parts = line.split(separator: " ")
        guard parts.count == 3, let name = parts[0].first, let width = Int(parts[1]) else { return }
        let squares = parts[2].split(separator: ",").enumerated().flatMap { row, text in
            let mask = Int(text, radix: 16) ?? 0
            return (0..<Int.bitWidth).filter { mask >> $0 & 1 == 1 }.map { (column: $0, row: row) }
        }
        all[name] = Letter(width: width, squares: squares)
    }

    private static func letters(_ code: String) -> [Letter]? {
        let letters = code.compactMap { all[$0] }
        return code.count == 2 && letters.count == 2 ? letters : nil
    }

    /// In points. Nil for anything but two letters from A to Z.
    public static func width(_ code: String) -> Double? {
        letters(code).map { Double($0.reduce(0) { $0 + $1.width }) * fontSize / unitsInFontSize }
    }

    /// The capitals stand in the middle of the box. A square covers a whole number of pixels, so that all strokes are of one
    /// width.
    public static func frame(_ code: String, scale: Double) -> PixelFrame? {
        guard let letters = letters(code) else { return nil }
        let pixels = fontSize / unitsInFontSize * scale, side = max(1, (side * pixels).rounded()) / pixels
        let box = boxSize * unitsInFontSize / fontSize
        var rects: [PixelRect] = [], x = -lead
        for letter in letters {
            rects += letter.squares.map { PixelRect(x + Double($0.column), Double($0.row * 2), side, side) }
            x += Double(letter.width)
        }
        return PixelFrame(viewBox: ViewBox(0, (capHeight - box) / 2, box, box), rects: rects)
    }
}
