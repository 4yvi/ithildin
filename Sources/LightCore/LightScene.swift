import IthildinKit

/// What the light has to show right now.
public struct LightScene: Equatable, Sendable {
    public var screenWidth, islandWidth, islandHeight: Double
    /// The height of the notch at rest.
    public var barHeight: Double
    public var isOpen = false
    public var isHovering = false
    /// Nothing but bursts, over a full-screen app.
    public var isHidden = false
    /// From -1 to 1 along the notch.
    public var pointer = 0.0
    public var progress = 0.5
    public var motion = Motion.idle
    public var colors: [RGBA] = [Palette.grey]

    public init(screenWidth: Double, islandWidth: Double, islandHeight: Double, barHeight: Double) {
        self.screenWidth = screenWidth
        self.islandWidth = islandWidth
        self.islandHeight = islandHeight
        self.barHeight = barHeight
    }

    public var geometry: NotchGeometry {
        let radius = isOpen ? 22 : 12 * max(1, islandHeight / barHeight)
        return NotchGeometry(screenWidth: screenWidth, width: islandWidth, height: islandHeight, radius: radius)
    }
}

public struct LightSettings: Equatable, Sendable {
    /// The width of the line: 1, 1.5 or 2.
    public var thickness = 1.0
    /// 1 is the usual glow.
    public var glow = 1.0
    /// 1 is the usual speed.
    public var speed = 1.0
    public var reach = Reach.edge
    public var hasShade = true
    public var work = WorkEffect.spark
    public var hover = HoverEffect.grow
    public var reduceMotion = false

    public init() {}
}
