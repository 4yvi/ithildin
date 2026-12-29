import Foundation
import SpeechCore

/// Transcribes tracks one after another. All memory of the models goes away together with the process.
final class GigaTranscriber {
    private let model: GigaModel
    private let detector: SpeechDetector

    init(_ files: GigaFiles, threads: Int) throws {
        let runtime = try OnnxRuntime()
        model = try GigaModel(files, threads: threads, runtime)
        detector = try SpeechDetector(files.detector, runtime)
    }

    /// `report` gets the phrases as they are found, and how far it is over all tracks whenever that is another number.
    func transcribe(_ tracks: [URL], report: (SpeechReport) throws -> Void) throws {
        let durations = try tracks.map { try AudioReader($0).duration }, all = max(durations.reduce(0, +), 1)
        var before = 0.0, told = 0
        for (index, track) in tracks.enumerated() {
            // The files are read through Objective-C.
            try autoreleasepool {
                let chunks = try SpeechChunks(track, detector)
                while let chunk = try chunks.next() {
                    if let phrase = try phrase(chunk, track: index) { try report(phrase) }
                    let percent = min(100, Int((before + min(chunks.seconds, durations[index])) * 100 / all))
                    if percent > told { try report(.progress(percent: percent)) }
                    told = max(told, percent)
                }
            }
            before += durations[index]
        }
    }

    private func phrase(_ chunk: SpeechChunk, track: Int) throws -> SpeechReport? {
        let tokens = try model.tokens(chunk.samples), text = model.vocabulary.text(tokens.map(\.id))
        guard let first = tokens.first, let last = tokens.last, !text.isEmpty else { return nil }
        let start = Double(chunk.start) / Double(AudioReader.sampleRate), frame = GigaModel.frameDuration
        return .phrase(track: track, start: start + Double(first.frame) * frame, end: start + Double(last.frame + 1) * frame, text: text)
    }
}
