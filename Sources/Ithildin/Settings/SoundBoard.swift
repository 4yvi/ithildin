import Foundation
import NotchCore
import SoundCore

/// What is being listened to on the page of the sounds. It is heard also during a call and with the sounds switched off:
/// the owner has pressed the button himself.
@MainActor @Observable
final class SoundBoard {
    struct Shown: Equatable {
        /// Nil: a sound without an action.
        var action: SoundAction?
        var pick: SoundPick
    }

    private(set) var shown = Shown(action: .ask, pick: SoundSettings().pick(.ask))
    /// Of what is shown. Empty until they are counted.
    private(set) var samples: [Float] = []
    private(set) var isLit = false
    /// All of them are being played one after another.
    private(set) var isRunning = false

    @ObservationIgnored private let player: any SoundPlaying
    @ObservationIgnored private var counting: Task<Void, Never>?
    @ObservationIgnored private var light: Task<Void, Never>?
    @ObservationIgnored private var row: Task<Void, Never>?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    /// What is heard may also be real news, and those are not ours to stop.
    @ObservationIgnored private var playsUntil = 0.0

    /// From one to the next, longer than the longest of them.
    static let step = 1.6
    /// The volume is heard when the knob rests.
    private static let rest = 0.25
    /// The part of a sound the light stays on for.
    private static let lit = 0.6

    init(player: any SoundPlaying) { self.player = player }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// Only the picture.
    func show(_ new: Shown) {
        if new == shown && !samples.isEmpty { return }
        shown = new
        counting?.cancel()
        counting = Task { [weak self] in
            let samples = await Task.detached(priority: .userInitiated) { new.pick.samples() }.value
            if !Task.isCancelled { self?.samples = samples }
        }
    }

    func play(_ new: Shown, level: Double) {
        stop()
        sound(new, level)
    }

    /// A moment later, unless something else is wanted until then.
    func playSoon(_ new: Shown, level: Double) {
        stop()
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.rest))
            if !Task.isCancelled { self?.sound(new, level) }
        }
    }

    func playAll(_ all: [Shown], level: Double) {
        stop()
        if all.isEmpty { return }
        isRunning = true
        row = Task { [weak self] in
            for one in all {
                self?.sound(one, level)
                try? await Task.sleep(for: .seconds(Self.step))
                if Task.isCancelled { return }
            }
            self?.isRunning = false
        }
    }

    func stop() {
        for task in [row, light, waiting] { task?.cancel() }
        (row, light, waiting) = (nil, nil, nil)
        (isRunning, isLit) = (false, false)
        if Self.now < playsUntil { player.stop() }
        playsUntil = 0
    }

    private func sound(_ new: Shown, _ level: Double) {
        show(new)
        player.play(new.pick, level: level)
        playsUntil = Self.now + new.pick.duration
        isLit = true
        light?.cancel()
        light = Task { [weak self] in
            try? await Task.sleep(for: .seconds(new.pick.duration * Self.lit))
            if !Task.isCancelled { self?.isLit = false }
        }
    }
}

/// What the controls of the page do. Everything that is chosen is heard at once.
extension SettingsModel {
    var sounds: SoundSettings { settings.sounds }

    private func shown(_ action: SoundAction) -> SoundBoard.Shown { SoundBoard.Shown(action: action, pick: sounds.pick(action)) }

    /// The page has been opened.
    func showSound() { board.show(shown(.ask)) }

    func listen(to action: SoundAction) { board.play(shown(action), level: sounds.level) }
    func listen(to sound: SoundID) { board.play(SoundBoard.Shown(pick: SoundPick(sound, sounds.theme)), level: sounds.level) }

    func playAllSounds() {
        if board.isRunning { return board.stop() }
        board.playAll(SoundAction.allCases.filter { sounds[$0].isOn }.map(shown), level: sounds.level)
    }

    func setSounds(isOn: Bool) {
        board.stop()
        change { $0.sounds.isOn = isOn }
    }

    func setSound(of action: SoundAction, isOn: Bool) {
        board.stop()
        change { $0.sounds[action].isOn = isOn }
    }

    func select(_ theme: SoundTheme) {
        change { $0.sounds.theme = theme }
        listen(to: .ask as SoundAction)
    }

    func select(_ sound: SoundID, for action: SoundAction) {
        change { $0.sounds[action].sound = sound }
        listen(to: action)
    }

    /// Nil: the same as the others.
    func select(_ theme: SoundTheme?, for action: SoundAction) {
        change { $0.sounds[action].theme = theme }
        listen(to: action)
    }

    func setVolume(_ volume: Double) {
        change { $0.sounds.volume = volume }
        board.playSoon(shown(.ask), level: sounds.level)
    }

    func shuffleSounds() {
        change { $0.sounds.shuffle() }
        board.stop()
        playAllSounds()
    }

    func restoreSounds() {
        board.stop()
        change { $0.sounds = SoundSettings() }
        showSound()
    }
}
