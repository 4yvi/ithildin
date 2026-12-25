import AppKit

/// Where the camera is, in points.
struct NotchMetrics: Equatable {
    /// The frame of the screen in the coordinates of all screens.
    var screenFrame: CGRect
    var cameraWidth: Double
    var barHeight: Double
    var scale: Double

    var screenWidth: Double { screenFrame.width }
    /// As far down as the light may reach. The window of the light is never resized.
    var lightHeight: Double { min(screenFrame.height, 900) }
    /// The highest panel that still has its glow around it.
    var panelLimit: Double { lightHeight - barHeight - 40 }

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
