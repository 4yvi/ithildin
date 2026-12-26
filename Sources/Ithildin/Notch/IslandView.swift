import AppKit
import NotchCore

/// The inside of the notch, cut to its shape: the strip, the panel under it and the pointer.
@MainActor
final class IslandView: NSView {
    enum Pointer {
        case entered, exited
        /// From -1 at the left edge to 1 at the right.
        case moved(Double)
        case clickedBar
    }

    var onPointer: (Pointer) -> Void = { _ in }

    /// Everything lies in it, in points of the notch.
    private let stage = FlippedView()
    private let zoom: Double
    private let clip = FlippedView(), bar: BarView, panel: any IslandPanel
    private var isInside = false
    private var isOpen = false
    private var barHeight = 0.0
    private var arranged: Arrangement?

    private struct Arrangement: Equatable {
        var size: IslandSize
        var panelSize, bounds: CGSize
        var isOpen: Bool
    }

    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    init(bar: BarView, panel: any IslandPanel, zoom: Double = 1) {
        self.zoom = zoom
        self.bar = bar
        self.panel = panel
        super.init(frame: .zero)
        wantsLayer = true
        clip.wantsLayer = true
        clip.layer?.masksToBounds = true
        clip.layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        // The black shape lies in the window of the light. This one only has to catch clicks between the icons.
        clip.layer?.backgroundColor = CGColor(gray: 0, alpha: 0.02)
        panel.view.wantsLayer = true
        panel.view.alphaValue = 0
        panel.view.isHidden = true
        clip.addSubview(panel.view)
        clip.addSubview(bar)
        stage.addSubview(clip)
        addSubview(stage)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect], owner: self
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        stage.frame = bounds
        if zoom != 1 { stage.setBoundsSize(CGSize(width: bounds.width / zoom, height: bounds.height / zoom)) }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Lays everything out for one tick of the animation. `panelSize` is final from the first tick.
    func arrange(_ size: IslandSize, panelSize: CGSize, barHeight: Double, radius: Double) {
        let arrangement = Arrangement(size: size, panelSize: panelSize, bounds: stage.bounds.size, isOpen: isOpen)
        if arrangement == arranged { return }
        arranged = arrangement
        self.barHeight = barHeight
        clip.frame = CGRect(x: (stage.bounds.width - size.width) / 2, y: 0, width: size.width, height: size.height)
        clip.layer?.cornerRadius = radius
        bar.frame = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        bar.arrange(viewWidth: size.width, barWidth: size.barWidth, scale: size.barScale)
        let frame = CGRect(x: (size.width - panelSize.width) / 2, y: barHeight, width: panelSize.width, height: panelSize.height)
        if isOpen && panel.view.frame != frame { panel.view.frame = frame }
        if isOpen { panel.edgeMoved(to: size.height - barHeight) }
        refreshPointer()
    }

    func showPanel(_ isOpen: Bool, animated: Bool) {
        if isOpen == self.isOpen { return }
        self.isOpen = isOpen
        let view = panel.view
        if isOpen { view.isHidden = false }
        guard animated else {
            view.alphaValue = isOpen ? 1 : 0
            view.isHidden = !isOpen
            return
        }
        // It appears when the notch is already on its way, and leaves at once.
        let delay = isOpen ? 0.1 : 0
        Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard let self, self.isOpen == isOpen else { return }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                view.animator().alphaValue = isOpen ? 1 : 0
            }
            if !self.isOpen { view.isHidden = true }
        }
    }

    // MARK: - Pointer

    /// The notch moves under a resting pointer, so its place is checked and not only its events.
    func refreshPointer() {
        guard let window, window.isVisible else { return }
        update(window.convertPoint(fromScreen: NSEvent.mouseLocation))
    }

    override func mouseEntered(with event: NSEvent) { update(event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { update(event.locationInWindow) }

    override func mouseExited(with event: NSEvent) {
        // The top row of pixels belongs to the notch, but the pointer stands on its edge there.
        refreshPointer()
    }

    override func mouseUp(with event: NSEvent) {
        let point = stage.convert(event.locationInWindow, from: nil)
        if contains(point) && (!isOpen || point.y <= barHeight) { onPointer(.clickedBar) }
    }

    override func rightMouseDown(with event: NSEvent) {
        if let menu { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }

    private func contains(_ point: CGPoint) -> Bool {
        let frame = clip.frame
        guard point.x >= frame.minX, point.x <= frame.maxX, point.y >= -1, point.y <= frame.maxY else { return false }
        // The round corners at the bottom do not count.
        let radius = clip.layer?.cornerRadius ?? 0
        let dx = max(frame.minX + radius - point.x, point.x - (frame.maxX - radius), 0), dy = max(point.y - (frame.maxY - radius), 0)
        return dx * dx + dy * dy <= radius * radius
    }

    private func update(_ location: CGPoint) {
        let point = stage.convert(location, from: nil), inside = contains(point)
        if inside != isInside {
            isInside = inside
            onPointer(inside ? .entered : .exited)
        }
        if inside && clip.frame.width > 0 {
            onPointer(.moved(max(-1, min(1, (point.x - clip.frame.minX) / clip.frame.width * 2 - 1))))
        }
    }
}
