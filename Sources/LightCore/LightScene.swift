import IthildinKit

/// What the light has to show right now.
public struct LightScene: Equatable, Sendable {
    public var screenWidth, islandWidth, islandHeight: Double
    /// The height of the notch at rest.
    public var barHeight: Double
    public var isOpen = false
    /// How much of the answer to the pointer is there, from 0 to 1.
    public var hover = 0.0
    /// When it has begun.
    public var hoverSinceMs = 0.0
    public var isHovering: Bool {
        get { hover > 0 }
        set { hover = newValue ? 1 : 0 }
    }
    /// How much of the outline of a notch without news is there: it comes with the pointer and with the panel.
    public var outline: Double {
        get { givenOutline ?? max(hover, isOpen ? 1 : 0) }
        set { givenOutline = newValue }
    }
    private var givenOutline: Double?
    /// How much of the light of a state is there. Over a full-screen app it goes, and comes back with the pointer.
    public var seen = 1.0
    /// Nothing but bursts and the answer to the pointer.
    public var isHidden: Bool {
        get { seen <= 0 }
        set { seen = newValue ? 0 : 1 }
    }
    /// How much of the state has taken the place of the notch at rest. It goes the same way back.
    public var presence = 1.0
    /// From -1 to 1 along the notch.
    public var pointer = 0.0
    /// Nil when nobody knows how far it has come.
    public var progress: Double? = 0.5
    /// The movement does not wait until the bursts are over.
    public var goesOnUnderBursts = false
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
