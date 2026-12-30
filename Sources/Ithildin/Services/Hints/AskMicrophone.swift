import AVFoundation
import AppKit
import CoreAudio
import HintCore
import RecorderCore

/// The microphone, open while the owner asks his question in a meeting, or outside of one for as long as the hints listen.
/// Keeps nothing. During a recording its own sound is taken instead, see `SoundTap`.
final class AskMicrophone: @unchecked Sendable {
    enum Event: Equatable, Sendable {
        case on
        /// There is none, or it has gone.
        case failed(String)
        /// The permission is missing. Nothing was asked.
        case notAllowed
        /// Of the room: it is not open now, but will be when it can.
        case silent(RoomSilence)
    }

    /// Opening headphones takes a moment, so it does not happen on the main thread.
    private let queue = DispatchQueue(label: "ithildin.hints.microphone", qos: .userInitiated)
    private let listener: SoundTap.Listener
    private let onEvent: @Sendable (Event) -> Void
    /// For hours, not for one question: it spares Bluetooth headphones, and does not give up at the first trouble.
    private let isForRoom: Bool
    private var engine: AVAudioEngine?, format: AVAudioFormat?
    private var observer: (any NSObjectProtocol)?
    /// Of the room. The one that was opened, and what may change that choice.
    private var choice: Microphones.Choice?, wakes: [(center: NotificationCenter, token: any NSObjectProtocol)] = []
    private var changes: AudioObjectPropertyListenerBlock?
    private var isOn = false, plan = RetryPlan(limit: 3)
    /// The limit counts on when the microphone was off meanwhile.
    private var limit = OpeningLimit(), withHeadphones = false

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// `listener`: gets the sound as `.me`, on the thread of the sound. `onEvent` comes on any thread.
    init(isForRoom: Bool = false, listener: @escaping SoundTap.Listener, onEvent: @escaping @Sendable (Event) -> Void) {
        (self.isForRoom, self.listener, self.onEvent) = (isForRoom, listener, onEvent)
    }

    deinit { end() }

    /// Returns at once.
    func start() { start(withHeadphones: false) }

    func start(withHeadphones: Bool) {
        queue.async { [self] in
            self.withHeadphones = withHeadphones
            if engine != nil { return onEvent(.on) }
            // Otherwise the system would show its question.
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return onEvent(.notAllowed) }
            isOn = true
            plan.reset()
            if isForRoom { watchTheMac() }
            open(isUsual: true)
        }
    }

    /// Returns when the microphone is closed.
    func stop() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.end()
                continuation.resume()
            }
        }
    }

    private func open(isUsual: Bool = false) {
        close()
        if !isForRoom { return open(nil) }
        let wanted = Microphones.forRoom(withHeadphones: withHeadphones)
        if wanted == .nothing {
            choice = wanted
            return onEvent(.silent(.headphones))
        }
        if mayOpen(isUsual: isUsual) { open(wanted) }
    }

    /// Whatever goes wrong with the sound of the Mac, the microphone does not go on and off all the time.
    private func mayOpen(isUsual: Bool = false) -> Bool {
        guard let pause = limit.pause(at: Self.now, isUsual: isUsual) else { return true }
        if pause.isNew { NSLog("Ithildin has opened the microphone too often and waits for a minute") }
        close()
        onEvent(.silent(.resting))
        queue.asyncAfter(deadline: .now() + pause.seconds) { [weak self] in
            guard let self, isOn, engine == nil, choice == nil else { return }
            open()
        }
        return false
    }

    private func open(_ wanted: Microphones.Choice?) {
        let engine = AVAudioEngine(), listener = listener
        // Before anybody asks for the format.
        if case .own(let device) = wanted {
            // Not the usual one instead: those are the headphones.
            do { try engine.inputNode.auAudioUnit.setDeviceID(device) } catch { return failed(error.localizedDescription) }
        }
        choice = wanted
        var format = engine.inputNode.outputFormat(forBus: 0)
        // It may still be the one of the usual microphone, and a tap with a wrong rate would bring the app down.
        let real = engine.inputNode.inputFormat(forBus: 0)
        if case .own = wanted, real.sampleRate != format.sampleRate { format = real }
        // A Mac without a microphone. A tap on nothing would bring the app down too.
        guard format.sampleRate > 0, format.channelCount > 0 else { return failed("No microphone") }
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in listener(.me, buffer) }
        (self.engine, self.format) = (engine, format)
        // Other headphones in the middle of the question: the new ones go on.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            // Not from inside of the notification: the engine must not be let go there.
            guard let self else { return }
            queue.async {
                guard self.engine === engine else { return }
                if self.isForRoom { self.look() } else { self.open() }
            }
        }
        do {
            try engine.start()
            plan.works(at: Self.now)
            onEvent(.on)
        } catch { failed(error.localizedDescription) }
    }

    /// Headphones that go need a moment to leave their place to another microphone.
    private func failed(_ why: String) {
        close()
        guard isForRoom, let pause = plan.pause(at: Self.now) else {
            end()
            return onEvent(.failed(why))
        }
        queue.asyncAfter(deadline: .now() + pause) { [weak self] in
            guard let self, isOn, engine == nil, choice == nil else { return }
            open()
        }
    }

    /// Something has changed: is it still the right one, and does it run? Choosing a microphone is told as a change too, so
    /// one that is right is not chosen anew.
    private func look() {
        // Without a choice another try is on its way.
        guard isOn, let choice else { return }
        let isFine = choice.isFine(for: Microphones.forRoom(withHeadphones: withHeadphones))
        guard isFine, let engine else { return isFine ? () : open() }
        if engine.isRunning { return }
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format == self.format, format.sampleRate == engine.inputNode.inputFormat(forBus: 0).sampleRate else { return open() }
        // `mayOpen` has closed it if not.
        guard mayOpen() else { return }
        do { try engine.start() } catch { failed(error.localizedDescription) }
    }

    /// After sleep, with another usual microphone, and when the lid is shut or opened: that is a change of the screens.
    private func watchTheMac() {
        unwatch()
        changes = Microphones.watch(on: queue) { [weak self] in self?.look() }
        let changes = [(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification), (.default, NSApplication.didChangeScreenParametersNotification)]
        wakes = changes.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                guard let self else { return }
                queue.async { self.look() }
            })
        }
    }

    private func unwatch() {
        wakes.forEach { $0.center.removeObserver($0.token) }
        wakes = []
        changes.map { Microphones.stopWatching(on: queue, $0) }
        changes = nil
    }

    private func end() {
        isOn = false
        unwatch()
        close()
    }

    private func close() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        (engine, choice, format) = (nil, nil, nil)
    }
}
