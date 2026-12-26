import Foundation

public enum NotchMode: String, CaseIterable, Codable, Sendable {
    /// Only the strip at the height of the menu bar.
    case shut
    /// One question or piece of news.
    case card
    /// Everything: the main thing, the calendar, the sessions.
    case full
}

public struct IslandSize: Equatable, Sendable {
    public var width, height: Double
    /// The strip lies in the middle of the notch and grows together with it.
    public var barWidth, barScale: Double

    public init(width: Double, height: Double, barWidth: Double, barScale: Double) {
        self.width = width
        self.height = height
        self.barWidth = barWidth
        self.barScale = barScale
    }
}

public enum SizeRules {
    public static let minimumSide = 38.0
    public static let screenMargin = 24.0

    public static func panelWidth(_ mode: NotchMode) -> Double { mode == .card ? 470 : 590 }

    /// The wider of the two sides sets both, so that the camera stays in the middle. Nil when there is nothing to show.
    public static func side(left: Double, right: Double) -> Double { max(left, right, minimumSide) }

    public static func island(
        mode: NotchMode, magnification: Double, sideWidth: Double, cameraWidth: Double, barHeight: Double,
        screenWidth: Double, panelHeight: Double
    ) -> IslandSize {
        let bar = cameraWidth + 2 * sideWidth
        if mode == .shut {
            return IslandSize(
                width: bar * magnification, height: barHeight * magnification, barWidth: bar, barScale: magnification
            )
        }
        let width = openWidth(mode: mode, sideWidth: sideWidth, cameraWidth: cameraWidth, screenWidth: screenWidth)
        return IslandSize(width: width, height: barHeight + panelHeight, barWidth: width, barScale: 1)
    }

    public static func openWidth(mode: NotchMode, sideWidth: Double, cameraWidth: Double, screenWidth: Double) -> Double {
        max(cameraWidth + 2 * sideWidth, min(panelWidth(mode), screenWidth - screenMargin))
    }

    /// How much of a list is seen when the `rest` of the panel stays in its place. Under `least` it does not go: then the
    /// whole panel is scrolled.
    public static func listHeight(whole: Double, rest: Double, limit: Double, least: Double) -> Double {
        min(whole, max(least, (limit - rest).rounded(.down)))
    }
}
