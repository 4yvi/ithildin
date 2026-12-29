import AppKit
import HintCore
import IthildinKit

/// The time a card has left: a row of dashes that goes out from the right. The system moves it, the app does nothing meanwhile.
@MainActor
final class HintTimerLayer {
    struct Look: Equatable {
        var width: Double
        var color: RGBA
        var glow: Int
        var timer: CardTimer
        var lifeSeconds: Int
        /// There is no answer yet: it blinks.
        var isWaiting: Bool
    }

    let layer = CALayer()
    private let near = CALayer(), all = CAShapeLayer(), clip = CALayer(), lit = CAShapeLayer()
    private var look: Look?

    init() {
        for layer in [layer, near, all, clip, lit] {
            layer.anchorPoint = .zero
            layer.actions = ["bounds": NSNull(), "position": NSNull(), "path": NSNull(), "fillColor": NSNull(), "opacity": NSNull(), "shadowRadius": NSNull(), "shadowOpacity": NSNull(), "shadowColor": NSNull()]
        }
        clip.masksToBounds = true
        all.fillColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 32.0 / 255)
        clip.addSublayer(lit)
        near.addSublayer(all)
        near.addSublayer(clip)
        layer.addSublayer(near)
    }

    /// How much is left, 0…1.
    static func share(_ timer: CardTimer, life: Int, now: Date) -> Double {
        if life <= 0 { return 1 }
        return switch timer {
        case .idle, .never: 1
        case .running(let end): max(0, min(1, end.timeIntervalSince(now) / Double(life)))
        case .paused(let left): max(0, min(1, left / Double(life)))
        }
    }

    func show(_ new: Look, isStill: Bool, now: Date = Date()) {
        if new == look { return }
        if look?.width != new.width { layOut(width: new.width) }
        look = new
        lit.fillColor = CGColor(srgbRed: new.color.r, green: new.color.g, blue: new.color.b, alpha: 1)
        // Like the shadows of the mock-up: a close one and a wide one around both.
        let strength = [0, 0.5, 1, 1.8][max(0, min(3, new.glow))]
        for (layer, radius, opacity) in [(near, 4.0, 1.0), (layer, 9, 0.6)] {
            layer.shadowOffset = .zero
            layer.shadowColor = lit.fillColor
            layer.shadowRadius = radius * strength
            layer.shadowOpacity = strength == 0 ? 0 : Float(opacity)
        }
        run(new, isStill: isStill, now: now)
    }

    /// The clock of the layers stands while the Mac sleeps, that of the card does not.
    func forget() { look = nil }

    private func layOut(width: Double) {
        let box = CGRect(x: 0, y: 0, width: width, height: CardMetrics.timerHeight), path = CGMutablePath()
        for x in stride(from: 0, to: width, by: CardMetrics.dash + CardMetrics.dashGap) {
            path.addRect(CGRect(x: x, y: 0, width: min(CardMetrics.dash, width - x), height: box.height))
        }
        for layer in [layer, near, all, clip, lit] { layer.bounds = box }
        (all.path, lit.path) = (path, path)
    }

    private func run(_ look: Look, isStill: Bool, now: Date) {
        let share = Self.share(look.timer, life: look.lifeSeconds, now: now), width = look.width * share
        clip.removeAnimation(forKey: "time")
        layer.removeAnimation(forKey: "wait")
        clip.bounds.size.width = width
        if case .running(let end) = look.timer {
            let left = end.timeIntervalSince(now)
            clip.bounds.size.width = 0
            if left > 0 { clip.add(Self.film(from: width, seconds: left, isStill: isStill), forKey: "time") }
        } else if look.isWaiting && !isStill {
            let blink = CAKeyframeAnimation(keyPath: "opacity")
            blink.values = [1, 0.35, 1]
            blink.timingFunctions = [CAMediaTimingFunction(name: .default), CAMediaTimingFunction(name: .default)]
            (blink.duration, blink.repeatCount) = (1.1, .infinity)
            blink.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
            layer.add(blink, forKey: "wait")
        }
    }

    /// With reduced motion it goes a step a second.
    private static func film(from width: Double, seconds: Double, isStill: Bool) -> CAAnimation {
        if isStill {
            let steps = max(1, Int(seconds.rounded(.up))), film = CAKeyframeAnimation(keyPath: "bounds.size.width")
            film.values = (0..<steps).map { width * (1 - Double($0) / Double(steps)) }
            film.keyTimes = (0...steps).map { NSNumber(value: Double($0) / Double(steps)) }
            (film.calculationMode, film.duration) = (.discrete, seconds)
            return film
        }
        let film = CABasicAnimation(keyPath: "bounds.size.width")
        (film.fromValue, film.toValue, film.duration) = (width, 0, seconds)
        film.preferredFrameRateRange = CAFrameRateRange(minimum: 6, maximum: 15, preferred: 10)
        return film
    }
}
