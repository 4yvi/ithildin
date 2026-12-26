import AppKit
import IthildinKit
import LightCore
import SwiftUI

/// Moves all the small pictures of the page together, and only while somebody can see them.
@MainActor
final class PreviewClock {
    /// Every step, for `--bench`.
    private(set) var ticks = 0
    /// The window is on the screen.
    var isAwake = false { didSet { update() } }

    private static let step = 0.04
    private let views = NSHashTable<PreviewView>.weakObjects()
    private var timer: Timer?

    var isRunning: Bool { timer != nil }

    func add(_ view: PreviewView) {
        views.add(view)
        update()
    }

    func remove(_ view: PreviewView) {
        views.remove(view)
        update()
    }

    private func update() {
        let runs = isAwake && views.allObjects.contains { !$0.isStill }
        if runs == isRunning { return }
        timer?.invalidate()
        timer = nil
        guard runs else { return }
        let timer = Timer(timeInterval: Self.step, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        timer.tolerance = 0.004
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        ticks += 1
        let now = FrameClock.nowMs
        for view in views.allObjects { view.draw(nowMs: now) }
    }
}

extension EnvironmentValues {
    /// For a picture: the moment all the previews show.
    @Entry var frozenMs: Double?
    @Entry var previewClock: PreviewClock?
    /// For the tests: whether the pictures may not move, whatever this Mac is set to.
    @Entry var forcedStillness: Bool?
}

/// The same light as around the notch, in a box.
struct EffectPreview: NSViewRepresentable {
    enum Subject: Equatable {
        case burst(BurstEffect), hover(HoverEffect)
        case lasting(Motion, WorkEffect, hasProgress: Bool)
        /// A state that comes without a flash.
        case dark
    }

    var subject: Subject
    /// The place in the grid: neighbours have different colours and moments.
    var index: Int
    /// Nil for a colour by the place.
    var colors: [RGBA]?
    @Environment(\.previewClock) private var clock
    @Environment(\.frozenMs) private var frozenMs
    @Environment(\.accessibilityReduceMotion) private var systemReducesMotion
    @Environment(\.forcedStillness) private var forcedStillness

    private var reduceMotion: Bool { forcedStillness ?? systemReducesMotion }

    static let seed = (0..<120).map { (Double($0) * 0.618034).truncatingRemainder(dividingBy: 1) }

    func makeNSView(context: Context) -> PreviewView { PreviewView(clock: clock) }

    func updateNSView(_ view: PreviewView, context: Context) {
        view.frozenMs = frozenMs ?? (reduceMotion ? 500 : nil)
        let subject = subject, index = index, colors = colors ?? PreviewLight.colors(at: index), isStill = reduceMotion && frozenMs == nil
        view.picture = { width, ms in
            switch subject {
            case .burst(let effect):
                PreviewLight.burst(effect, width: width, index: index, colors: colors, seed: Self.seed, nowMs: ms, isStill: isStill)
            case .lasting(let motion, let effect, let hasProgress):
                PreviewLight.lasting(motion, effect, width: width, colors: colors, hasProgress: hasProgress, nowMs: ms)
            case .dark: PreviewLight.still(width: width, colors: colors)
            case .hover(let effect): PreviewLight.hover(effect, width: width, seed: Self.seed, nowMs: ms)
            }
        }
        view.draw(nowMs: FrameClock.nowMs)
    }
}

@MainActor
final class PreviewView: NSView {
    var picture: (Double, Double) -> [Primitive] = { _, _ in [] }
    var frozenMs: Double?
    var isStill: Bool { frozenMs != nil }

    private weak var clock: PreviewClock?
    private var tile: SurfaceTile?
    private var scale = 0.0

    init(clock: PreviewClock?) {
        self.clock = clock
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { clock?.remove(self) } else { clock?.add(self) }
        draw(nowMs: FrameClock.nowMs)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        draw(nowMs: FrameClock.nowMs)
    }

    func draw(nowMs: Double) {
        guard let window, bounds.width > 0, bounds.height > 0 else { return }
        if let frozenMs { return freeze(ms: frozenMs) }
        if visibleRect.isEmpty { return }
        if tile?.frame.size != bounds.size || scale != window.backingScaleFactor {
            tile?.layer.removeFromSuperlayer()
            scale = window.backingScaleFactor
            let tile = SurfaceTile(frame: bounds, scale: scale, screenWidth: bounds.width)
            layer?.addSublayer(tile.layer)
            self.tile = tile
        }
        tile?.show(picture(bounds.width, nowMs))
    }

    /// One picture for good. A plain image, as shared memory does not get into a picture of the window.
    private func freeze(ms: Double) {
        let scale = max(2, window?.backingScaleFactor ?? 2)
        guard let pixels = PixelSize(bounds.size, scale: scale), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: pixels.width, height: pixels.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ), let base = context.data else { return }
        context.translateBy(x: 0, y: Double(pixels.height))
        context.scaleBy(x: scale, y: -scale)
        let canvas = PixelCanvas(
            base: base, bytesPerRow: context.bytesPerRow, width: pixels.width, height: pixels.height, scale: scale, origin: .zero
        )
        for primitive in picture(bounds.width, ms) {
            LightRenderer.draw(primitive, in: context, canvas: canvas, screenWidth: bounds.width)
        }
        layer?.contents = context.makeImage()
        layer?.contentsScale = scale
    }
}
