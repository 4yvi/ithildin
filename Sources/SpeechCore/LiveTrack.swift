/// One side of a live conversation: sound with the time of its clock goes in, speech comes out as soon as it is over.
public struct LiveTrack {
    public enum Event: Equatable, Sendable {
        /// Somebody has begun to speak. A piece or silence follows.
        case speech(start: Double)
        case piece(samples: [Float], start: Double)
        /// Nobody speaks, and nothing of it was worth a piece.
        case quiet
    }

    /// Buffers come a little early or late. A longer gap is one, and a longer way back is another recording.
    static let longestGap = 0.3, longestWayBack = 1.0
    /// Enough to end a phrase. The rest of a long gap does not have to be listened to.
    static let longestSilence = 1.0
    /// The end of a word may be told so much too early, and so much too late.
    public static let early = 0.7, late = 0.3

    private var cutter = SpeechCutter(isLive: true)
    /// Which moment a sample belongs to, for this one and all that follow.
    private var anchors: [(sample: Int, time: Double)] = []
    /// `speech` was told, and nothing yet of its end.
    private var isTold = false

    public init() {}

    /// Whether this sound is from long before the end of the last one. Then `finish` comes first, and the detector forgets too.
    public func goesBack(to start: Double) -> Bool { !anchors.isEmpty && start - time(of: cutter.length) < -Self.longestWayBack }

    /// `probability`: how likely this window is speech, see `SpeechCutter`.
    public mutating func add(_ samples: [Float], start: Double, probability: (ArraySlice<Float>) throws -> Double) rethrows -> [Event] {
        if samples.isEmpty { return [] }
        var events: [Event] = []
        let gap = start - (anchors.isEmpty ? start : time(of: cutter.length))
        if gap > Self.longestGap {
            let silence = [Float](repeating: 0, count: Int(min(gap, Self.longestSilence) * Double(LiveFrame.sampleRate)))
            events += try listen(silence, probability)
            anchor(at: start)
        }
        // In the middle of a phrase its time does not jump.
        if anchors.isEmpty || cutter.speechStart == nil { anchor(at: start) }
        return try events + listen(samples, probability)
    }

    /// Ends what is being said right now. Always tells that it is quiet, so whoever asks knows that this was all.
    public mutating func finish(probability: (ArraySlice<Float>) throws -> Double) rethrows -> [Event] {
        let pieces = try cutter.finish(probability: probability).map(piece)
        self = LiveTrack()
        return pieces + [.quiet]
    }

    /// All that is being said right now, and until when.
    public var open: (samples: [Float], start: Double, end: Double)? {
        cutter.open.map { ($0.samples, time(ofSpeech: $0.start), time(of: cutter.position)) }
    }

    public func hasSpeech(from start: Double, to end: Double) -> Bool {
        // After a gap a later moment may have an earlier sample.
        let low = sample(at: start), high = sample(at: end)
        return low < high && cutter.hasSpeech(in: low..<high)
    }

    /// Whether a word that ended at this moment belongs to what is being said right now. Not in its first instant: that is still
    /// the word before.
    public func isOpen(at time: Double) -> Bool { cutter.speechStart.map { time > self.time(of: $0) + 0.15 } ?? false }

    /// Whether the speaker has paused after that word, for now. The end told for it may be a little early or late.
    public func hasPause(after end: Double) -> Bool {
        pause(after: end) != nil
    }

    private func pause(after end: Double) -> Range<Int>? {
        guard isOpen(at: end), let pause = cutter.pause else { return nil }
        // One that began long after it comes after other words.
        return time(of: pause.upperBound) >= end - 0.1 && time(of: pause.lowerBound) <= end + Self.early ? pause : nil
    }

    /// Somebody else has heard that a sentence ends at `end`, and perhaps the first word after it. Nil when that has been
    /// handed out already. Without a word after it, also when nobody pauses right now: the question may still go on.
    public mutating func cut(after end: Double, before next: Double?) -> Event? {
        guard isOpen(at: end) else { return nil }
        let place: Range<Int>?
        if let next {
            // Those times are about right, not more.
            let low = min(sample(at: end - 0.1), cutter.position)
            place = cutter.quietest(in: low..<min(max(sample(at: next + 0.05), low), cutter.position))
        } else {
            place = pause(after: end)
        }
        guard let place, let chunk = cutter.cut(in: place) else { return nil }
        isTold = false
        return piece(chunk)
    }

    private mutating func listen(_ samples: [Float], _ probability: (ArraySlice<Float>) throws -> Double) rethrows -> [Event] {
        var events = try cutter.add(samples, probability: probability).map(piece)
        if !events.isEmpty { isTold = false }
        if let start = cutter.speechStart {
            if !isTold { events.append(.speech(start: time(ofSpeech: start))) }
            isTold = true
        } else {
            if isTold { events.append(.quiet) }
            isTold = false
        }
        return events
    }

    private func piece(_ chunk: SpeechChunk) -> Event { .piece(samples: chunk.samples, start: time(ofSpeech: chunk.start)) }

    private mutating func anchor(at time: Double) {
        let needed = cutter.speechStart ?? cutter.position, next = cutter.length
        while anchors.count > 1, anchors[1].sample <= needed { anchors.removeFirst() }
        if anchors.last?.sample == next { anchors.removeLast() }
        anchors.append((next, time))
    }

    /// Speech is cut out with a little air in front, and that may lie before a gap. The words do not.
    private func time(ofSpeech start: Int) -> Double {
        let air = SpeechSegmenter.padding
        return time(of: start + air) - Double(air) / Double(LiveFrame.sampleRate)
    }

    private func sample(at time: Double) -> Int {
        guard let anchor = anchors.last(where: { $0.time <= time }) ?? anchors.first else { return 0 }
        return max(anchor.sample + Int((time - anchor.time) * Double(LiveFrame.sampleRate)), 0)
    }

    private func time(of sample: Int) -> Double {
        guard let anchor = anchors.last(where: { $0.sample <= sample }) ?? anchors.first else { return 0 }
        return anchor.time + Double(sample - anchor.sample) / Double(LiveFrame.sampleRate)
    }
}
