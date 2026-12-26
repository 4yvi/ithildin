import AVFoundation
import SoundCore

/// Whatever makes a sound. The tests, the demo and the pictures have one that keeps silent.
protocol SoundPlaying: AnyObject, Sendable {
    /// Takes the place of what is being heard. `level` goes from 0 to 1. `limit`: it fades away before that many seconds
    /// are over. `done` comes once on any thread when it is over, or at once when nothing can be heard.
    func play(_ pick: SoundPick, level: Double, limit: Double?, done: @escaping @Sendable () -> Void)
    /// Also what has been asked for and has not begun yet does not begin any more.
    func stop()
}

extension SoundPlaying {
    func play(_ pick: SoundPick, level: Double) { play(pick, level: level, limit: nil) {} }
}

final class NoSound: SoundPlaying {
    func play(_ pick: SoundPick, level: Double, limit: Double?, done: @escaping @Sendable () -> Void) { done() }
    func stop() {}
}

/// Counts a sound when it is first wanted and keeps it. Nothing runs between two sounds: there is no engine, and the
/// player is let go at the end. All of it is on a queue of its own, because a device may take its time to wake up.
final class SoundPlayer: SoundPlaying, @unchecked Sendable {
    private static let fade = 0.04
    /// Listening to all of them must not fill the memory. One is about 80 KB.
    private static let mostKept = 40

    /// On its way out. It is touched only on the queue.
    private struct Fading: @unchecked Sendable { let player: AVAudioPlayer }

    private let queue = DispatchQueue(label: "ithildin.sounds", qos: .userInitiated)
    private let lock = NSLock()
    /// The last wish. An earlier one that has not begun yet is not wanted any more. Under the lock.
    private var wish = 0
    // Only on the queue.
    private var files: [SoundPick: Data] = [:]
    private var player: AVAudioPlayer?
    private var number = 0
    private var done: (@Sendable () -> Void)?

    func play(_ pick: SoundPick, level: Double, limit: Double?, done: @escaping @Sendable () -> Void) {
        let wish = newWish()
        queue.async { [self] in
            end()
            // Without a device for the sound there is nothing to say about it. Waking it up is what may take long.
            guard isWanted(wish), let player = try? AVAudioPlayer(data: file(pick)) else { return done() }
            player.volume = Float(level)
            guard player.prepareToPlay(), isWanted(wish), player.play() else { return done() }
            (self.player, self.done) = (player, done)
            let number = number
            if let limit, limit < player.duration {
                queue.asyncAfter(deadline: .now() + max(0, limit - Self.fade)) { [self] in if number == self.number { end() } }
            } else {
                queue.asyncAfter(deadline: .now() + player.duration + Self.fade) { [self] in if number == self.number { end() } }
            }
        }
    }

    func stop() {
        _ = newWish()
        queue.async { [self] in end() }
    }

    private func newWish() -> Int {
        lock.withLock {
            wish += 1
            return wish
        }
    }

    private func isWanted(_ one: Int) -> Bool { lock.withLock { one == wish } }

    /// Never in the middle of a wave: that would be a click.
    private func end() {
        number += 1
        guard let old = player else { return }
        let done = done
        (player, self.done) = (nil, nil)
        if !old.isPlaying {
            done?()
            return
        }
        old.setVolume(0, fadeDuration: Self.fade)
        let fading = Fading(player: old)
        queue.asyncAfter(deadline: .now() + Self.fade) {
            fading.player.stop()
            done?()
        }
    }

    private func file(_ pick: SoundPick) -> Data {
        if let file = files[pick] { return file }
        if files.count >= Self.mostKept { files = [:] }
        let file = Samples.wav(pick.samples())
        files[pick] = file
        return file
    }
}
