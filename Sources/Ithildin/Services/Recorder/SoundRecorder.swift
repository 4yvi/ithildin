import AVFoundation
import CoreMedia
import RecorderCore
import ScreenCaptureKit

/// Records the two tracks of one meeting. One object is good for one recording.
protocol SoundRecording: AnyObject, Sendable {
    func start(in folder: URL) async throws
    /// The files are closed when this returns.
    func stop() async
    /// The same at once, when the app quits.
    func stopNow()
}

/// The microphone and the sound of the Mac as separate files, so that it is always known who speaks.
final class SoundRecorder: SoundRecording {
    private let microphone = MicrophoneTrack(), system = SystemTrack()

    func start(in folder: URL) async throws {
        let began = ProcessInfo.processInfo.systemUptime
        do {
            try microphone.start(to: folder.appendingPathComponent(SessionNaming.micTrack), began: began)
            try await system.start(to: folder.appendingPathComponent(SessionNaming.systemTrack), began: began)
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

    private let queue = DispatchQueue(label: "ithildin.microphone")
    private var engine: AVAudioEngine?
    private var writer: TrackWriter?
    private var observer: (any NSObjectProtocol)?
    private var began = 0.0

    func start(to url: URL, began: Double) throws {
        try queue.sync {
            self.began = began
            writer = try TrackWriter(url: url, channels: 1, bitRate: 64_000)
            try listen()
        }
    }

    func stop() {
        queue.sync {
            silence()
            writer?.finish()
            writer = nil
        }
    }

    private func listen() throws {
        silence()
        guard let writer else { return }
        let engine = AVAudioEngine(), format = engine.inputNode.outputFormat(forBus: 0), began = began
        // A Mac without a microphone. A tap on nothing would bring the app down.
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Problem.none }
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            writer.append(buffer, end: ProcessInfo.processInfo.systemUptime - began)
        }
        self.engine = engine
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            // Not from inside of the notification: the engine must not be let go there.
            guard let self else { return }
            queue.async { self.listenAgain(tries: 5) }
        }
        try engine.start()
    }

    private func listenAgain(tries: Int) {
        guard writer != nil else { return }
        do { try listen() } catch {
            NSLog("Ithildin has lost the microphone: %@", error.localizedDescription)
            // Headphones need a moment.
            if tries > 0 { queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.listenAgain(tries: tries - 1) } }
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
private final class SystemTrack: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    enum Problem: LocalizedError {
        case noDisplay
        var errorDescription: String? { "No display" }
    }

    private let queue = DispatchQueue(label: "ithildin.system-sound")
    private var stream: SCStream?
    private var writer: TrackWriter?
    private var began = 0.0

    func start(to url: URL, began: Double) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else { throw Problem.noDisplay }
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
        try queue.sync {
            self.began = began
            self.stream = stream
            writer = try TrackWriter(url: url, channels: 2, bitRate: 96_000)
        }
        try await stream.startCapture()
    }

    func stop() async {
        let stream = queue.sync { self.stream }
        try? await stream?.stopCapture()
        close()
    }

    func close() {
        queue.sync {
            stream = nil
            writer?.finish()
            writer = nil
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sample.isValid, let writer, let buffer = Self.buffer(sample) else { return }
        writer.append(buffer, end: ProcessInfo.processInfo.systemUptime - began)
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        NSLog("Ithildin has lost the sound of the call: %@", error.localizedDescription)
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
