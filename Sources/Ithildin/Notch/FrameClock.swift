import AppKit

/// Ticks with the screen, only while someone needs it.
@MainActor
final class FrameClock: NSObject {
    var onTick: (Double) -> Void = { _ in }
    /// Every tick, for `--bench`.
    private(set) var ticks = 0
    private(set) var missed = 0
    private var link: CADisplayLink?
    private var last: Double?

    static var nowMs: Double { CACurrentMediaTime() * 1000 }
    static let rate = 60.0

    init(view: NSView) {
        super.init()
        let link = view.displayLink(target: self, selector: #selector(tick))
        let rate = Float(Self.rate)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    var isRunning: Bool {
        get { link?.isPaused == false }
        set {
            if newValue == isRunning { return }
            last = nil
            link?.isPaused = !newValue
        }
    }

    func invalidate() {
        link?.invalidate()
        link = nil
    }

    func resetCounters() {
        ticks = 0
        missed = 0
    }

    @objc private func tick(_ link: CADisplayLink) {
        // Counted by the time of painting: a late callback is a frame nobody has seen.
        let now = CACurrentMediaTime()
        if let last { missed += max(0, Int(((link.timestamp - last) * Self.rate).rounded()) - 1) }
        last = link.timestamp
        ticks += 1
        onTick(now * 1000)
    }
}
