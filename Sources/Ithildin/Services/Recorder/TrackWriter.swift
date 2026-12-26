import AVFoundation

/// Writes one track into an AAC file, whatever format the sound comes in. The file is kept readable all the time: a crash
/// costs its last seconds, not the meeting. Its methods may be called on any thread.
final class TrackWriter: @unchecked Sendable {
    enum Problem: Error { case cannotWrite }

    static let sampleRate = 48_000.0
    /// How much a crash may cost.
    private static let fragmentSeconds = 5.0
    /// A shorter pause is only a late buffer.
    private static let longestPause = 0.5
    /// The disk may be slow for a moment, but not for ever.
    private static let mostWaiting = 600

    private let lock = NSLock()
    private let writer: AVAssetWriter, input: AVAssetWriterInput
    private let format: AVAudioFormat
    private var converter: AVAudioConverter?
    private var waiting: [CMSampleBuffer] = []
    /// What is in the file.
    private var frames: Int64 = 0
    /// Seconds that have come, with the pauses. The converter keeps a little of them until it gets more.
    private var heard = 0.0
    private var isFinished = false
    private var hasFailed = false
    /// Pieces of sound in a row that could not be understood. One may be lost in a change of the device.
    private var badPieces = 0
    private static let mostBadPieces = 10
    /// Called once, on some thread: nothing more will get into the file. What is in it already stays.
    private let onFailure: @Sendable () -> Void

    init(url: URL, channels: AVAudioChannelCount, bitRate: Int, onFailure: @escaping @Sendable () -> Void = {}) throws {
        self.onFailure = onFailure
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate, channels: channels, interleaved: true)
        else { throw Problem.cannotWrite }
        self.format = format
        writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        writer.movieFragmentInterval = CMTime(seconds: Self.fragmentSeconds, preferredTimescale: 600)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.sampleRate,
            AVNumberOfChannelsKey: Int(channels), AVEncoderBitRateKey: bitRate
        ]
        input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw Problem.cannotWrite }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Problem.cannotWrite }
        writer.startSession(atSourceTime: .zero)
    }

    /// `end` is the moment of the last sample, in seconds since the recording began. A pause in the sound becomes silence, so
    /// that both tracks keep the same time.
    func append(_ buffer: AVAudioPCMBuffer, end: Double) {
        lock.withLock {
            guard !isFinished, !hasFailed, buffer.frameLength > 0 else { return }
            let length = Double(buffer.frameLength) / buffer.format.sampleRate, pause = end - length - heard
            if pause > Self.longestPause {
                drain()
                appendSilence(Int64(pause * Self.sampleRate))
                heard += pause
            }
            convert(buffer)
            heard += length
        }
    }

    /// The file is closed when this returns.
    func finish() {
        let isLast = lock.withLock {
            if isFinished { return false }
            isFinished = true
            drain()
            flush()
            input.markAsFinished()
            return true
        }
        guard isLast, writer.status == .writing else { return }
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        _ = done.wait(timeout: .now() + 5)
    }

    // MARK: - Samples

    private func appendSilence(_ missing: Int64) {
        var left = missing
        while left > 0 {
            let length = AVAudioFrameCount(min(left, Int64(Self.sampleRate)))
            guard let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length) else { return }
            silence.frameLength = length
            if let data = silence.audioBufferList.pointee.mBuffers.mData { memset(data, 0, Int(silence.audioBufferList.pointee.mBuffers.mDataByteSize)) }
            append(silence)
            left -= Int64(length)
        }
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        guard let sample = sampleBuffer(buffer) else { return fail("cannot make a sample") }
        frames += Int64(buffer.frameLength)
        if waiting.count < Self.mostWaiting { waiting.append(sample) } else { fail("the disk is too slow") }
        flush()
    }

    private func flush() {
        while let next = waiting.first, writer.status == .writing, input.isReadyForMoreMediaData {
            input.append(next)
            waiting.removeFirst()
        }
        if writer.status == .failed { fail(writer.error?.localizedDescription ?? "unknown") }
    }

    /// Once: the sound comes ten times a second.
    private func fail(_ what: String) {
        if hasFailed { return }
        hasFailed = true
        waiting = []
        NSLog("Ithildin cannot write a track: %@", what)
        // While the file is being closed there is nobody left to tell.
        if !isFinished { onFailure() }
    }

    private func isBad(_ what: String) {
        badPieces += 1
        if badPieces >= Self.mostBadPieces { fail(what) }
    }

    /// To the rate and the channels of the file. A microphone may have more channels than one: the average of
    /// all is taken, a sum would be too loud for the file.
    private func convert(_ buffer: AVAudioPCMBuffer) {
        let source = format.channelCount == 1 && buffer.format.channelCount > 1 ? Self.mono(buffer) ?? buffer : buffer
        if converter?.inputFormat != source.format {
            drain()
            converter = AVAudioConverter(from: source.format, to: format)
        }
        run(source, frames: Double(source.frameLength) * Self.sampleRate / source.format.sampleRate)
    }

    /// Takes the rest out of the converter.
    private func drain() {
        run(nil, frames: Self.sampleRate)
        converter?.reset()
    }

    private func run(_ source: AVAudioPCMBuffer?, frames: Double) {
        if converter == nil && source == nil { return }
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames) + 4096) else {
            return isBad("the format of the sound is unknown")
        }
        var left = source
        while true {
            var problem: NSError?
            let status = converter.convert(to: out, error: &problem) { _, state in
                defer { left = nil }
                state.pointee = left != nil ? .haveData : source == nil ? .endOfStream : .noDataNow
                return left
            }
            if let problem { isBad(problem.localizedDescription) } else if out.frameLength > 0 { badPieces = 0 }
            if out.frameLength > 0 { append(out) }
            // Only a full buffer means that there is more.
            if status != .haveData || out.frameLength == 0 { return }
        }
    }

    private static func mono(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let source = buffer.floatChannelData,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate, channels: 1, interleaved: false),
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength), let target = out.floatChannelData?[0]
        else { return nil }
        out.frameLength = buffer.frameLength
        let channels = Int(buffer.format.channelCount), isInterleaved = buffer.format.isInterleaved
        for frame in 0..<Int(buffer.frameLength) {
            var sum: Float = 0
            for channel in 0..<channels { sum += isInterleaved ? source[0][frame * channels + channel] : source[channel][frame] }
            target[frame] = sum / Float(channels)
        }
        return out
    }

    private func sampleBuffer(_ buffer: AVAudioPCMBuffer) -> CMSampleBuffer? {
        let bytes = buffer.audioBufferList.pointee.mBuffers
        guard let data = bytes.mData else { return nil }
        let length = Int(buffer.frameLength) * Int(format.streamDescription.pointee.mBytesPerFrame)
        var block: CMBlockBuffer?, sample: CMSampleBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: length, blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil, offsetToData: 0, dataLength: length, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        ) == noErr, let block,
              CMBlockBufferReplaceDataBytes(with: data, blockBuffer: block, offsetIntoDestination: 0, dataLength: length) == noErr,
              CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format.formatDescription,
                sampleCount: CMItemCount(buffer.frameLength),
                presentationTimeStamp: CMTime(value: frames, timescale: CMTimeScale(Self.sampleRate)),
                packetDescriptions: nil, sampleBufferOut: &sample
              ) == noErr
        else { return nil }
        return sample
    }
}
