import Foundation
import PixelCore

/// Asks how loud the voices are while a recording is seen. Tells only about new pictures, so silence costs no drawing.
@MainActor
final class VoiceBeat {
    nonisolated static let interval = 1.0 / 12

    var listen: () -> Voices = { Voices() }
    var onPicture: (VoicePicture) -> Void = { _ in }
    private(set) var picture = VoicePicture.rest
    private var meter = VoiceMeter()
    private var timer: Timer?

    var isRunning: Bool {
        get { timer != nil }
        set {
            if newValue == isRunning { return }
            timer?.invalidate()
            timer = nil
            meter = VoiceMeter()
            show(meter.picture)
            if !newValue { return }
            // Whatever has gathered while nobody looked.
            _ = listen()
            let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.beat(nowMs: FrameClock.nowMs) }
            }
            timer.tolerance = 0.01
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    func beat(nowMs: Double) {
        meter.hear(listen(), nowMs: nowMs)
        show(meter.picture)
    }

    private func show(_ new: VoicePicture) {
        if new == picture { return }
        picture = new
        onPicture(new)
    }
}
