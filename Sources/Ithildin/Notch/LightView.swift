import AppKit
import LightCore

/// The light on the screen. The still parts are layers whose opacity the system animates by itself, only what
/// really moves is painted on every tick.
@MainActor
final class LightView: NSView {
    private let stage = CALayer()
    private let topShade = CAGradientLayer(), burstShade = CAGradientLayer()
    private let shape = CAShapeLayer()
    private let contour, moving: SurfaceTiles
    let film: LightFilm
    private let screenWidth: Double
    private var shownContour: Contour?
    private var shownLevel: Level?
    private var isInStep = false
    private var shownGeometry: NotchGeometry?

    /// `size` and `scale` count the points of the notch, `zoom` is how much larger they are than those of the window.
    init(size: CGSize, scale: Double, zoom: Double = 1) {
        screenWidth = size.width
        contour = SurfaceTiles(screenWidth: size.width, scale: scale, island: .cutOut)
        moving = SurfaceTiles(screenWidth: size.width, scale: scale)
        film = LightFilm(screenWidth: size.width, scale: scale)
        super.init(frame: CGRect(x: 0, y: 0, width: size.width * zoom, height: size.height * zoom))
        let root = CALayer()
        layer = root
        wantsLayer = true
        for shade in [topShade, burstShade] {
            shade.opacity = 0
            shade.startPoint = CGPoint(x: 0.5, y: 0)
            shade.endPoint = CGPoint(x: 0.5, y: 1)
        }
        shape.fillColor = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        shape.contentsScale = scale
        for layer in [topShade, burstShade, shape, contour.layer, film.layer, moving.layer] { stage.addSublayer(layer) }
        stage.anchorPoint = .zero
        stage.setAffineTransform(CGAffineTransform(scaleX: zoom, y: zoom))
        root.addSublayer(stage)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// AppKit hands it over to the layer: the y axis of all sublayers goes down.
    override var isFlipped: Bool { true }

    /// `isTicking` tells that the picture changes sixty times a second right now.
    func show(_ frame: LightFrame, target: CGSize, nowMs: Double, isTicking: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        show(shades: frame.shades)
        if frame.geometry != shownGeometry {
            shownGeometry = frame.geometry
            shape.path = frame.geometry.path
        }
        if frame.contour != shownContour {
            shownContour = frame.contour
            contour.show(frame.contour?.primitives() ?? [], target: target)
        }
        show(level: frame.level, isChanging: frame.isLevelChanging, nowMs: nowMs, isTicking: isTicking)
        moving.show(film.isPlaying ? [] : frame.moving, target: target)
        CATransaction.commit()
    }

    func trim() {
        contour.trim()
        moving.trim()
        shownContour = nil
    }

    private func show(shades: [Primitive]) {
        var opacities: [(CAGradientLayer, Double)] = [(topShade, 0), (burstShade, 0)]
        for case .shade(let height, let topAlpha, let alpha) in shades {
            let index = height > 16 ? 1 : 0, shade = opacities[index].0
            opacities[index].1 = alpha
            if shade.frame.height != height {
                shade.frame = CGRect(x: 0, y: 0, width: screenWidth, height: height)
                let ends: [CGFloat] = [topAlpha, 0]
                let colors: [CGColor] = ends.map { CGColor(srgbRed: 0, green: 0, blue: 0, alpha: $0) }
                shade.colors = colors
            }
        }
        for (shade, opacity) in opacities where shade.opacity != Float(opacity) { shade.opacity = Float(opacity) }
    }

    private func show(level: Level, isChanging: Bool, nowMs: Double, isTicking: Bool) {
        if level == shownLevel && !isChanging && (isTicking == isInStep || level.periodMs == nil) { return }
        isInStep = isTicking
        shownLevel = isChanging ? nil : level
        contour.layer.removeAnimation(forKey: "level")
        contour.layer.opacity = Float(level.value(ms: nowMs))
        guard !isChanging, let period = level.periodMs else { return }
        let pulse = CAKeyframeAnimation(keyPath: "opacity")
        let isBlink = level.curve == .blink, steps = isBlink ? 3 : 48
        // Phases count from the same zero as in the mock-up.
        pulse.values = (0..<(isBlink ? steps : steps + 1)).map { level.value(ms: (Double($0) + (isBlink ? 0.5 : 0)) * period / Double(steps)) }
        pulse.keyTimes = (0...steps).map { NSNumber(value: Double($0) / Double(steps)) }
        pulse.calculationMode = isBlink ? .discrete : .linear
        pulse.duration = period / 1000
        pulse.repeatCount = .infinity
        pulse.timeOffset = nowMs.truncatingRemainder(dividingBy: period) / 1000
        if !isTicking {
            pulse.preferredFrameRateRange = isBlink
                ? CAFrameRateRange(minimum: 8, maximum: 15, preferred: 10)
                : CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
        }
        contour.layer.add(pulse, forKey: "level")
    }
}
