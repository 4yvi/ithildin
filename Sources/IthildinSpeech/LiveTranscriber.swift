import Darwin
import Foundation
import SpeechCore

/// The frames of the app. They are taken out of the pipe at once, whatever the model is doing.
final class LiveInbox: @unchecked Sendable {
    private let lock = NSCondition()
    private var queue = LiveQueue()

    /// The end of the input is the end of the app or of its interest: nothing is worth finishing then.
    func listen() {
        Thread.detachNewThread {
            do {
                while let frame = try LiveFrame(Self.read) {
                    self.lock.withLock {
                        self.queue.add(frame)
                        self.lock.signal()
                    }
                }
            } catch { Surroundings.leave(Surroundings.Exit.failed, "the sound comes damaged") }
            _exit(0)
        }
    }

    /// Waits until there is a frame.
    func next() -> (frame: LiveFrame, dropped: [(stream: Int, seconds: Double)]) {
        lock.withLock {
            while true {
                if let frame = queue.next() { return (frame, queue.takeDropped()) }
                lock.wait()
            }
        }
    }

    private static func read(_ count: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: count), filled = 0
        while filled < count {
            let more = bytes.withUnsafeMutableBytes { Darwin.read(STDIN_FILENO, $0.baseAddress! + filled, count - filled) }
            if more == 0 || more < 0 && errno != EINTR { return nil }
            filled += max(0, more)
        }
        return bytes
    }
}

/// Writes down a conversation while it goes on. One model for both sides, a detector for each.
final class LiveTranscriber {
    private let model: GigaModel
    private let detectors: [SpeechDetector]
    private var tracks = [LiveTrack](repeating: LiveTrack(), count: LiveFrame.streams)

    init(_ files: GigaFiles, threads: Int) throws {
        let runtime = try OnnxRuntime()
        model = try GigaModel(files, threads: threads, runtime)
        detectors = try tracks.map { _ in try SpeechDetector(files.detector, runtime) }
        // The first run takes longer than the others.
        _ = try model.phrase([Float](repeating: 0, count: LiveFrame.sampleRate))
    }

    func run(_ inbox: LiveInbox, report: (SpeechReport) throws -> Void) throws -> Never {
        try report(.ready)
        while true {
            try autoreleasepool {
                let (frame, dropped) = inbox.next()
                for (stream, seconds) in dropped { try report(.lag(track: stream, dropped: seconds)) }
                for event in try events(frame) { try report(tell(event, frame.stream)) }
            }
        }
    }

    private func events(_ frame: LiveFrame) throws -> [LiveTrack.Event] {
        let detector = detectors[frame.stream]
        var events: [LiveTrack.Event] = []
        if frame.kind != .audio || tracks[frame.stream].goesBack(to: frame.start) {
            events = frame.kind == .reset ? [.quiet] : try tracks[frame.stream].finish(probability: detector.probability)
            tracks[frame.stream] = LiveTrack()
            try detector.reset()
        }
        if frame.kind != .audio { return events }
        return try events + tracks[frame.stream].add(frame.samples, start: frame.start, probability: detector.probability)
    }

    private func tell(_ event: LiveTrack.Event, _ stream: Int) throws -> SpeechReport {
        switch event {
        case .speech(let start): return .speech(track: stream, start: start)
        case .quiet: return .quiet(track: stream)
        case .piece(let samples, let start):
            guard let phrase = try model.phrase(samples) else { return .quiet(track: stream) }
            return .phrase(track: stream, start: start + phrase.start, end: start + phrase.end, text: phrase.text, asked: phrase.asked.map { start + $0 })
        }
    }
}
