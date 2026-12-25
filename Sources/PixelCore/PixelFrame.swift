import IthildinKit

public enum PixelColor: Hashable, Sendable {
    /// The colour of the state the icon belongs to.
    case current
    case fixed(RGBA)
}

public struct PixelRect: Hashable, Sendable {
    public var x, y, w, h: Double
    public var color: PixelColor
    public var opacity: Double

    public init(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: PixelColor = .current, opacity: Double = 1) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
        self.color = color
        self.opacity = opacity
    }
}

public struct ViewBox: Hashable, Sendable {
    public var x, y, width, height: Double

    public init(_ x: Double, _ y: Double, _ width: Double, _ height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// One frame of an icon: squares in the icon's own units. They may stick out of the view box.
public struct PixelFrame: Hashable, Sendable {
    public var viewBox: ViewBox
    public var rects: [PixelRect]

    public init(viewBox: ViewBox, rects: [PixelRect]) {
        self.viewBox = viewBox
        self.rects = rects
    }
}

/// The shared pace of all icons.
public enum PixelClock {
    public static let tickMs = 150.0
}

/// Squares for every "#" of the rows. Slightly larger than a cell, so that no seams show.
func cells(_ rows: [String], _ color: PixelColor = .current, x dx: Int = 0, y dy: Int = 0) -> [PixelRect] {
    rows.enumerated().flatMap { y, row in
        row.enumerated().compactMap { x, mark in
            mark == "#" ? PixelRect(Double(x + dx), Double(y + dy), 1.02, 1.02, color) : nil
        }
    }
}
