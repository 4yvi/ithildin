import Foundation

/// The path the light runs along, one half of it: from the middle of the notch's lower edge outwards, up its side
/// and along the edge of the screen. `s` is the distance along the path, `y` the offset towards the screen.
/// Coordinates are points from the middle of the notch and from the top of the screen.
public struct NotchGeometry: Hashable, Sendable {
    public let screenWidth, width, height, radius, fillet: Double
    /// The whole half path, to the edge of the screen.
    public let length: Double
    /// The part of it that lies on the notch.
    public let contour: Double

    private let bottom, corner, side, foot: Double

    public init(screenWidth: Double, width: Double, height: Double, radius: Double, fillet: Double = 7) {
        self.screenWidth = screenWidth
        self.width = width
        self.height = height
        self.radius = radius
        self.fillet = fillet
        bottom = width / 2 - radius
        corner = Double.pi / 2 * radius
        side = max(0, height - radius - fillet)
        foot = Double.pi / 2 * fillet
        contour = bottom + corner + side + foot
        length = contour + max(0, screenWidth / 2 - width / 2 - fillet)
    }

    /// Where a light that dies away along the edge of the screen ends.
    public var near: Double { contour + min(320, (length - contour) * 0.6) }

    public func point(at s: Double, offset y: Double) -> (x: Double, y: Double) {
        var d = s
        if d <= bottom { return (d, height + y) }
        d -= bottom
        if d <= corner {
            let t = Double.pi / 2 - d / radius
            return (width / 2 - radius + (radius + y) * cos(t), height - radius + (radius + y) * sin(t))
        }
        d -= corner
        if d <= side { return (width / 2 + y, height - radius - d) }
        d -= side
        if d <= foot {
            let t = Double.pi + d / fillet
            return (width / 2 + fillet + (fillet - y) * cos(t), fillet + (fillet - y) * sin(t))
        }
        return (width / 2 + fillet + d - foot, y)
    }
}
