import IthildinKit

/// One thing to paint. The same list goes to the screen, to a picture and to the tests.
public enum Primitive: Equatable, Sendable, Codable {
    /// Every element of `points` is a line of its own: x, y, x, y… They are painted as one stroke, so where
    /// they meet nothing gets brighter.
    case stroke(points: [[Double]], width: Double, color: RGBA, alpha: Double)
    case rect(x: Double, y: Double, w: Double, h: Double, color: RGBA, alpha: Double)
    /// A dark veil from the top of the screen down, so that the light shows on a bright wallpaper.
    case shade(height: Double, topAlpha: Double, alpha: Double)
    /// The black shape of the notch.
    case island(NotchGeometry)
}

extension NotchGeometry: Codable {
    private enum Key: String, CodingKey { case screenWidth, width, height, radius, fillet }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        self.init(
            screenWidth: try values.decode(Double.self, forKey: .screenWidth),
            width: try values.decode(Double.self, forKey: .width),
            height: try values.decode(Double.self, forKey: .height),
            radius: try values.decode(Double.self, forKey: .radius),
            fillet: try values.decode(Double.self, forKey: .fillet)
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(screenWidth, forKey: .screenWidth)
        try values.encode(width, forKey: .width)
        try values.encode(height, forKey: .height)
        try values.encode(radius, forKey: .radius)
        try values.encode(fillet, forKey: .fillet)
    }
}
