import AppKit
import IthildinKit
import PixelCore

/// The flag on a button of the menu bar. The system plays it, clicks go to the button.
@MainActor
final class FlagView: NSView {
    struct Look: Equatable {
        var code: String
        var isStill: Bool
    }

    private(set) var look: Look?
    private(set) var flag: PixelLayer?
    /// The flag before, until the effect has covered it.
    private var leaving: PixelLayer?
    private(set) var scale = 2.0
    /// Another screen may need other pixels.
    var onScale: () -> Void = {}

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        autoresizingMask = [.width, .height]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ look: Look?) {
        if look == self.look && leaving == nil { return resume() }
        self.look = look
        rebuild()
    }

    /// Both flags stay out of sight while the effect is on. It begins and ends with a whole flag in the same place, so
    /// nobody sees when they go and come. `hidden` is in the time of the layers.
    func handOver(to look: Look, hidden: ClosedRange<Double>) {
        let before = flag
        flag = nil
        self.look = look
        rebuild()
        guard let flag else { return }
        let hiding = CABasicAnimation(keyPath: "opacity")
        (hiding.fromValue, hiding.toValue) = (0, 0)
        hiding.duration = max(0.001, hidden.upperBound - CACurrentMediaTime())
        flag.add(hiding, forKey: "hide")
        guard let before else { return }
        leaving = before
        before.opacity = 0
        let stay = CABasicAnimation(keyPath: "opacity")
        (stay.fromValue, stay.toValue) = (1, 1)
        stay.duration = max(0.001, hidden.lowerBound - CACurrentMediaTime())
        before.add(stay, forKey: "stay")
    }

    /// The effect is over, or was given up: the flag is all there is.
    func endHandOver() {
        leaving?.removeFromSuperlayer()
        leaving = nil
        flag?.removeAnimation(forKey: "hide")
    }

    private func rebuild() {
        endHandOver()
        flag?.removeFromSuperlayer()
        flag = look.map { PixelLayer(PixelImages.Key(flag: $0.code, size: MenuFlag.box, color: Palette.white, scale: scale)) }
        guard let flag else { return }
        layer?.addSublayer(flag)
        place()
        resume()
    }

    /// A layer forgets its animations when it leaves the window.
    private func resume() {
        guard let look, let flag, !look.isStill, window != nil, flag.animation(forKey: "play") == nil else { return }
        flag.play()
    }

    private func place() { flag?.place(x: (bounds.width - MenuFlag.box) / 2, middleY: bounds.height / 2) }

    /// The middle of the flag on the screen, also of one that is still to come. On whole pixels, as in `PixelLayer.place`.
    var middle: CGPoint? {
        guard let window else { return nil }
        func snap(_ value: Double) -> Double { ((value - MenuFlag.box / 2) * scale).rounded() / scale + MenuFlag.box / 2 }
        return window.convertPoint(toScreen: convert(CGPoint(x: snap(bounds.width / 2), y: snap(bounds.height / 2)), to: nil))
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        place()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scaleChanged()
        resume()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        scaleChanged()
    }

    private func scaleChanged() {
        guard let new = window?.backingScaleFactor, new != scale else { return }
        scale = new
        rebuild()
        onScale()
    }
}
