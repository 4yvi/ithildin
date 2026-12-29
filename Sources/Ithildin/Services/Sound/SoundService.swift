import AppKit
import NotchCore
import SoundCore

/// Makes a sound when something new has come up. The rules say when, the services say what.
@MainActor
final class SoundService {
    /// Record has been pressed, and the microphone waits for the sound of it. No longer than this.
    nonisolated static let longestStart = 0.5
    /// A device that is slow to wake up must not hold up the recording either.
    static let longestWait = 0.8
    /// The calendars and the folder of the recordings are read again after a change of the settings.
    private static let afterChange = 1.0

    /// The settings of the owner. They have to be passed on whenever they change.
    var settings: Settings {
        didSet {
            var old = oldValue
            old.sounds = settings.sounds
            // What a switch brings up is no news.
            if old != settings { rules.settle(at: now(), for: Self.afterChange) }
        }
    }

    /// Something has waited for its turn, and it has come: `look` is wanted.
    var onTurn: () -> Void = {}
    /// Record has been pressed. Whatever else is being listened to has to end.
    var onRecording: () -> Void = {}

    private let player: any SoundPlaying
    private let now: () -> Double
    private var rules = SoundRules()
    /// Only while a question waits.
    private(set) var turn: Timer?
    private var observers: [any NSObjectProtocol] = []

    init(player: any SoundPlaying, settings: Settings, now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        (self.player, self.settings, self.now) = (player, settings, now)
    }

    /// The app has started.
    func start() {
        rules.settle(at: now())
        observers = [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification].map { name in
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sleptOrWoke() }
            }
        }
    }

    func stop() {
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        turn?.invalidate()
        turn = nil
        player.stop()
    }

    /// The clock of the rules stands still in between, so the time begun before sleep lasts until the Mac is awake again.
    func sleptOrWoke() { rules.sleptOrWoke(at: now()) }

    /// Something has changed.
    func look(_ occasions: Set<Occasion>, isOnCall: Bool) {
        let action = rules.news(occasions, isOnCall: isOnCall, settings: settings, at: now())
        turn?.invalidate()
        turn = .once(at: rules.nextLook.map { Date().addingTimeInterval(max(0, $0 - now()) + 0.05) }) { [weak self] in self?.onTurn() }
        guard let action else { return }
        player.play(settings.sounds.pick(action), level: settings.sounds.level)
    }

    /// The recording hears nothing of this app from the system, but the microphone hears the loudspeakers. So the sound is
    /// over before the microphone is on. Without a sound there is nothing to wait for.
    func beforeRecording() async {
        onRecording()
        guard rules.recordingBegins(settings: settings, at: now()) else { return player.stop() }
        let player = player, pick = settings.sounds.pick(.recording), level = settings.sounds.level
        let isOver = await SystemTrack.wait(atMost: Self.longestWait) {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                player.play(pick, level: level, limit: Self.longestStart) { continuation.resume() }
            }
        }
        if !isOver { player.stop() }
    }
}

extension LiveServices {
    /// Everything that is on and may be heard when it comes up.
    var occasions: Set<Occasion> {
        var found: Set<Occasion> = []
        for session in claude.sessions where !session.isSilent {
            switch session.status {
            case .waiting, .question: found.insert(Occasion(.ask, .claude, of: session.id, detail: session.request?.id))
            case .done: found.insert(Occasion(.done, .claude, of: session.id))
            case .failed: found.insert(Occasion(.error, .claude, of: session.id))
            case .idle, .working: break
            }
        }
        for states in [calendar.states, recorder.states, country.states] {
            for (state, since) in states {
                guard let action = SoundAction(state), let part = state.spec.part else { continue }
                found.insert(Occasion(action, part, of: state.rawValue, detail: "\(since.timeIntervalSince1970)"))
            }
        }
        if recorder.hasFailed { found.insert(Occasion(.error, .meet)) }
        for name in recorder.failedTexts + recorder.failedAgain { found.insert(Occasion(.error, .meet, of: name)) }
        if sync.hasFailed { found.insert(Occasion(.error, .mirror)) }
        return found
    }
}
