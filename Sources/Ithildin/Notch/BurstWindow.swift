import AppKit
import PixelCore

/// Shows the film of a new country over the menu bar, where a button has no room for it. Clicks go through it.
@MainActor
final class BurstWindow: NSPanel {
    /// `middle` is the one of the flag, `start` is in the time of the layers. Nil when nothing of it would be on the screen.
    init?(_ images: [CGImage], start: Double, middle: CGPoint, screen: CGRect, scale: Double) {
        let whole = CGRect(
            x: middle.x - FlagBurst.width / 2, y: middle.y - FlagBurst.height / 2, width: FlagBurst.width, height: FlagBurst.height
        )
        // A window stands on whole points, the flag may not. And nothing of it belongs on the screen above.
        let seen = whole.integral.intersection(screen)
        if images.isEmpty || seen.isEmpty { return nil }
        super.init(contentRect: seen, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        floatOverMenuBar()
        ignoresMouseEvents = true
        let view = NSView(frame: CGRect(origin: .zero, size: seen.size)), picture = CALayer()
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        contentView = view
        picture.contentsScale = scale
        picture.magnificationFilter = .nearest
        picture.frame = CGRect(x: whole.minX - seen.minX, y: whole.minY - seen.minY, width: whole.width, height: whole.height)
        view.layer?.addSublayer(picture)

        let film = CAKeyframeAnimation(keyPath: "contents"), count = images.count
        film.values = images
        film.keyTimes = (0...count).map { NSNumber(value: Double($0) / Double(count)) }
        film.calculationMode = .discrete
        film.duration = FlagBurst.duration
        film.beginTime = picture.convertTime(start, from: nil)
        // The first picture and the last one are whole flags.
        film.fillMode = .both
        film.isRemovedOnCompletion = false
        film.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        picture.add(film, forKey: "film")
    }

    override var canBecomeKey: Bool { false }

    /// Lets go of the pictures too.
    func end() {
        contentView = nil
        close()
    }
}
