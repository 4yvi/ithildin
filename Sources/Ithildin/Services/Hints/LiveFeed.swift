import Accelerate
import AVFoundation
import HintCore
import SpeechCore
import Synchronization

/// Takes the sound from the threads that record it, makes it what the speech helper wants and hands it on. Everything but a
/// copy of the buffer happens on a queue of its own. What nobody takes is given up.
final class LiveFeed: Sendable {
    /// Gets a frame and says whether it has been taken. `isUrgent`: no sound, it must not get lost.
    typealias Sink = @Sendable (_ frame: Data, _ isUrgent: Bool) -> Bool

    /// Seconds of sound that may wait here.
    private static let mostWaiting = 5.0
    /// Some sources say nothing at all while nothing is to be heard. The helper has to hear the silence that ends a phrase.
    private static let shortestSilence = 0.4, beat = 0.2, longestSilence = 2.0
    /// Seconds between two complaints about lost sound.
    private static let complaintPause = 60.0

    private struct Side {
        var converter: AVAudioConverter?
        /// When the last sound has ended, and up to where the helper has heard something.
        var lastSound = 0.0, sentUntil = 0.0
        var hasSound = false
    }

    private struct Work {
        var sink: Sink?
        var sides = [Side](repeating: Side(), count: LiveFrame.streams)
        var timer: (any DispatchSourceTimer)?
        var complainedAt = -LiveFeed.complaintPause, complainedAbout = 0.0
    }

    private let queue = DispatchQueue(label: "ithildin.hints.feed", qos: .userInitiated)
    /// Touched only on the queue.
    private nonisolated(unsafe) var work = Work()
    private let isOpen = Atomic(false)
    private let waiting = Atomic(0), lost = Atomic(0)
    private let began = ProcessInfo.processInfo.systemUptime

    /// Seconds since this feed was made. All times of what is heard are counted like this.
    var now: Double { ProcessInfo.processInfo.systemUptime - began }

    /// Seconds of sound that were given up.
    var dropped: Double { Double(lost.load(ordering: .relaxed)) / 1_000_000 }

    /// From now on the sound goes there. A helper that takes the place of another one hears nothing of what was before.
    func open(_ sink: @escaping Sink) {
        queue.async { [self] in
            work.timer?.cancel()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + Self.beat, repeating: Self.beat, leeway: .milliseconds(50))
            timer.setEventHandler { [weak self] in self?.beat() }
            timer.resume()
            (work.sink, work.timer, work.sides) = (sink, timer, Work().sides)
        }
        isOpen.store(true, ordering: .releasing)
    }

    func close() {
        isOpen.store(false, ordering: .releasing)
        queue.async { [self] in
            work.timer?.cancel()
            (work.sink, work.timer, work.sides) = (nil, nil, Work().sides)
        }
    }

    /// May be called on the thread of the sound: it copies the buffer and returns. `end`: when the last sample was heard, nil
    /// for right now.
    func offer(_ voice: Voice, _ buffer: AVAudioPCMBuffer, end: Double? = nil) {
        guard isOpen.load(ordering: .acquiring), buffer.frameLength > 0, buffer.format.sampleRate > 0 else { return }
        let end = end ?? now, rate = buffer.format.sampleRate
        let length = Int(Double(buffer.frameLength) / rate * 1_000_000)
        guard waiting.load(ordering: .relaxed) + length <= Int(Self.mostWaiting * 1_000_000), let samples = Self.mono(buffer) else {
            lost.add(length, ordering: .relaxed)
            return
        }
        waiting.add(length, ordering: .relaxed)
        queue.async { [self] in
            defer { waiting.subtract(length, ordering: .relaxed) }
            take(voice, samples, rate: rate, start: end - Double(samples.count) / rate)
        }
    }

    /// A word to the helper, after all sound that has been offered before it. `onLost`: there is nobody to hear it. For
    /// `LiveSpeech`, which knows what has to be answered then.
    func tell(_ kind: LiveFrame.Kind, _ voice: Voice, onLost: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            work.sides[voice.rawValue] = Side()
            if work.sink?(LiveFrame(kind, stream: voice.rawValue, start: now).data, true) != true { onLost() }
        }
    }

    // MARK: - On the queue

    private func take(_ voice: Voice, _ samples: [Float], rate: Double, start: Double) {
        guard work.sink != nil else { return }
        let end = start + Double(samples.count) / rate
        guard let converted = convert(voice, samples, rate: rate) else {
            lost.add(Int((end - start) * 1_000_000), ordering: .relaxed)
            return
        }
        work.sides[voice.rawValue].hasSound = true
        work.sides[voice.rawValue].lastSound = end
        send(voice, converted, start: start)
        work.sides[voice.rawValue].sentUntil = end
    }

    private func send(_ voice: Voice, _ samples: [Float], start: Double) {
        for first in stride(from: 0, to: samples.count, by: LiveFrame.mostSamples) {
            let part = Array(samples[first..<min(first + LiveFrame.mostSamples, samples.count)])
            let frame = LiveFrame(.audio, stream: voice.rawValue, start: start + Double(first) / Double(LiveFrame.sampleRate), samples: part)
            // It stands still. The time of the next frame tells the helper about the gap.
            if work.sink?(frame.data, false) != true { lost.add(Int(frame.seconds * 1_000_000), ordering: .relaxed) }
        }
    }

    private func beat() {
        let now = now
        for voice in [Voice.them, .me] {
            let side = work.sides[voice.rawValue]
            guard side.hasSound, now - side.lastSound > Self.shortestSilence, side.sentUntil - side.lastSound < Self.longestSilence else { continue }
            // The clock of the sound may be ahead of ours.
            let length = min(now - side.sentUntil, Self.longestSilence)
            guard length > 0 else { continue }
            send(voice, [Float](repeating: 0, count: Int(length * Double(LiveFrame.sampleRate))), start: side.sentUntil)
            work.sides[voice.rawValue].sentUntil += length
        }
        let dropped = dropped
        if dropped > work.complainedAbout, now - work.complainedAt >= Self.complaintPause {
            NSLog("Ithildin has not listened to %.1f seconds of sound for the hints", dropped - work.complainedAbout)
            (work.complainedAt, work.complainedAbout) = (now, dropped)
        }
    }

    private func convert(_ voice: Voice, _ samples: [Float], rate: Double) -> [Float]? {
        let target = Double(LiveFrame.sampleRate)
        if rate == target { return samples }
        if work.sides[voice.rawValue].converter?.inputFormat.sampleRate != rate {
            guard let from = Self.format(rate), let to = Self.format(target) else { return nil }
            work.sides[voice.rawValue].converter = AVAudioConverter(from: from, to: to)
        }
        guard let converter = work.sides[voice.rawValue].converter,
              let input = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: AVAudioFrameCount(Double(samples.count) * target / rate) + 1024),
              let place = input.floatChannelData?[0]
        else { return nil }
        input.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { place.update(from: $0.baseAddress!, count: $0.count) }
        // The converter asks for it right here, on this thread.
        nonisolated(unsafe) var left: AVAudioPCMBuffer? = input
        var problem: NSError?
        converter.convert(to: output, error: &problem) { _, state in
            let piece = left
            left = nil
            state.pointee = piece == nil ? .noDataNow : .haveData
            return piece
        }
        guard problem == nil, let data = output.floatChannelData?[0] else { return nil }
        return Array(UnsafeBufferPointer(start: data, count: Int(output.frameLength)))
    }

    private static func format(_ rate: Double) -> AVAudioFormat? {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)
    }

    /// The average of all channels. Nil for a format that cannot be looked into.
    private static func mono(_ buffer: AVAudioPCMBuffer) -> [Float]? {
        guard let data = buffer.floatChannelData else { return nil }
        let frames = vDSP_Length(buffer.frameLength), channels = Int(buffer.format.channelCount), isInterleaved = buffer.format.isInterleaved
        var part = 1 / Float(channels), mono = [Float](repeating: 0, count: Int(frames))
        mono.withUnsafeMutableBufferPointer { sum in
            guard let sum = sum.baseAddress else { return }
            for channel in 0..<channels {
                let source = isInterleaved ? data[0] + channel : data[channel]
                vDSP_vsma(source, isInterleaved ? channels : 1, &part, sum, 1, sum, 1, frames)
            }
        }
        return mono
    }
}
