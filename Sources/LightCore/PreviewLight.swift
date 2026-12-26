import Foundation
import IthildinKit

/// The light in the small pictures of the settings: a notch of 46 by 14 on a dark strip, in the same effects as the real one.
public enum PreviewLight {
    public static let height = 56.0
    private static let scale = 0.8
    /// Without a part of its own every picture takes the next colour.
    private static let colors = [Palette.blue, Palette.green, Palette.yellow, Palette.red, Palette.teal, Palette.claude]

    public static func colors(at index: Int) -> [RGBA] { [colors.cycled(index)] }

    /// The flashes run one after another, each a little later than its neighbour.
    public static func burst(
        _ effect: BurstEffect, width: Double, index: Int, colors: [RGBA], seed: [Double], nowMs: Double, isStill: Bool = false
    ) -> [Primitive] {
        var pen = outline(width, colors: colors)
        let ms = isStill ? 500 : (nowMs + Double(index) * 210).mod(effect.durationMs + 400)
        effect.draw(into: &pen, ms: ms, colors: colors, seed: seed)
        return pen.list
    }

    /// Without any flash.
    public static func still(width: Double, colors: [RGBA]) -> [Primitive] { outline(width, colors: colors).list }

    private static func outline(_ width: Double, colors: [RGBA]) -> Pen {
        var pen = pen(width)
        pen.bar(0, pen.contour, y: 0, width: 1, colors.cycled(0), 0.8)
        pen.bar(pen.contour, pen.length, y: 0, width: 1, colors.cycled(0), 0.22)
        return pen
    }

    /// The light of a state that lasts.
    public static func lasting(
        _ motion: Motion, _ effect: WorkEffect, width: Double, colors: [RGBA], hasProgress: Bool, nowMs: Double
    ) -> [Primitive] {
        if motion == .run { return work(effect, width: width, colors: colors, hasProgress: hasProgress, nowMs: nowMs) }
        var pen = pen(width)
        let level = Level(Level.Curve(motion)).value(ms: nowMs)
        pen.bar(0, pen.contour, y: 0, width: 1, colors.cycled(0), level)
        pen.bar(pen.contour, pen.length, y: 0, width: 1, colors.cycled(0), level * 0.3)
        return pen.list
    }

    private static func work(_ effect: WorkEffect, width: Double, colors: [RGBA], hasProgress: Bool, nowMs: Double) -> [Primitive] {
        var pen = pen(width)
        let level = effect.level(ms: nowMs)
        pen.bar(0, pen.contour, y: 0, width: 1, colors.cycled(0), level)
        pen.bar(pen.contour, pen.length, y: 0, width: 1, colors.cycled(0), level * 0.8)
        let ms = nowMs * 0.6
        let context = WorkContext(limit: pen.length, thickness: 1, glow: 1, progress: hasProgress ? 0.57 : WorkContext.swinging(ms: ms))
        effect.draw(into: &pen, ms: ms, colors: colors, context: context)
        return pen.list
    }

    /// The pointer comes, stays and leaves, every 4 seconds.
    public static func hover(_ effect: HoverEffect, width: Double, seed: [Double], nowMs: Double) -> [Primitive] {
        var pen = pen(width, magnification: magnification(effect, nowMs: nowMs))
        let ms = nowMs.mod(4000)
        var fade = HoverFade()
        fade.move(to: true, nowMs: 0)
        if ms > 3300 { fade.move(to: false, nowMs: 3300) }
        let hover = effect.magnification > 1 ? 1 : fade.value(nowMs: ms), level = 0.25 + (effect.dimsOutline ? 0.2 : 0.45) * hover
        pen.bar(0, pen.contour, y: 0, width: 1, Palette.white, level)
        pen.spread = Pen.Spread(hover, end: pen.geometry.near, tip: 24)
        if effect == .glow {
            for (width, alpha) in [(14.0, 0.08), (9, 0.12), (5, 0.2)] {
                pen.bar(0, pen.contour, y: 0, width: width, Palette.white, alpha * hover)
            }
        }
        if hover > 0 { effect.draw(into: &pen, ms: ms, pointer: sin(nowMs / 900), seed: seed) }
        return pen.list
    }

    /// The pointer comes, stays and leaves, every 2.2 seconds.
    private static func magnification(_ effect: HoverEffect, nowMs: Double) -> Double {
        guard effect == .grow || effect == .spring else { return 1 }
        let u = nowMs.mod(2200) / 2200, since = u - 0.12
        if u >= 0.72 { return 1 + 0.28 * max(0, 1 - (u - 0.72) * 9) }
        if since <= 0 { return 1 }
        return 1 + 0.28 * (effect == .grow ? 1 - pow(1 - min(1, since * 9), 3) : 1 - exp(-since * 13) * cos(since * 46))
    }

    private static func pen(_ width: Double, magnification k: Double = 1) -> Pen {
        Pen(NotchGeometry(screenWidth: width, width: 46 * k, height: 14 * k, radius: 5 * k, fillet: 3), scale: scale)
    }
}
