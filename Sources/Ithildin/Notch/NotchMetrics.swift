import AppKit

/// Where the camera is, in points.
struct NotchMetrics: Equatable {
    /// The frame of the screen in the coordinates of all screens.
    var screenFrame: CGRect
    var cameraWidth: Double
    var barHeight: Double
    var scale: Double

    var screenWidth: Double { screenFrame.width }

    /// Nil for a screen without a notch.
    @MainActor init?(_ screen: NSScreen) {
        guard screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return nil }
        screenFrame = screen.frame
        cameraWidth = screen.frame.width - left.width - right.width
        barHeight = screen.safeAreaInsets.top
        scale = screen.backingScaleFactor
    }

    init(screenWidth: Double, cameraWidth: Double, barHeight: Double, scale: Double) {
        screenFrame = CGRect(x: 0, y: 0, width: screenWidth, height: 900)
        self.cameraWidth = cameraWidth
        self.barHeight = barHeight
        self.scale = scale
    }
}
