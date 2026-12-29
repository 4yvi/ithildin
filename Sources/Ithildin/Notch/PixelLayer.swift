import AppKit
import IthildinKit
import PixelCore
import SwiftUI

/// The frames of an icon as small pictures, made once.
@MainActor
enum PixelImages {
    struct Key: Hashable {
        var art: Art?
        var mode = ""
        var mark: Mark?
        /// Only this column of the equalizer. Its pictures are heights and not ticks.
        var column: Int?
        /// The code of a country, in letters of pixels.
        var letters: String?
        /// The code of a country, its flag as in the menu bar.
        var flag: String?
        var size: Double
        var color: RGBA
        var scale: Double
    }

    struct Strip {
        /// One per tick, equal ones share a picture.
        var images: [CGImage]
        var repeats: Bool
    }

    /// Icons may stick out of their box: hands go up, flags wave. Whole points keep the pixels on the grid.
    static func margin(_ size: Double) -> Double { (size / 4).rounded(.up) }

    private static var strips: [Key: Strip] = [:]

    static func strip(_ key: Key) -> Strip {
        if let strip = strips[key] { return strip }
        var made: [PixelFrame: CGImage] = [:]
        let flag = key.flag.flatMap { MenuFlag($0) }
        let count = flag != nil ? Art.flag.period(mode: "~") : key.column != nil ? VoicePicture.heights : key.mark?.period ?? key.art?.period(mode: key.mode) ?? 1
        let images = (0..<count).compactMap { tick -> CGImage? in
            guard let frame = flag?.frame(tick: tick) ?? key.letters.flatMap({ Letters.frame($0, scale: key.scale) }) ?? key.column.map({ Mark.column($0, height: tick + 1) })
                ?? key.mark?.frame(tick: tick) ?? key.art?.frame(mode: key.mode, tick: count == 1 ? 1 : tick)
            else { return nil }
            if let image = made[frame] { return image }
            made[frame] = image(frame, size: key.size, color: key.color, scale: key.scale)
            return made[frame]
        }
        let strip = Strip(images: images, repeats: key.mark?.repeats ?? true)
        strips[key] = strip
        return strip
    }

    static func image(_ frame: PixelFrame, size: Double, color: RGBA, scale: Double) -> CGImage? {
        guard PixelSize(CGSize(width: size + 2 * margin(size), height: 1), scale: scale) != nil else { return nil }
        let edge = margin(size) * scale, side = Int((size * scale + 2 * edge).rounded()), box = frame.viewBox
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let unit = min(size / box.width, size / box.height) * scale
        let left = edge + (size * scale - box.width * unit) / 2 - box.x * unit, top = edge + (size * scale - box.height * unit) / 2 - box.y * unit
        context.translateBy(x: 0, y: Double(side))
        context.scaleBy(x: 1, y: -1)
        // A pixel is painted when its middle is inside, as browsers do.
        func snap(_ value: Double) -> Double { (value + 0.5 + 1e-9).rounded(.down) }
        for rect in frame.rects {
            let fill = if case .fixed(let own) = rect.color { own } else { color }
            context.setFillColor(red: fill.r, green: fill.g, blue: fill.b, alpha: fill.a * rect.opacity)
            let x = snap(left + rect.x * unit), y = snap(top + rect.y * unit)
            context.fill(CGRect(
                x: x, y: y, width: snap(left + (rect.x + rect.w) * unit) - x, height: snap(top + (rect.y + rect.h) * unit) - y
            ))
        }
        return context.makeImage()
    }
}

/// A living icon. The system plays the frames, the app does nothing meanwhile.
@MainActor
final class PixelLayer: CALayer {
    private let key: PixelImages.Key

    init(_ key: PixelImages.Key) {
        self.key = key
        super.init()
        contentsScale = key.scale
        magnificationFilter = .nearest
        actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull()]
        let side = key.size + 2 * PixelImages.margin(key.size)
        anchorPoint = .zero
        bounds = CGRect(x: 0, y: 0, width: side, height: side)
        show(tick: key.mark == .tick ? 8 : 1)
    }

    override init(layer: Any) {
        key = (layer as? PixelLayer)?.key ?? PixelImages.Key(size: 0, color: Palette.white, scale: 1)
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    var repeats: Bool { key.mark?.repeats ?? true }

    /// Puts the box of the icon, without its margin, at a place.
    func place(x: Double, middleY: Double) {
        let margin = PixelImages.margin(key.size), scale = key.scale
        func snap(_ value: Double) -> Double { (value * scale).rounded() / scale }
        position = CGPoint(x: snap(x) - margin, y: snap(middleY - key.size / 2) - margin)
    }

    /// Stands still on one frame.
    func show(tick: Int) {
        let images = PixelImages.strip(key).images
        removeAnimation(forKey: "play")
        if images.isEmpty { return }
        contents = images[PixelImages.strip(key).repeats ? tick % images.count : min(tick, images.count - 1)]
    }

    /// A slow pace saves the system half of its work. Next to a burst it would make the screen stumble between two
    /// rates, so for that time the icons go `inStep` with the rest.
    func play(inStep: Bool = false) {
        let strip = PixelImages.strip(key), count = strip.images.count
        if count < 2 { return }
        let film = CAKeyframeAnimation(keyPath: "contents"), duration = Double(count) * PixelClock.tickMs / 1000
        film.values = strip.images
        film.keyTimes = (0...count).map { NSNumber(value: Double($0) / Double(count)) }
        film.calculationMode = .discrete
        film.duration = duration
        if !inStep { film.preferredFrameRateRange = CAFrameRateRange(minimum: 6, maximum: 15, preferred: 10) }
        if strip.repeats {
            film.repeatCount = .infinity
            // Icons step together, whenever they have appeared.
            film.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy: duration)
        }
        add(film, forKey: "play")
    }
}

/// The same icon for the panels, which are SwiftUI.
struct PixelView: NSViewRepresentable {
    enum Content: Equatable {
        case art(Art, mode: String)
        case mark(Mark)
        /// The microphone of a recording, on this frame until another one comes.
        case voice(Int)
    }

    var content: Content
    var size: Double
    var color: RGBA
    var isStill = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    final class View: NSView {
        var shown: PixelView.Shown?
        var icon: PixelLayer?
        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // A layer forgets its animations when it leaves the window.
            if window != nil, shown?.isStill == false { icon?.play() }
        }
    }

    struct Shown: Equatable {
        var key: PixelImages.Key
        var isStill: Bool
        var frame: Int?
    }

    func makeNSView(context: Context) -> View {
        let view = View()
        view.wantsLayer = true
        view.layer?.masksToBounds = false
        return view
    }

    func updateNSView(_ view: View, context: Context) {
        var key = PixelImages.Key(size: size, color: color, scale: context.environment.displayScale)
        var frame: Int?
        switch content {
        case .art(let art, let mode):
            key.art = art
            key.mode = mode
        case .mark(let mark):
            key.mark = mark
        case .voice(let number):
            (key.art, key.mode) = (.mic, "voice")
            frame = number
        }
        let shown = Shown(key: key, isStill: isStill || reduceMotion || frame != nil, frame: frame)
        if shown == view.shown { return }
        if let frame, let icon = view.icon, view.shown?.key == key {
            view.shown = shown
            return icon.show(tick: frame)
        }
        view.shown = shown
        view.icon?.removeFromSuperlayer()
        let icon = PixelLayer(key)
        icon.place(x: 0, middleY: size / 2)
        view.layer?.addSublayer(icon)
        view.icon = icon
        if let frame { icon.show(tick: frame) } else if !shown.isStill { icon.play() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: View, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }
}
