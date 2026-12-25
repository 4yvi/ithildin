import AppKit
import NotchCore

/// The light over the whole width of the screen. Clicks go through it.
@MainActor
final class LightWindow: NSPanel {
    let light: LightView

    init(metrics: NotchMetrics) {
        // As high as the panel can get, and never resized.
        let height = metrics.lightHeight
        light = LightView(size: CGSize(width: metrics.screenWidth, height: height), scale: metrics.scale)
        super.init(
            contentRect: CGRect(x: metrics.screenFrame.minX, y: metrics.screenFrame.maxY - height, width: metrics.screenWidth, height: height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        floatOverMenuBar()
        ignoresMouseEvents = true
        contentView = light
    }

    override var canBecomeKey: Bool { false }
}

/// The content of the notch and everything the pointer does with it.
@MainActor
final class IslandWindow: NSPanel {
    let island: IslandView
    /// Only a panel opened by a click takes the keyboard.
    var takesKeyboard = false
    var onEscape: () -> Void = {}
    var onFocusLost: () -> Void = {}
    private let metrics: NotchMetrics

    init(metrics: NotchMetrics, bar: BarView, panel: any IslandPanel) {
        self.metrics = metrics
        island = IslandView(bar: bar, panel: panel)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        floatOverMenuBar()
        level = NSWindow.Level(rawValue: level.rawValue + 1)
        acceptsMouseMovedEvents = true
        contentView = island
    }

    override var canBecomeKey: Bool { takesKeyboard }

    override func resignKey() {
        super.resignKey()
        onFocusLost()
    }

    override func cancelOperation(_ sender: Any?) { onEscape() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape() } else { super.keyDown(with: event) }
    }

    /// Whole points around the notch and nothing more.
    func fit(_ size: IslandSize) {
        let width = (size.width / 2).rounded(.up) * 2, height = size.height.rounded(.up)
        let frame = CGRect(x: metrics.screenFrame.midX - width / 2, y: metrics.screenFrame.maxY - height, width: width, height: height)
        if frame != self.frame { setFrame(frame, display: false) }
    }
}

private extension NSPanel {
    func floatOverMenuBar() {
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // The menu bar must not dim or move them.
        isMovable = false
    }
}
