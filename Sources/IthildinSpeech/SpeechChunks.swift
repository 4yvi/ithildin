import Foundation
import SpeechCore

/// Reads a track and hands out its speech.
final class SpeechChunks {
    private let reader: AudioReader
    private let detector: SpeechDetector
    private var cutter = SpeechCutter()
    private var ready: [SpeechChunk] = []
    private var isOver = false

    /// How much of the track has been listened to.
    var seconds: Double { Double(cutter.position) / Double(AudioReader.sampleRate) }

    init(_ track: URL, _ detector: SpeechDetector) throws {
        reader = try AudioReader(track)
        self.detector = detector
        try detector.reset()
    }

    func next() throws -> SpeechChunk? {
        while ready.isEmpty, !isOver {
            if let more = try reader.next() {
                ready = try cutter.add(more, probability: detector.probability)
            } else {
                isOver = true
                ready = try cutter.finish(probability: detector.probability)
            }
        }
        return ready.isEmpty ? nil : ready.removeFirst()
    }
}
