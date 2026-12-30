import AppKit
import NotchCore

/// The light over the whole width of the screen. Clicks go through it.
@MainActor
final class LightWindow: NSPanel {
    let light: LightView

    init(metrics: NotchMetrics) {
        // As high as the panel can get, and never resized.
        let width = metrics.screenFrame.width, height = metrics.lightHeight * metrics.zoom
        light = LightView(
            size: CGSize(width: metrics.screenWidth, height: metrics.lightHeight), scale: metrics.pictureScale, zoom: metrics.zoom
        )
        super.init(
            contentRect: CGRect(x: metrics.screenFrame.minX, y: metrics.screenFrame.maxY - height, width: width, height: height),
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
    /// Seconds since a mouse button or a key went down. Nil: it is up again.
    var onPress: (Double?) -> Void = { _ in }
    /// Counts the presses. Nil when nothing is down.
    private var press: Int?
    private var presses = 0
    private let metrics: NotchMetrics

    init(metrics: NotchMetrics, bar: BarView, panel: any IslandPanel) {
        self.metrics = metrics
        island = IslandView(bar: bar, panel: panel, zoom: metrics.zoom)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        floatOverMenuBar()
        level = NSWindow.Level(rawValue: level.rawValue + 1)
        acceptsMouseMovedEvents = true
        contentView = island
    }

    override var canBecomeKey: Bool { takesKeyboard }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown: pressBegan(ago: ProcessInfo.processInfo.systemUptime - event.timestamp)
        case .keyDown:
            if !event.isARepeat {
                pressBegan(ago: ProcessInfo.processInfo.systemUptime - event.timestamp)
            } else if press == nil {
                // It went down in another window.
                pressBegan(ago: .infinity)
            }
        default: break
        }
        super.sendEvent(event)
        if event.type == .leftMouseUp || event.type == .keyUp {
            // The button may act a moment later.
            DispatchQueue.main.async { [weak self, press] in self?.pressEnded(press) }
        }
    }

    private func pressBegan(ago: Double) {
        presses += 1
        press = presses
        onPress(max(0, ago))
    }

    private func pressEnded(_ which: Int?) {
        if press == nil || press != which { return }
        press = nil
        onPress(nil)
    }

    override func resignKey() {
        super.resignKey()
        pressEnded(press)
        onFocusLost()
    }

    override func cancelOperation(_ sender: Any?) { onEscape() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEscape() } else { super.keyDown(with: event) }
    }

    /// In points of the notch.
    var fittedSize: CGSize { CGSize(width: frame.width / metrics.zoom, height: frame.height / metrics.zoom) }

    /// What was the panel a moment ago belongs to the windows under it, until the window has become as small as the notch.
    func passClicks(wasOpen: Bool, isOpen: Bool) { ignoresMouseEvents = !isOpen && (wasOpen || ignoresMouseEvents) }

    /// Whole points around the notch and nothing more.
    func fit(_ size: IslandSize) {
        let width = (size.width * metrics.zoom / 2).rounded(.up) * 2, height = (size.height * metrics.zoom).rounded(.up)
        let frame = CGRect(x: metrics.screenFrame.midX - width / 2, y: metrics.screenFrame.maxY - height, width: width, height: height)
        if frame != self.frame { setFrame(frame, display: false) }
    }
}

extension NSPanel {
    func floatOverMenuBar() {
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        // They are never those of the active program.
        allowsToolTipsWhenApplicationIsInactive = true
        // Cmd+H is meant for the windows, the notch stays.
        canHide = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // The menu bar must not dim or move them.
        isMovable = false
    }
}
