import AVFoundation
import HintCore

/// The microphone, open only while the owner asks his question. Keeps nothing. During a recording its own sound is taken
/// instead, see `SoundTap`.
final class AskMicrophone: @unchecked Sendable {
    enum Event: Equatable, Sendable {
        case on
        /// There is none, or it has gone.
        case failed(String)
        /// The permission is missing. Nothing was asked.
        case notAllowed
    }

    /// Opening headphones takes a moment, so it does not happen on the main thread.
    private let queue = DispatchQueue(label: "ithildin.hints.microphone", qos: .userInitiated)
    private let listener: SoundTap.Listener
    private let onEvent: @Sendable (Event) -> Void
    private var engine: AVAudioEngine?
    private var observer: (any NSObjectProtocol)?

    /// `listener`: gets the sound as `.me`, on the thread of the sound. `onEvent` comes on any thread.
    init(listener: @escaping SoundTap.Listener, onEvent: @escaping @Sendable (Event) -> Void) { (self.listener, self.onEvent) = (listener, onEvent) }

    deinit { close() }

    /// Returns at once.
    func start() {
        queue.async { [self] in
            if engine != nil { return onEvent(.on) }
            // Otherwise the system would show its question.
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return onEvent(.notAllowed) }
            open()
        }
    }

    /// Returns when the microphone is closed.
    func stop() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.close()
                continuation.resume()
            }
        }
    }

    private func open() {
        close()
        let engine = AVAudioEngine(), format = engine.inputNode.outputFormat(forBus: 0), listener = listener
        // A Mac without a microphone. A tap on nothing would bring the app down.
        guard format.sampleRate > 0, format.channelCount > 0 else { return onEvent(.failed("No microphone")) }
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in listener(.me, buffer) }
        self.engine = engine
        // Other headphones in the middle of the question: the new ones go on.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            // Not from inside of the notification: the engine must not be let go there.
            guard let self else { return }
            queue.async { if self.engine === engine { self.open() } }
        }
        do {
            try engine.start()
            onEvent(.on)
        } catch {
            close()
            onEvent(.failed(error.localizedDescription))
        }
    }

    private func close() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }
}
