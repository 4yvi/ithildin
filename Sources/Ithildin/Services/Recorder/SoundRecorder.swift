import AppKit
import AVFoundation
import CoreMedia
import RecorderCore
import ScreenCaptureKit

/// What happens to a recording while it runs.
enum SoundEvent: Equatable, Sendable {
    /// No sound comes in from one side. It is being looked for, and the other one goes on.
    case lost(SoundSide), back(SoundSide)
    /// The owner has ended it in the menu of the system.
    case stoppedByOwner
    /// The disk is full or the file is gone. Nothing more can be kept.
    case cannotWrite
}

enum SoundSide: Sendable { case microphone, call }

/// Records the two tracks of one meeting. One object is good for one recording.
protocol SoundRecording: AnyObject, Sendable {
    /// Returns as soon as the microphone is on. The sound of the call comes a moment later. `onEvent` comes on any thread.
    func start(in folder: URL, onEvent: @escaping @Sendable (SoundEvent) -> Void) async throws
    /// The files are closed when this returns.
    func stop() async
    /// The same at once, when the app quits.
    func stopNow()
}

/// The microphone and the sound of the Mac as separate files, so that it is always known who speaks.
final class SoundRecorder: SoundRecording {
    private let microphone = MicrophoneTrack(), system = SystemTrack()

    func start(in folder: URL, onEvent: @escaping @Sendable (SoundEvent) -> Void) async throws {
        let began = ProcessInfo.processInfo.systemUptime
        do {
            try microphone.start(to: folder.appendingPathComponent(SessionNaming.micTrack), began: began, onEvent: onEvent)
            try system.start(to: folder.appendingPathComponent(SessionNaming.systemTrack), began: began, onEvent: onEvent)
        } catch {
            await stop()
            throw error
        }
    }

    func stop() async {
        microphone.stop()
        await system.stop()
    }

    func stopNow() {
        microphone.stop()
        system.close()
    }
}

/// The microphone the system has chosen. When that changes in the middle of a call, the new one goes on in the same file.
private final class MicrophoneTrack: @unchecked Sendable {
    enum Problem: LocalizedError {
        case none
        var errorDescription: String? { "No microphone" }
    }

    /// A microphone always hands over something, silence too.
    private static let longestSilence = 5.0
    /// Headphones need a moment. A shorter gap is not worth a word.
    private static let quietTries = 2

    private let queue = DispatchQueue(label: "ithildin.microphone")
    private var engine: AVAudioEngine?
    private var writer: TrackWriter?
    private var observer: (any NSObjectProtocol)?
    private var watch: (any DispatchSourceTimer)?
    private var began = 0.0
    private var onEvent: @Sendable (SoundEvent) -> Void = { _ in }
    private var plan = RetryPlan(limit: nil)
    private var isWaiting = false, isLost = false
    /// It is heard, but in a format nobody knows.
    private var isUnclear = false
    private var listensSince = 0.0
    private let lastSound = Moment()

    /// Written by the thread of the sound, read by the watch.
    private final class Moment: @unchecked Sendable {
        private let lock = NSLock()
        private var time = 0.0
        var value: Double {
            get { lock.withLock { time } }
            set { lock.withLock { time = newValue } }
        }
    }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    func start(to url: URL, began: Double, onEvent: @escaping @Sendable (SoundEvent) -> Void) throws {
        try queue.sync {
            self.began = began
            self.onEvent = onEvent
            writer = try TrackWriter(url: url, channels: 1, bitRate: 64_000) { [weak self] in self?.told($0) }
            try listen()
            let watch = DispatchSource.makeTimerSource(queue: queue)
            watch.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
            watch.setEventHandler { [weak self] in self?.look() }
            watch.resume()
            self.watch = watch
        }
    }

    func stop() {
        queue.sync {
            watch?.cancel()
            watch = nil
            silence()
            writer?.finish()
            writer = nil
        }
    }

    private func listen() throws {
        silence()
        guard let writer else { return }
        let engine = AVAudioEngine(), format = engine.inputNode.outputFormat(forBus: 0), began = began, lastSound = lastSound
        // A Mac without a microphone. A tap on nothing would bring the app down.
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Problem.none }
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            let now = Self.now
            lastSound.value = now
            writer.append(buffer, end: now - began)
        }
        self.engine = engine
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            // Not from inside of the notification: the engine must not be let go there.
            guard let self else { return }
            queue.async { self.listenAgain() }
        }
        listensSince = Self.now
        do { try engine.start() } catch {
            silence()
            throw error
        }
    }

    /// Once a second: whether sound still comes. The engine may keep still without a word.
    private func look() {
        guard writer != nil, !isWaiting, engine != nil else { return }
        let last = max(listensSince, lastSound.value)
        if Self.now - last > Self.longestSilence { return giveUp("nothing comes from it") }
        if last == listensSince { return }
        plan.works(at: Self.now)
        setLost(isUnclear)
    }

    private func setLost(_ now: Bool) {
        if isLost == now { return }
        isLost = now
        onEvent(now ? .lost(.microphone) : .back(.microphone))
    }

    private func told(_ trouble: TrackWriter.Trouble) {
        queue.async {
            if trouble == .cannotWrite { return self.onEvent(.cannotWrite) }
            self.isUnclear = trouble == .notUnderstood
            if self.isUnclear { self.setLost(true) }
        }
    }

    private func listenAgain() {
        // A pause that is running already ends by itself.
        guard writer != nil, !isWaiting else { return }
        do { try listen() } catch { giveUp(error.localizedDescription) }
    }

    /// Until the next try. There is always one, however long the microphone is away.
    private func giveUp(_ why: String) {
        silence()
        NSLog("Ithildin has lost the microphone: %@", why)
        guard let pause = plan.pause(at: Self.now) else { return }
        if plan.failures > Self.quietTries { setLost(true) }
        isWaiting = true
        queue.asyncAfter(deadline: .now() + pause) { [weak self] in
            self?.isWaiting = false
            self?.listenAgain()
        }
    }

    private func silence() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }
}

/// Everything the Mac plays, but not this app. macOS hands it over together with the screen; the pictures are not taken.
final class SystemTrack: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    enum Problem: LocalizedError {
        case noDisplay
        var errorDescription: String? { "No display" }
    }

    private let queue = DispatchQueue(label: "ithildin.system-sound")
    private var stream: SCStream?
    private var display: CGDirectDisplayID?
    private var writer: TrackWriter?
    private var began = 0.0
    private var onEvent: @Sendable (SoundEvent) -> Void = { _ in }
    private var plan = RetryPlan(limit: 3)
    private var isOpening = false, isWaiting = false, isLost = false, isUnclear = false
    /// It has ended before it was known here that it had begun.
    private var early: (stream: ObjectIdentifier, error: any Error)?

    /// On its way to the queue. Nobody else has it.
    private struct Opened: @unchecked Sendable {
        var stream: SCStream, display: CGDirectDisplayID
    }
    private var observers: [(NotificationCenter, any NSObjectProtocol)] = []

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    func start(to url: URL, began: Double, onEvent: @escaping @Sendable (SoundEvent) -> Void) throws {
        try queue.sync {
            self.began = began
            self.onEvent = onEvent
            writer = try TrackWriter(url: url, channels: 2, bitRate: 96_000) { [weak self] in self?.told($0) }
            // A screen has come or gone, or the Mac has slept: what has been given up may work again.
            observe(.default, NSApplication.didChangeScreenParametersNotification)
            observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification)
            open()
        }
    }

    func stop() async {
        let old = queue.sync { stream.map { Opened(stream: $0, display: display ?? 0) } }
        // This may hang. The file must be closed all the same.
        if let old { await Self.wait(atMost: 3) { try? await old.stream.stopCapture() } }
        close()
    }

    /// Goes on when the work is done or the time is over, whatever comes first.
    static func wait(atMost seconds: Double, for work: @escaping @Sendable () async -> Void) async {
        let (ends, end) = AsyncStream.makeStream(of: Void.self)
        Task {
            await work()
            end.finish()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { end.finish() }
        for await _ in ends {}
    }

    func close() {
        queue.sync {
            for (center, observer) in observers { center.removeObserver(observer) }
            observers = []
            stream = nil
            writer?.finish()
            writer = nil
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }
            queue.async { self.placeChanged() }
        }))
    }

    private func placeChanged() {
        plan.reset()
        // The stream hangs on one screen. It does not always say so when that one is gone.
        if let old = stream, let display, CGDisplayIsOnline(display) == 0 {
            stream = nil
            Task { try? await old.stopCapture() }
        }
        open()
    }

    // MARK: - The stream. Everything here runs on the queue.

    private func open() {
        guard writer != nil, stream == nil, !isOpening, !isWaiting else { return }
        isOpening = true
        Task { [weak self] in
            guard let self else { return }
            do {
                let new = try await self.begin()
                self.queue.async { self.opened(new) }
            } catch {
                self.queue.async {
                    self.isOpening = false
                    self.ended(error)
                }
            }
        }
    }

    private func begin() async throws -> Opened {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        // The one of the Mac itself stays when a cable is pulled out.
        guard let display = content.displays.first(where: { CGDisplayIsBuiltin($0.displayID) != 0 }) ?? content.displays.first
        else { throw Problem.noDisplay }
        let settings = SCStreamConfiguration()
        settings.capturesAudio = true
        settings.excludesCurrentProcessAudio = true
        settings.sampleRate = Int(TrackWriter.sampleRate)
        settings.channelCount = 2
        // As little of the picture as possible.
        (settings.width, settings.height) = (2, 2)
        settings.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: settings, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try await stream.startCapture()
        return Opened(stream: stream, display: display.displayID)
    }

    private func opened(_ new: Opened) {
        isOpening = false
        // The recording has ended in the meantime.
        guard writer != nil else {
            Task { try? await new.stream.stopCapture() }
            return
        }
        (stream, display) = (new.stream, new.display)
        defer { early = nil }
        if let early, early.stream == ObjectIdentifier(new.stream) { return ended(early.error) }
        plan.works(at: Self.now)
        setLost(isUnclear)
    }

    private func setLost(_ now: Bool) {
        if isLost == now { return }
        isLost = now
        onEvent(now ? .lost(.call) : .back(.call))
    }

    private func told(_ trouble: TrackWriter.Trouble) {
        queue.async {
            if trouble == .cannotWrite { return self.onEvent(.cannotWrite) }
            self.isUnclear = trouble == .notUnderstood
            self.setLost(self.isUnclear || self.stream == nil)
        }
    }

    private func ended(_ error: any Error) {
        guard writer != nil else { return }
        stream = nil
        if (error as? SCStreamError)?.code == .userStopped { return onEvent(.stoppedByOwner) }
        NSLog("Ithildin has lost the sound of the call: %@", error.localizedDescription)
        guard let pause = plan.pause(at: Self.now) else {
            return setLost(true)
        }
        isWaiting = true
        queue.asyncAfter(deadline: .now() + pause) { [weak self] in
            self?.isWaiting = false
            self?.open()
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sample.isValid, self.stream === stream, let writer, let buffer = Self.buffer(sample) else { return }
        writer.append(buffer, end: ProcessInfo.processInfo.systemUptime - began)
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let id = ObjectIdentifier(stream)
        queue.async {
            // Not one that has been replaced already.
            if self.stream.map(ObjectIdentifier.init) == id { self.ended(error) } else if self.isOpening { self.early = (id, error) }
        }
    }

    private static func buffer(_ sample: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = sample.formatDescription, sample.numSamples > 0 else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: description), frames = AVAudioFrameCount(sample.numSamples)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList
        )
        return status == noErr ? buffer : nil
    }
}
