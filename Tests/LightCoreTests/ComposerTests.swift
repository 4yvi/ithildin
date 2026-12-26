import IthildinKit
import Testing
@testable import LightCore

private func scene(_ motion: Motion, _ change: (inout LightScene) -> Void = { _ in }) -> LightScene {
    var scene = LightScene(screenWidth: 1512, islandWidth: 265, islandHeight: 33, barHeight: 33)
    scene.motion = motion
    scene.colors = [Palette.claude]
    change(&scene)
    return scene
}

private func frame(
    _ scene: LightScene, _ settings: LightSettings = LightSettings(), bursts: BurstQueue = BurstQueue(), nowMs: Double = 10_000
) -> LightFrame {
    var bursts = bursts
    let seed = (0..<120).map { Double($0) / 120 }
    return LightComposer.frame(scene, settings, bursts: &bursts, nowMs: nowMs, hoverSeed: seed)
}

@Test func atRestThereIsOnlyTheBlackShape() {
    let rest = frame(scene(.idle))
    #expect(rest.contour == nil && rest.shades.isEmpty && rest.moving.isEmpty && !rest.needsNextFrame)
    #expect(rest.flattened(ms: 0) == [.island(rest.geometry)])
}

@Test func onlyMovingLightAsksForFrames() {
    #expect(frame(scene(.run)).needsNextFrame)
    #expect(frame(scene(.run)).isLoop)
    for motion in [Motion.blink, .calm, .breath] { #expect(!frame(scene(motion)).needsNextFrame) }
    var settings = LightSettings()
    settings.work = .breath
    // The level alone breathes, the system plays it.
    #expect(!frame(scene(.run), settings).needsNextFrame)
    #expect(frame(scene(.run), settings).level.periodMs != nil)
}

@Test func levelsFollowTheMotion() {
    #expect(frame(scene(.calm)).level.value(ms: 0) == 0.7)
    #expect(frame(scene(.run)).level.value(ms: 0) == 0.36)
    // The flashes of the last minute do not make it flicker.
    #expect([0, 300, 900].map { frame(scene(.steady)).level.value(ms: $0) } == [1, 1, 1])
    let blink = frame(scene(.blink)).level
    #expect([0, 260, 520, 780].map { blink.value(ms: $0 + 1) } == [0.3, 1, 1, 0.3])
    let breath = frame(scene(.breath)).level
    #expect(abs(breath.value(ms: 480 * .pi / 2) - 1) < 1e-9)
}

@Test func periodsRepeat() throws {
    for curve in [Level.Curve.blink, .breath, .workBreath(speed: 1.5)] {
        let level = Level(curve), period = try #require(level.periodMs)
        for ms in [10.0, 333, 700] { #expect(abs(level.value(ms: ms) - level.value(ms: ms + period)) < 1e-6) }
    }
}

@Test func pointerLightsTheNotchUp() {
    let hovered = frame(scene(.idle) { $0.isHovering = true })
    #expect(hovered.level.value(ms: 0) == 0.9)
    #expect(hovered.shades.count == 1)
    var settings = LightSettings()
    settings.hover = .follow
    let followed = frame(scene(.idle) { $0.isHovering = true }, settings)
    #expect(followed.level.value(ms: 0) == 0.45)
    #expect(followed.needsNextFrame && !followed.isLoop && !followed.moving.isEmpty)
    settings.hover = .glow
    #expect(frame(scene(.calm) { $0.isHovering = true }, settings).contour?.glow == 2.6)
}

/// The light comes softly, flows from the middle outwards, and turns back from where it is.
@Test func theAnswerToThePointerIsSoft() throws {
    var fade = HoverFade()
    fade.move(to: true, nowMs: 1000)
    let steps = stride(from: 1000.0, through: 1500, by: 1000 / 60).map { fade.value(nowMs: $0) }
    #expect(steps.first == 0 && steps.last == 1 && zip(steps, steps.dropFirst()).allSatisfy { $1 >= $0 && $1 - $0 < 0.06 })
    let turning = fade.value(nowMs: 1200)
    fade.move(to: false, nowMs: 1200)
    #expect(abs(fade.value(nowMs: 1200) - turning) < 1e-9 && fade.isRunning(nowMs: 1300))
    #expect(fade.value(nowMs: 1600) == 0 && !fade.isRunning(nowMs: 1600))

    for effect in HoverEffect.allCases {
        var settings = LightSettings()
        settings.hover = effect
        func light(_ hover: Double) -> Double {
            let list = frame(scene(.idle) { $0.hover = hover }, settings).flattened(ms: 0)
            return list.reduce(0) { sum, item in if case .stroke(_, let width, _, let alpha) = item { sum + width * alpha } else { sum } }
        }
        #expect(light(0) == 0 && light(0.02) < 0.05 * light(1), "\(effect)")
        #expect(frame(scene(.idle) { $0.hover = 0.5 }, settings).isLevelChanging)
    }
}

/// Work goes on under a full-screen app: its light comes with the pointer. An open panel keeps the outline it has got.
@Test func theLightOfAStateIsSoftToo() {
    let half = frame(scene(.run) { $0.seen = 0.5 })
    #expect(half.contour?.spread == 0.5 && !half.moving.isEmpty)
    #expect(frame(scene(.run)).contour?.spread == 1 && frame(scene(.run) { $0.seen = 0 }).contour == nil)
    let opening = frame(scene(.idle) { ($0.isOpen, $0.hover, $0.outline) = (true, 0.2, 0.6) })
    #expect(opening.contour?.spread == 0.6 && abs(opening.level.value(ms: 0) - 0.27) < 1e-9)
}

/// Work begins and ends under a resting pointer: the bright outline stays, only what is new comes and goes.
@Test(arguments: [0.0, 1]) func aStateComesAndGoesSoftly(outline: Double) throws {
    func light(_ presence: Double) -> (level: Double, spread: Double, brightness: Double) {
        let one = frame(scene(.run) { ($0.presence, $0.outline, $0.hover) = (presence, outline, outline) })
        let sum = one.flattened(ms: 10_000).reduce(0) {
            guard case .stroke(let lines, let width, _, let alpha) = $1 else { return $0 }
            return $0 + lines.reduce(0) { $0 + abs($1[0] - $1[$1.count - 2]) } * width * alpha
        }
        return (one.level.value(ms: 10_000), one.contour?.spread ?? 0, sum)
    }
    let rest = frame(scene(.idle) { ($0.outline, $0.hover) = (outline, outline) }), steps = stride(from: 0.0, through: 1, by: 0.05).map(light)
    #expect(steps[0].level == rest.level.value(ms: 10_000) && steps[0].spread == (rest.contour?.spread ?? 0))
    for (a, b) in zip(steps, steps.dropFirst()) {
        #expect(abs(b.level - a.level) < 0.05 && abs(b.spread - a.spread) < 0.06)
        #expect(abs(b.brightness - a.brightness) < 0.15 * max(steps[0].brightness, steps[20].brightness), "\(steps.map(\.brightness))")
    }
    if outline == 1 { #expect(steps.allSatisfy { $0.spread == 1 }) }
    #expect(frame(scene(.run) { $0.presence = 0.5 }).isLevelChanging && !frame(scene(.run)).isLevelChanging)
}

/// The flash that brings a state lights the outline up before the state has come: with the movement of the state.
@Test func theFirstFrameMovesLikeTheState() {
    var queue = BurstQueue()
    queue.fire(count: 1, effect: .check, colors: [Palette.red], nowMs: 9_900)
    let first = frame(scene(.run) { ($0.presence, $0.goesOnUnderBursts) = (0, true) }, bursts: queue)
    let rest = frame(scene(.idle), bursts: queue)
    #expect(first.contour != nil && first.contour != rest.contour)
}

/// A light the owner has chosen for a state that flashes again and again is seen under the flashes.
@Test func aChosenLightGoesOnUnderBursts() {
    var queue = BurstQueue(), settings = LightSettings()
    queue.fire(count: 1, effect: .check, colors: [Palette.red], nowMs: 9_500)
    let waiting = frame(scene(.run), bursts: queue), going = frame(scene(.run) { $0.goesOnUnderBursts = true }, bursts: queue)
    #expect(going.moving.count > waiting.moving.count && !going.isLoop)
    // Without a progress the meter swings, and stands in the middle for those who want less motion.
    settings.work = .meter
    func meter(_ ms: Double) -> [Primitive] { LightComposer.loop(scene(.run) { $0.progress = nil }, settings, nowMs: ms) }
    #expect(meter(1000).count < meter(5000).count && meter(6000).count > meter(11_500).count)
    settings.reduceMotion = true
    #expect(meter(1000) == meter(5000) && meter(1000).count > 10)
}

/// The pointer comes while the notch still glows after a burst: the contour gives way to the answer without a jump.
@Test func aBurstGivesWayToThePointer() throws {
    var queue = BurstQueue(), fade = HoverFade()
    queue.fire(count: 1, effect: .rays, colors: [Palette.red], nowMs: 10_000)
    fade.move(to: true, nowMs: 10_350)
    let spreads = try stride(from: 10_340.0, through: 10_820, by: 10).map { ms in
        try #require(frame(scene(.idle) { $0.hover = fade.value(nowMs: ms) }, bursts: queue, nowMs: ms).contour).spread
    }
    #expect(spreads.first == 1 && spreads.last == 1)
    #expect(zip(spreads, spreads.dropFirst()).allSatisfy { abs($1 - $0) < 0.06 }, "\(spreads)")
}

/// With the light on the notch only, the last piece of the rainbow is as bright as the others.
@Test func theRainbowGoesToTheEndOfTheNotch() {
    for width in 249...284 {
        let geometry = NotchGeometry(screenWidth: 1512, width: Double(width), height: 33, radius: 12)
        var pen = Pen(geometry)
        HoverEffect.rainbow.draw(into: &pen, ms: 900, pointer: 0, seed: [], end: geometry.contour)
        let ends = pen.list.compactMap { item -> Double? in
            if case .stroke(let lines, 2.6, _, 1) = item { lines[0].enumerated().filter { $0.offset % 2 == 0 }.map(\.element).max() } else { nil }
        }
        #expect(abs((ends.max() ?? 0) - 756 - geometry.point(at: geometry.contour, offset: 1.3).x) < 1e-6, "\(width)")
    }
}

@Test func openPanelHasAQuietContour() {
    #expect(frame(scene(.idle) { $0.isOpen = true }).level.value(ms: 0) == 0.45)
}

@Test func hiddenNotchKeepsOnlyBursts() {
    #expect(frame(scene(.breath) { $0.isHidden = true }).contour == nil)
    var queue = BurstQueue()
    queue.fire(count: 1, effect: .rays, colors: [Palette.red], nowMs: 9_700)
    #expect(!frame(scene(.breath) { $0.isHidden = true }, bursts: queue).moving.isEmpty)
}

@Test func burstsBringTheShadeAndHeat() {
    var queue = BurstQueue()
    queue.fire(count: 1, effect: .rays, colors: [Palette.red], nowMs: 10_000)
    let start = frame(scene(.run), bursts: queue, nowMs: 10_075)
    #expect(start.shades == [.shade(height: 48, topAlpha: 0.75, alpha: 0.5)])
    // Work waits until the burst is over.
    #expect(!start.isLoop && start.isLevelChanging)
    #expect(abs(start.level.value(ms: 0) - 0.875) < 1e-9)
    let end = frame(scene(.run), bursts: queue, nowMs: 10_000 + 1900 - 200)
    #expect(end.shades == [.shade(height: 48, topAlpha: 0.75, alpha: 0.5)])
    var settings = LightSettings()
    settings.hasShade = false
    #expect(frame(scene(.run), settings, bursts: queue, nowMs: 10_075).shades.isEmpty)
}

@Test func reachLimitsTheContour() throws {
    var settings = LightSettings()
    let edge = try #require(frame(scene(.run), settings).contour)
    #expect(edge.end == edge.geometry.length && !edge.fades)
    settings.reach = .near
    let near = try #require(frame(scene(.run), settings).contour)
    #expect(near.end == near.geometry.contour + 260 && near.fades)
    settings.reach = .notch
    let notch = try #require(frame(scene(.calm), settings).contour)
    #expect(notch.end == notch.geometry.contour)
}

@Test func contourIsGlowThenShapeThenLine() throws {
    let contour = try #require(frame(scene(.run) { $0.colors = [Palette.red, Palette.blue] }).contour)
    let list = contour.primitives()
    // Two colours round the notch and one stretch to the edge, seven times for the glow and once for the line.
    #expect(list.count == 3 * 7 + 1 + 3)
    #expect(list[21] == .island(contour.geometry))
}

@Test func reducedMotionStandsStill() {
    var settings = LightSettings()
    settings.reduceMotion = true
    var queue = BurstQueue()
    queue.fire(count: 2, effect: .rays, colors: [Palette.red], nowMs: 9_900)
    let work = frame(scene(.run), settings, bursts: queue)
    #expect(work.level == Level(.steady(0.8)))
    #expect(!work.needsNextFrame && !work.isLoop)
    #expect(work.moving == frame(scene(.run), settings, nowMs: 77_000).moving)
    #expect(frame(scene(.blink), settings).level == Level(.steady(0.8)))
    #expect(frame(scene(.idle), settings).contour == nil)
}

@Test func burstsQueueUp() {
    var queue = BurstQueue()
    queue.fire(count: 2, effect: .rays, colors: [Palette.red], nowMs: 1000)
    #expect(queue.bursts.map(\.startMs) == [1000, 1520])
    #expect(queue.bursts.allSatisfy { $0.seed.count == 120 })
    queue.fire(count: 3, effect: .line, colors: [Palette.red], nowMs: 2000)
    #expect(queue.bursts.map(\.startMs) == [1520, 2000, 2520, 3040])
    queue.prune(nowMs: 1520 + 1900, speed: 1)
    #expect(queue.bursts.map(\.startMs) == [2000, 2520, 3040])
    #expect(!queue.wantsAnother(nowMs: 3040 + 899, speed: 1))
    #expect(queue.wantsAnother(nowMs: 3040 + 900, speed: 1))
}
