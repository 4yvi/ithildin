import Foundation
import SpeechCore

/// Where the parts of the model lie.
struct GigaFiles {
    var encoder, decoder, joint, vocabulary: URL
    /// The graph that turns samples into mel features.
    var features: URL
    /// Silero VAD.
    var detector: URL
}

/// GigaAM v4 with punctuation: samples of one piece of speech go in, tokens come out.
final class GigaModel {
    // From the config.json of the model.
    static let encoderHiddenSize = 768, decoderHiddenSize = 320
    private static let subsampling = 4, maxTokensPerStep = 10
    /// One encoder frame in seconds. The features come every 10 ms.
    static let frameDuration = Double(subsampling) * 0.01

    let vocabulary: Vocabulary
    private let runtime: OnnxRuntime
    private let features: OnnxSession
    private let encoder: OnnxSession
    private let transducer: GigaTransducer
    private let decoder: TransducerDecoder

    /// `threads` are for the encoder. The other networks are too small to gain from them.
    init(_ files: GigaFiles, threads: Int, _ runtime: OnnxRuntime) throws {
        self.runtime = runtime
        vocabulary = try Vocabulary(String(contentsOf: files.vocabulary, encoding: .utf8))
        features = try OnnxSession(
            files.features, inputs: ["waveforms", "waveforms_lens"], outputs: ["features", "features_lens"], threads: 1, runtime)
        encoder = try OnnxSession(
            files.encoder, inputs: ["audio_signal", "length"], outputs: ["encoded", "encoded_len"], threads: threads, runtime)
        transducer = try GigaTransducer(files, vocabulary: vocabulary, runtime)
        decoder = TransducerDecoder(blank: vocabulary.blank, maxTokensPerFrame: Self.maxTokensPerStep)
    }

    /// The times are seconds from the first sample.
    struct Phrase {
        var start, end: Double
        var text: String
        /// When its last question mark was heard.
        var asked: Double?
    }

    /// Nil when there are no words in it.
    func phrase(_ samples: [Float]) throws -> Phrase? {
        let tokens = try tokens(samples), text = vocabulary.text(tokens.map(\.id))
        guard let first = tokens.first, let last = tokens.last, !text.isEmpty else { return nil }
        let asked = tokens.last { vocabulary.text([$0.id]).contains("?") }
        return Phrase(
            start: Double(first.frame) * Self.frameDuration, end: Double(last.frame + 1) * Self.frameDuration, text: text,
            asked: asked.map { Double($0.frame + 1) * Self.frameDuration }
        )
    }

    private func tokens(_ samples: [Float]) throws -> [TransducerDecoder.Token] {
        let wave = try OnnxTensor(Float.self, [1, samples.count], runtime)
        let length = try OnnxTensor(Int64.self, [1], runtime)
        try wave.withElements(Float.self) { _ = $0.update(from: samples) }
        try length.withElements(Int64.self) { $0[0] = Int64(samples.count) }
        let encoded = try encoder.run(features.run([wave, length]))
        // Low precision can overestimate the length.
        let frames = try min(encoded[1].withElements(Int32.self) { Int($0[0]) }, encoded[0].shape[2])
        transducer.encoded = encoded[0]
        defer { transducer.encoded = nil }
        return try decoder.decode(frames: frames, transducer)
    }
}
