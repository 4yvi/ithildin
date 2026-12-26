import AppKit
import SwiftUI

/// A window without a frame of the system, so that its corners are exactly those of the design.
class GlassWindow: NSWindow {
    let keyboard = KeyboardFocus()
    /// Nil for a window that leaves the Dock alone.
    var dock: DockPresence?
    /// Set while it fills the screen: the frame it came from and the size it got.
    private var filled: (before: CGRect, size: CGSize)?

    init(size: CGSize, minSize: CGSize) {
        super.init(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        tabbingMode = .disallowed
        collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        self.minSize = minSize
        appearance = NSAppearance(named: .darkAqua)
        autorecalculatesKeyViewLoop = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // Without a title bar the system has no buttons to press.
    override func performClose(_ sender: Any?) { close() }
    override func performMiniaturize(_ sender: Any?) { miniaturize(sender) }
    override func performZoom(_ sender: Any?) { zoom(sender) }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        [#selector(performClose), #selector(performMiniaturize), #selector(performZoom)].contains(item.action) || super.validateMenuItem(item)
    }

    override func close() {
        super.close()
        dock?.closed(self)
    }

    override func becomeKey() {
        super.becomeKey()
        dock?.used(self)
    }

    override var title: String {
        didSet { if isVisible || isMiniaturized { listInMenu() } }
    }

    /// The Window menu and the menu of the icon in the Dock leave out windows without a title bar unless they are told.
    private func listInMenu() { NSApp.changeWindowsItem(self, title: title, filename: false) }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown: if keyboard.isVisible { keyboard.isVisible = false }
        case .keyDown: if event.keyCode == 48 && !keyboard.isVisible { keyboard.isVisible = true }
        default: break
        }
        super.sendEvent(event)
    }

    var actions: WindowActions {
        WindowActions(
            close: { [weak self] in self?.close() }, minimize: { [weak self] in self?.miniaturize(nil) },
            zoom: { [weak self] in self?.zoom(nil) }
        )
    }

    /// Puts it on the glass.
    func fill(_ view: some View) {
        let hosting = NSHostingView(rootView: view.environment(keyboard)), content = NSView(frame: CGRect(origin: .zero, size: frame.size))
        hosting.sizingOptions = []
        for view in [GlassBackdrop(frame: content.bounds), hosting] {
            view.frame = content.bounds
            view.autoresizingMask = [.width, .height]
            content.addSubview(view)
        }
        contentView = content
    }

    /// Where the owner has left it, or in the middle and low enough for the notch to be seen above it.
    func settle(at place: CGRect?, size: CGSize) {
        if let place {
            setFrame(Self.reachable(place, on: NSScreen.screens.map(\.visibleFrame)), display: false)
        } else if let screen = NSScreen.main {
            let area = screen.visibleFrame, height = min(size.height, area.height)
            setFrame(CGRect(
                x: (area.midX - size.width / 2).rounded(), y: (area.minY + (area.height - height) * 0.3).rounded(),
                width: size.width, height: height
            ), display: false)
        }
    }

    func comeForward() {
        dock?.opened(self)
        listInMenu()
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if isMiniaturized { deminiaturize(nil) }
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        // Another copy may have called, then the system does not let this one become the active program.
        orderFrontRegardless()
    }

    // MARK: - Over the whole screen

    /// One that has been moved since is still as large as the screen.
    private var isFilling: Bool { filled?.size == frame.size }
    /// What is worth remembering: never the size of the screen.
    var restingFrame: CGRect { if isFilling, let filled { filled.before } else { frame } }

    /// Between the menu bar and the Dock, and back to the same place. That of the system takes the size of the screen for
    /// the usual one as soon as the window is moved.
    override func zoom(_ sender: Any?) {
        if isFilling, let before = filled?.before {
            filled = nil
            glide(to: Self.reachable(before, on: NSScreen.screens.map(\.visibleFrame)))
        } else if let area = (screen ?? NSScreen.main)?.visibleFrame {
            let before = frame
            glide(to: area)
            filled = (before, frame.size)
        }
    }

    private func glide(to frame: CGRect) {
        setFrame(frame, display: true, animate: isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    /// The system takes longer the further it is.
    override func animationResizeTime(_ newFrame: NSRect) -> TimeInterval { 0.25 }

    /// `action`: what the owner has chosen in the System Settings. Nothing there means zoom.
    func headerDoubleClicked(action: String? = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")) {
        switch action {
        case "None": break
        case "Minimize": miniaturize(nil)
        default: zoom(nil)
        }
    }

    /// The screen the window was on may be gone. Enough of its upper edge has to be in reach to move it by hand.
    /// `areas`: the main one first.
    nonisolated static func reachable(_ frame: CGRect, on areas: [CGRect]) -> CGRect {
        let edge = CGRect(x: frame.minX, y: frame.maxY - 40, width: frame.width, height: 40)
        let isSeen = areas.contains { area in
            let seen = area.intersection(edge)
            return seen.width >= min(200, frame.width) && seen.height >= 20
        }
        guard !isSeen, let area = areas.first else { return frame }
        let width = min(frame.width, area.width), height = min(frame.height, area.height)
        return CGRect(
            x: (area.midX - width / 2).rounded(), y: (area.minY + (area.height - height) * 0.3).rounded(), width: width, height: height
        )
    }
}

/// Smoked Liquid Glass, as under the panels of Narsil.
private final class GlassBackdrop: NSGlassEffectView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        style = .clear
        cornerRadius = Look.windowRadius
        tintColor = NSColor(srgbRed: Look.tint.r, green: Look.tint.g, blue: Look.tint.b, alpha: Look.tint.a)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
