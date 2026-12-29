import AVFoundation

/// Writes one track into an AAC file, whatever format the sound comes in. The file is kept readable all the time: a crash
/// costs its last seconds, not the meeting. Its methods may be called on any thread.
final class TrackWriter: @unchecked Sendable {
    enum Problem: Error { case cannotWrite }

    enum Trouble: Sendable {
        /// Comes once: nothing more will get into the file. What is in it already stays.
        case cannotWrite
        /// The sound comes in a format that is unknown, and later in one that is not.
        case notUnderstood, understoodAgain
    }

    /// What waits for its place in the file. A pause is made into samples only when their turn has come.
    private enum Piece {
        case sound(CMSampleBuffer, bytes: Int)
        case silence(start: Int64, count: Int64)
    }

    static let sampleRate = 48_000.0
    /// How much a crash may cost.
    private static let fragmentSeconds = 5.0
    /// A shorter pause is only a late buffer.
    private static let longestPause = 0.5
    /// The disk may be slow for a moment, but not for ever: seconds without any progress, and bytes of sound.
    private static let longestWait = 30.0
    private static let mostWaiting = 64 << 20
    /// Hours of silence in front of the last sound take a while. This is only for a file that makes no progress worth the name.
    static let longestEnd = 120.0

    private let lock = NSLock()
    private let writer: AVAssetWriter, input: AVAssetWriterInput
    private let format: AVAudioFormat
    private var converter: AVAudioConverter?
    /// Only here something is put into the file, so the thread of the sound never waits for it.
    private let queue = DispatchQueue(label: "ithildin.track", qos: .userInitiated)
    private var waiting: [Piece] = []
    private var waitingBytes = 0
    private var isPumping = false
    private var lastProgress = 0.0
    /// What is in the file or waits for it.
    private var frames: Int64 = 0
    /// Seconds that have come, with the pauses. The converter keeps a little of them until it gets more.
    private var heard = 0.0
    private var isFinished = false
    private var hasFailed = false
    /// Pieces of sound in a row that could not be understood. One may be lost in a change of the device.
    private var badPieces = 0
    private static let mostBadPieces = 10
    /// Called on some thread.
    private let onTrouble: @Sendable (Trouble) -> Void

    init(url: URL, channels: AVAudioChannelCount, bitRate: Int, onTrouble: @escaping @Sendable (Trouble) -> Void = { _ in }) throws {
        self.onTrouble = onTrouble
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
                let count = Int64(pause * Self.sampleRate)
                put(.silence(start: frames, count: count))
                frames += count
                heard += pause
            }
            // What is lost becomes a pause.
            if convert(buffer) { heard += length }
        }
    }

    /// The file is closed when this returns. What has not reached it by then is lost.
    func finish(atMost seconds: Double = longestEnd) {
        let isLast = lock.withLock {
            if isFinished { return false }
            isFinished = true
            drain()
            return true
        }
        guard isLast else { return }
        let end = Self.now + seconds
        while queue.sync(execute: { pump() }), Self.now < end { usleep(2000) }
        queue.sync {
            lock.withLock { waiting = [] }
            if writer.status == .writing { input.markAsFinished() }
        }
        guard writer.status == .writing else { return }
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        _ = done.wait(timeout: .now() + min(5, seconds))
    }

    // MARK: - Samples

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    private func append(_ buffer: AVAudioPCMBuffer) {
        guard let sample = sampleBuffer(buffer, at: frames) else { return fail("cannot make a sample") }
        frames += Int64(buffer.frameLength)
        put(.sound(sample, bytes: sample.totalSampleSize))
    }

    private func put(_ piece: Piece) {
        if waiting.isEmpty { lastProgress = Self.now }
        if case .sound(_, let bytes) = piece { waitingBytes += bytes }
        waiting.append(piece)
        if waitingBytes > Self.mostWaiting { return fail("the disk is too slow") }
        schedule(after: 0)
    }

    private func schedule(after seconds: Double) {
        if isPumping { return }
        isPumping = true
        queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self else { return }
            lock.withLock { self.isPumping = false }
            if pump() { lock.withLock { self.schedule(after: 0.01) } }
        }
    }

    /// Writes as much as the file takes right now. True when something is left.
    private func pump() -> Bool {
        while writer.status == .writing, input.isReadyForMoreMediaData, let sample = next() { input.append(sample) }
        return lock.withLock {
            if writer.status == .failed {
                fail(writer.error?.localizedDescription ?? "unknown")
            } else if !waiting.isEmpty && Self.now - lastProgress > Self.longestWait {
                fail("the disk is too slow")
            }
            return !waiting.isEmpty
        }
    }

    /// A long pause comes in pieces of a second, each made when it is needed.
    private func next() -> CMSampleBuffer? {
        lock.withLock {
            guard let first = waiting.first else { return nil }
            lastProgress = Self.now
            switch first {
            case .sound(let sample, let bytes):
                waiting.removeFirst()
                waitingBytes -= bytes
                return sample
            case .silence(let start, let count):
                let length = min(count, Int64(Self.sampleRate))
                if length < count { waiting[0] = .silence(start: start + length, count: count - length) } else { waiting.removeFirst() }
                guard let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(length)) else { return nil }
                silence.frameLength = AVAudioFrameCount(length)
                let bytes = silence.audioBufferList.pointee.mBuffers
                if let data = bytes.mData { memset(data, 0, Int(bytes.mDataByteSize)) }
                return sampleBuffer(silence, at: start)
            }
        }
    }

    /// Once: the sound comes ten times a second.
    private func fail(_ what: String) {
        if hasFailed { return }
        hasFailed = true
        (waiting, waitingBytes) = ([], 0)
        NSLog("Ithildin cannot write a track: %@", what)
        // While the file is being closed there is nobody left to tell.
        if !isFinished { onTrouble(.cannotWrite) }
    }

    /// Only this side is concerned: the next device may speak a format that is known.
    private func isBad(_ what: String) -> Bool {
        badPieces += 1
        if badPieces == Self.mostBadPieces {
            NSLog("Ithildin does not understand the sound of a track: %@", what)
            onTrouble(.notUnderstood)
        }
        return false
    }

    private func isGood() -> Bool {
        if badPieces >= Self.mostBadPieces { onTrouble(.understoodAgain) }
        badPieces = 0
        return true
    }

    /// To the rate and the channels of the file. A microphone may have more channels than one: the average of
    /// all is taken, a sum would be too loud for the file.
    private func convert(_ buffer: AVAudioPCMBuffer) -> Bool {
        let source = format.channelCount == 1 && buffer.format.channelCount > 1 ? Self.mono(buffer) ?? buffer : buffer
        if converter?.inputFormat != source.format {
            drain()
            converter = AVAudioConverter(from: source.format, to: format)
        }
        return run(source, frames: Double(source.frameLength) * Self.sampleRate / source.format.sampleRate)
    }

    /// Takes the rest out of the converter.
    private func drain() {
        _ = run(nil, frames: Self.sampleRate)
        converter?.reset()
    }

    private func run(_ source: AVAudioPCMBuffer?, frames: Double) -> Bool {
        if converter == nil && source == nil { return true }
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames) + 4096) else {
            return source == nil || isBad("the format of the sound is unknown")
        }
        let isLast = source == nil
        // The converter asks for it right here, on this thread.
        nonisolated(unsafe) var left = source
        while true {
            var problem: NSError?
            let status = converter.convert(to: out, error: &problem) { _, state in
                let piece = left
                left = nil
                state.pointee = piece != nil ? .haveData : isLast ? .endOfStream : .noDataNow
                return piece
            }
            if let problem { return source == nil || isBad(problem.localizedDescription) }
            if out.frameLength > 0 { append(out) }
            // Only a full buffer means that there is more.
            if status != .haveData || out.frameLength == 0 { return source == nil || isGood() }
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

    private func sampleBuffer(_ buffer: AVAudioPCMBuffer, at start: Int64) -> CMSampleBuffer? {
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
                presentationTimeStamp: CMTime(value: start, timescale: CMTimeScale(Self.sampleRate)),
                packetDescriptions: nil, sampleBufferOut: &sample
              ) == noErr
        else { return nil }
        return sample
    }
}
