import AVFoundation

/// Reads a track piece by piece as 16 kHz mono, so that an hour of a meeting never lies in memory.
final class AudioReader {
    enum Problem: Error { case unsupported }

    static let sampleRate = 16_000

    /// Of the whole track, in seconds.
    var duration: Double { Double(file.length) / file.fileFormat.sampleRate }

    private let file: AVAudioFile
    private let converter: AVAudioConverter
    private let input: AVAudioPCMBuffer
    private let output: AVAudioPCMBuffer
    private var isOver = false

    init(_ url: URL) throws {
        file = try AVAudioFile(forReading: url)
        let source = file.processingFormat
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Self.sampleRate), channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: source, to: format),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 32_768),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_384)
        else { throw Problem.unsupported }
        (self.converter, self.input, self.output) = (converter, input, output)
    }

    /// The next samples, or nil after the end. The buffer is only valid until the next call.
    func next() throws -> UnsafeBufferPointer<Float>? {
        while !isOver {
            var problem: NSError?
            let status = converter.convert(to: output, error: &problem) { [file, input] _, state in
                // What a crash has cut off ends the track, but does not lose it.
                let isThere = (try? file.read(into: input, frameCount: 32_768)) != nil && input.frameLength > 0
                state.pointee = isThere ? .haveData : .endOfStream
                return isThere ? input : nil
            }
            if status == .error { throw problem ?? Problem.unsupported }
            isOver = status == .endOfStream
            if output.frameLength > 0, let data = output.floatChannelData?[0] {
                return UnsafeBufferPointer(start: data, count: Int(output.frameLength))
            }
        }
        return nil
    }
}
