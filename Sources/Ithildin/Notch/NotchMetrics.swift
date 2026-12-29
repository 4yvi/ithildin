import AppKit

/// Where the camera is, in points.
struct NotchMetrics: Equatable {
    /// The frame of the screen in the coordinates of all screens.
    var screenFrame: CGRect
    var cameraWidth: Double
    var barHeight: Double
    var scale: Double
    /// The notch and everything in it may be shown larger. All sizes are counted in points of the notch, which are
    /// that much larger than those of the screen.
    var zoom = 1.0

    var screenWidth: Double { screenFrame.width / zoom }
    /// Pixels in a point of the notch.
    var pictureScale: Double { scale * zoom }
    /// As far down as the light may reach. The window of the light is never resized.
    var lightHeight: Double { min(screenFrame.height, 900) / zoom }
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

    /// The screen with the menu bar, for those that only need to know where that ends: there is no notch in it.
    @MainActor static var menuBar: NotchMetrics? {
        guard let screen = NSScreen.screens.first else { return nil }
        let height = screen.frame.maxY - screen.visibleFrame.maxY
        var metrics = NotchMetrics(
            // A menu bar that hides comes back over the cards.
            screenWidth: screen.frame.width, cameraWidth: 0, barHeight: height > 0 ? height : NSStatusBar.system.thickness, scale: screen.backingScaleFactor
        )
        metrics.screenFrame = screen.frame
        return metrics
    }

    func zoomed(_ zoom: Double) -> NotchMetrics {
        var metrics = self
        metrics.zoom = zoom
        return metrics
    }

    init(screenWidth: Double, cameraWidth: Double, barHeight: Double, scale: Double) {
        screenFrame = CGRect(x: 0, y: 0, width: screenWidth, height: 900)
        self.cameraWidth = cameraWidth
        self.barHeight = barHeight
        self.scale = scale
    }
}
