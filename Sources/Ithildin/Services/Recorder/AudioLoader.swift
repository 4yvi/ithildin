import AVFoundation

/// Reads a track as 16 kHz mono, which is what Whisper listens to.
enum AudioLoader {
    enum Problem: Error { case unsupported }

    static func samples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url), source = file.processingFormat
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: source, to: format),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 32_768),
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_384)
        else { throw Problem.unsupported }
        var samples: [Float] = []
        samples.reserveCapacity(Int(Double(file.length) / source.sampleRate * 16_000))
        while true {
            var problem: NSError?
            let status = converter.convert(to: out, error: &problem) { _, state in
                // What a crash has cut off ends the track, but does not lose it.
                let isThere = (try? file.read(into: input, frameCount: 32_768)) != nil && input.frameLength > 0
                state.pointee = isThere ? .haveData : .endOfStream
                return isThere ? input : nil
            }
            if status == .error { throw problem ?? Problem.unsupported }
            if let data = out.floatChannelData?[0] { samples.append(contentsOf: UnsafeBufferPointer(start: data, count: Int(out.frameLength))) }
            if status == .endOfStream { return samples }
        }
    }
}
