import AppKit
import IthildinKit
import PixelCore
import SwiftUI

/// The pixels that gather in the next block of a bar. The system plays them, the app does nothing meanwhile.
struct GatheringPixels: NSViewRepresentable {
    /// Nil: there is nothing left to build.
    var gathering: BlockGathering?
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    @Environment(\.forcedStillness) private var forcedStillness
    @Environment(\.frozenMs) private var frozenMs

    struct Shown: Equatable {
        var gathering: BlockGathering?
        /// For pictures: this moment and no other.
        var frozenMs: Double?
    }

    final class View: NSView {
        var shown = Shown() { didSet { if shown != oldValue { rebuild() } } }
        private(set) var pixels: [CALayer] = []
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func setFrameSize(_ newSize: NSSize) {
            let old = frame.size
            super.setFrameSize(newSize)
            if frame.size != old { rebuild() }
        }

        /// A layer forgets its animations when it leaves the window.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            rebuild()
        }

        /// A closed panel stays in the window, but nothing plays in it.
        override func viewDidHide() {
            super.viewDidHide()
            rebuild()
        }

        override func viewDidUnhide() {
            super.viewDidUnhide()
            rebuild()
        }

        private func rebuild() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            pixels.forEach { $0.removeFromSuperlayer() }
            pixels = []
            guard let gathering = shown.gathering, let layer, window != nil, !isHiddenOrHasHiddenAncestor else { return }
            // All of them go by one clock, so they fly on from the same part of the way when the block changes.
            let now = shown.frozenMs.map { $0 / 1000 } ?? CACurrentMediaTime()
            pixels = gathering.pixels.map { pixel in
                let square = CALayer(), place = gathering.place(of: pixel, at: now)
                square.bounds = CGRect(x: 0, y: 0, width: BlockGathering.size, height: BlockGathering.size)
                square.position = CGPoint(x: place.x, y: bounds.midY + place.y)
                square.backgroundColor = Self.color(place.color)
                square.edgeAntialiasingMask = []
                if shown.frozenMs == nil { play(pixel, of: gathering, on: square, now: now) }
                layer.addSublayer(square)
                return square
            }
        }

        private func play(_ pixel: BlockGathering.Pixel, of gathering: BlockGathering, on square: CALayer, now: Double) {
            let flight = CABasicAnimation(keyPath: "position"), glow = CABasicAnimation(keyPath: "backgroundColor")
            flight.fromValue = CGPoint(x: pixel.x, y: bounds.midY + pixel.y)
            flight.toValue = CGPoint(x: gathering.target, y: bounds.midY)
            // Exactly the square of the time, as in `BlockGathering.place`.
            flight.timingFunction = CAMediaTimingFunction(controlPoints: 1 / 3, 0, 2 / 3, 1 / 3)
            glow.fromValue = Self.color(BlockGathering.colors.start)
            glow.toValue = Self.color(BlockGathering.colors.end)
            for animation in [flight, glow] {
                animation.duration = BlockGathering.period
                animation.repeatCount = .infinity
                animation.timeOffset = (now + pixel.phase * BlockGathering.period).truncatingRemainder(dividingBy: BlockGathering.period)
                animation.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
                square.add(animation, forKey: animation.keyPath)
            }
        }

        private static func color(_ color: RGBA) -> CGColor { CGColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: color.a) }
    }

    func makeNSView(context: Context) -> View {
        let view = View()
        view.wantsLayer = true
        view.layer?.masksToBounds = false
        return view
    }

    func updateNSView(_ view: View, context: Context) {
        let isStill = frozenMs == nil && (forcedStillness ?? systemReducesMotion)
        view.shown = Shown(gathering: isStill ? nil : gathering, frozenMs: frozenMs)
    }
}
