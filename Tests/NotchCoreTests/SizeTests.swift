import Testing
@testable import NotchCore

private func island(_ mode: NotchMode, side: Double = 52, magnification: Double = 1) -> IslandSize {
    SizeRules.island(
        mode: mode, magnification: magnification, sideWidth: side, cameraWidth: 190, barHeight: 33, screenWidth: 1440,
        panelHeight: 117
    )
}

@Test func sizesFollowTheMode() {
    #expect(island(.shut, side: 0) == IslandSize(width: 190, height: 33, barWidth: 190, barScale: 1))
    #expect(island(.card) == IslandSize(width: 470, height: 150, barWidth: 470, barScale: 1))
    #expect(island(.full).width == 590)
    #expect(SizeRules.side(left: 20, right: 30) == 38)
}

@Test func theWholeNotchGrowsInProportion() {
    let grown = island(.shut, magnification: 1.14), rest = island(.shut)
    #expect(abs(grown.width / rest.width - 1.14) < 1e-9)
    #expect(abs(grown.height / rest.height - 1.14) < 1e-9)
    #expect(grown.barWidth == rest.barWidth && grown.barScale == 1.14)
}

/// The rest of the panel stays where it is, until the list has no more than its least height.
@Test func aLongListGivesWay() {
    func height(_ rows: Double, limit: Double) -> Double { SizeRules.listHeight(whole: rows * 34, rest: 500, limit: limit, least: 102) }
    #expect(height(3, limit: 1000) == 102 && height(13, limit: 1000) == 442)
    #expect(height(23, limit: 759.5) == 259 && height(23, limit: 550) == 102 && height(1, limit: 550) == 34)
}

@Test func curvesAreThoseOfCSS() {
    for curve in [Easing.width, .height, .spring] { #expect(curve.value(at: 0) == 0 && curve.value(at: 1) == 1) }
    // Both overshoot a little, the spring a lot.
    let peak = stride(from: 0.0, through: 1, by: 0.01).map(Easing.width.value).max() ?? 0
    #expect(peak > 1.01 && peak < 1.1)
    #expect(abs(Easing.spring.value(at: 0.24) - 1.5) < 1e-9)
    #expect(abs(Easing.spring.value(at: 0.05) - 0.275) < 1e-9)
    // cubic-bezier(.25,.1,.25,1), the "ease" of CSS, is 0.8024 in the middle.
    #expect(abs(Easing.bezier(0.25, 0.1, 0.25, 1).value(at: 0.5) - 0.8024) < 1e-3)
}

@Test func animationTurnsFromWhereItIs() {
    var animator = IslandAnimator(size: island(.shut))
    animator.move(to: island(.full), spring: false, nowMs: 1000)
    #expect(animator.isRunning(nowMs: 1359) && !animator.isRunning(nowMs: 1360))
    let middle = animator.size(nowMs: 1100)
    animator.move(to: island(.shut), spring: false, nowMs: 1100)
    #expect(animator.size(nowMs: 1100) == middle)
    #expect(animator.size(nowMs: 1460) == island(.shut))
}
