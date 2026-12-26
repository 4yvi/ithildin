import Foundation
import IthildinKit

/// The still part of the light: the line around the notch and its glow. It is painted again only when it changes,
/// its brightness is the opacity of the layer.
public struct Contour: Equatable, Sendable {
    public var geometry: NotchGeometry
    public var colors: [RGBA]
    /// How far along the path it goes.
    public var end: Double
    /// Dies away towards the end, or goes on to the edge of the screen.
    public var fades: Bool
    public var thickness, glow: Double
    /// How much of it is there while it spreads from the middle.
    public var spread = 1.0
    /// While a longer light takes the place of the outline at rest, or gives it back: how much of that outline is left,
    /// and where it ends.
    public var rest = 0.0
    public var restEnd = 0.0

    private static let glowPasses: [(width: Double, alpha: Double)] =
        [(24, 0.02), (19, 0.025), (15, 0.03), (11, 0.04), (8, 0.05), (5, 0.09), (3, 0.14)]

    /// The glow, then the shape of the notch over it, then the line.
    public func primitives(level: Double = 1) -> [Primitive] {
        var pen = pen
        for pass in Self.glowPasses { stroke(&pen, width: pass.width, alpha: pass.alpha * level * glow) }
        let under = pen.list
        pen = self.pen
        stroke(&pen, width: thickness, alpha: level)
        return under + [.island(geometry)] + pen.list
    }

    private var pen: Pen {
        var pen = Pen(geometry)
        pen.spread = Pen.Spread(spread, end: far)
        return pen
    }

    private var far: Double { rest > 0 ? max(end, restEnd) : end }

    /// How bright it is beyond the notch, `u` of the way to `far`.
    private func tail(_ u: Double) -> Double {
        if rest <= 0 { return fades ? 1 - u : 0.8 }
        func fading(_ end: Double) -> Double { max(0, 1 - u * (far - geometry.contour) / max(1, end - geometry.contour)) }
        let own = fades ? fading(end) : 0.8
        return own + (fading(restEnd) - own) * rest
    }

    private func stroke(_ pen: inout Pen, width: Double, alpha: Double) {
        let count = Double(colors.count), contour = geometry.contour
        for index in colors.indices {
            let from = contour * Double(index) / count, to = contour * Double(index + 1) / count + 0.5
            pen.bar(from, to, y: 0, width: width, colors[colors.count - 1 - index], alpha)
        }
        let parts = fades || rest > 0 ? 22 : 1, end = far
        for index in 0..<parts {
            let u = Double(index) / Double(parts), next = Double(index + 1) / Double(parts)
            let from = contour + (end - contour) * u, to = contour + (end - contour) * next + 0.3
            pen.bar(from, to, y: 0, width: width, colors.cycled(0), alpha * tail(u))
        }
    }
}

/// The brightness of the contour over time. Everything here repeats, so the system can play it alone.
public struct Level: Equatable, Sendable {
    public enum Curve: Equatable, Sendable {
        case steady(Double)
        case blink
        /// Recording: slow and never dark.
        case breath
        /// The "breath" work effect at a speed.
        case workBreath(speed: Double)

        /// Without a work effect.
        init(_ motion: Motion) {
            self = switch motion {
            case .run: .steady(0.42)
            case .breath: .breath
            case .blink: .blink
            case .calm: .steady(0.7)
            case .steady: .steady(1)
            case .idle: .steady(0)
            }
        }

        init(_ work: WorkEffect, speed: Double) { self = work == .breath ? .workBreath(speed: speed) : .steady(work.level(ms: 0)) }
    }

    public var curve: Curve
    /// Never darker than this.
    public var floor: Double

    public init(_ curve: Curve, floor: Double = 0) {
        self.curve = curve
        self.floor = floor
    }

    public func value(ms: Double) -> Double {
        let value = switch curve {
        case .steady(let level): level
        case .blink: (ms / 260).floorInt % 3 != 0 ? 1 : 0.3
        case .breath: 0.62 + 0.38 * sin(ms / 480)
        case .workBreath(let speed): WorkEffect.breath.level(ms: ms * speed)
        }
        return max(value, floor)
    }

    /// Nil when the level does not change.
    public var periodMs: Double? {
        switch curve {
        case .steady: nil
        case .blink: 780
        case .breath: 2 * .pi * 480
        case .workBreath(let speed): 2 * .pi * 520 / speed
        }
    }
}

public struct LightFrame: Equatable, Sendable {
    public var geometry: NotchGeometry
    public var shades: [Primitive] = []
    /// Nil when the notch is dark.
    public var contour: Contour?
    public var level = Level(.steady(0))
    /// A burst has just lit the contour up and it is cooling down: the level is new on every frame.
    public var isLevelChanging = false
    /// Everything that moves, over the contour.
    public var moving: [Primitive] = []
    /// False when the picture stays as it is, apart from the level.
    public var needsNextFrame = false
    /// Only the work effect moves. It does not depend on anything but the time, so it can be painted ahead.
    public var isLoop = false

    /// The whole picture as one list.
    public func flattened(ms: Double) -> [Primitive] {
        shades + (contour?.primitives(level: level.value(ms: ms)) ?? [.island(geometry)]) + moving
    }
}

/// Puts the light together: the shade, the contour, the movement of work, the answer to the pointer, the bursts.
public enum LightComposer {
    public static func frame(
        _ scene: LightScene, _ settings: LightSettings, bursts: inout BurstQueue, nowMs: Double, hoverSeed: [Double] = []
    ) -> LightFrame {
        let geometry = scene.geometry, calm = settings.reduceMotion
        if calm { bursts.removeAll() }
        bursts.prune(nowMs: nowMs, speed: settings.speed)
        let active = bursts.bursts.filter { nowMs >= $0.startMs }
        let hover = scene.hover
        let motion = scene.isHidden || scene.presence <= 0 ? .idle : scene.motion
        let isRunning = motion == .run && (active.isEmpty || scene.goesOnUnderBursts), part = scene.seen * scene.presence

        var frame = LightFrame(geometry: geometry)
        frame.shades = shades(active, settings, lit: max(hover, motion == .idle ? 0 : part), nowMs: nowMs)
        frame.level = level(scene, settings, motion: motion, isRunning: isRunning, active: active, nowMs: nowMs)
        frame.isLevelChanging = heat(active, nowMs: nowMs) > 0 || [hover, scene.outline, scene.presence].contains { $0 > 0 && $0 < 1 }

        if frame.level.curve != .steady(0) || frame.level.floor > 0 {
            frame.contour = contour(scene, settings, motion: motion, isRunning: isRunning, heat: heat(active, nowMs: nowMs))
        }

        var pen = Pen(geometry)
        if isRunning {
            pen.spread = Pen.Spread(part, end: settings.reach.limit(in: geometry))
            drawWork(scene, settings, into: &pen, nowMs: nowMs)
        }
        if hover > 0 && !calm {
            let end = settings.reach == .notch ? geometry.contour : geometry.near
            pen.spread = Pen.Spread(hover, end: end)
            settings.hover.draw(
                into: &pen, ms: max(0, nowMs - scene.hoverSinceMs), pointer: scene.pointer, seed: hoverSeed, end: end
            )
        }
        pen.spread = nil
        for burst in active {
            burst.effect.draw(
                into: &pen, ms: burst.effect.visibleMs((nowMs - burst.startMs) * settings.speed), colors: burst.colors, seed: burst.seed
            )
        }
        frame.moving = pen.list
        let isWorking = !calm && isRunning && settings.work.isDrawn, isAnswering = !calm && hover > 0 && settings.hover.isDrawn
        frame.needsNextFrame = !bursts.isEmpty || isWorking || isAnswering
        frame.isLoop = bursts.isEmpty && isWorking && !isAnswering
        return frame
    }

    private static func contour(
        _ scene: LightScene, _ settings: LightSettings, motion: Motion, isRunning: Bool, heat: Double
    ) -> Contour {
        let geometry = scene.geometry, limit = settings.reach.limit(in: geometry)
        let near = settings.reach == .notch ? geometry.contour : geometry.near
        var contour = Contour(
            geometry: geometry, colors: scene.colors, end: isRunning ? limit : near, fades: !(isRunning && limit == geometry.length),
            thickness: settings.thickness, glow: settings.glow * hoverGlow(scene, settings)
        )
        if isRunning && scene.presence < 1 { (contour.rest, contour.restEnd) = (1 - scene.presence, near) }
        // The outline the pointer or the panel has brought does not have to come once more.
        let come = motion == .idle ? scene.outline : scene.outline + (scene.seen - scene.outline) * scene.presence
        if !settings.reduceMotion { contour.spread = spread(come, heat: heat) }
        return contour
    }

    /// The movement of the work effect alone, for a frame that is a loop.
    public static func loop(_ scene: LightScene, _ settings: LightSettings, nowMs: Double) -> [Primitive] {
        var pen = Pen(scene.geometry)
        drawWork(scene, settings, into: &pen, nowMs: nowMs)
        return pen.list
    }

    private static func drawWork(_ scene: LightScene, _ settings: LightSettings, into pen: inout Pen, nowMs: Double) {
        let ms = settings.reduceMotion ? 900 : nowMs * settings.speed
        let context = WorkContext(
            limit: settings.reach.limit(in: pen.geometry), thickness: settings.thickness, glow: settings.glow * hoverGlow(scene, settings),
            progress: scene.progress ?? (settings.reduceMotion ? 0.5 : WorkContext.swinging(ms: ms))
        )
        settings.work.draw(into: &pen, ms: ms, colors: scene.colors, context: context)
    }

    private static func hoverGlow(_ scene: LightScene, _ settings: LightSettings) -> Double {
        settings.hover == .glow ? 1 + 1.6 * scene.hover : 1
    }

    private static func shades(
        _ active: [Burst], _ settings: LightSettings, lit: Double, nowMs: Double
    ) -> [Primitive] {
        if !settings.hasShade { return [] }
        if active.isEmpty { return lit > 0 ? [.shade(height: 16, topAlpha: 0.6, alpha: lit)] : [] }
        let rise = active.map { (nowMs - $0.startMs) / 150 }.max() ?? 0
        let fall = active.map { ($0.effect.durationMs - (nowMs - $0.startMs) * settings.speed) / 400 }.max() ?? 0
        // The veil comes with the first burst and leaves with the last.
        return [.shade(height: 48, topAlpha: 0.75, alpha: max(0, min(1, rise)) * min(1, fall))]
    }

    /// A burst lights the whole contour up, and it cools down.
    private static func heat(_ active: [Burst], nowMs: Double) -> Double {
        active.map { 1 - (nowMs - $0.startMs) / 600 }.reduce(0, max)
    }

    /// The light of a burst is everywhere, the other one only as far as it has come. The brighter of them has more say,
    /// so that the contour does not jump when one of them begins or ends.
    private static func spread(_ part: Double, heat: Double) -> Double {
        heat > 0 ? part + (1 - part) * heat / (heat + part) : part
    }

    private static func level(
        _ scene: LightScene, _ settings: LightSettings, motion: Motion, isRunning: Bool, active: [Burst], nowMs: Double
    ) -> Level {
        var floor = heat(active, nowMs: nowMs)
        floor = max(floor, scene.hover * (settings.hover.dimsOutline ? 0.45 : 0.9))
        let rest = 0.45 * scene.outline
        if motion == .idle { floor = max(floor, rest) }
        if settings.reduceMotion { return Level(.steady(max(motion == .idle ? 0 : 0.8, floor))) }
        let curve = isRunning ? Level.Curve(settings.work, speed: settings.speed) : Level.Curve(motion)
        if motion != .idle && scene.presence < 1 {
            return Level(.steady(max(floor, rest + (Level(curve).value(ms: nowMs) - rest) * scene.presence)))
        }
        if case .steady(let value) = curve { return Level(.steady(max(value, floor))) }
        return Level(curve, floor: floor)
    }
}
