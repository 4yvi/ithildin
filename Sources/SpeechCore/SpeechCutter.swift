/// A piece of speech cut out of a track.
public struct SpeechChunk: Equatable, Sendable {
    /// The first sample, counted from the start of the track.
    public let start: Int
    public let samples: [Float]
}

/// Takes a track in pieces of any length and hands out its speech. Keeps only the samples that a span can still need: less
/// than half a minute.
public struct SpeechCutter {
    /// How many samples the detector looks at together.
    public static let window = 512

    private var segmenter: SpeechSegmenter
    private var samples: [Float] = []
    /// Where `samples` begins in the track.
    private var offset = 0
    /// How much of the track has been looked at. Never more than there is.
    public private(set) var position = 0

    public init(isLive: Bool = false) { segmenter = SpeechSegmenter(isLive: isLive) }

    /// All that has come of the track.
    var length: Int { offset + samples.count }
    /// Where the speech begins that is not cut out yet.
    var speechStart: Int? { segmenter.speechStart }

    /// `probability`: how likely this window is speech. Asked for every window once, in their order.
    public mutating func add(_ more: some Sequence<Float>, probability: (ArraySlice<Float>) throws -> Double) rethrows -> [SpeechChunk] {
        samples.append(contentsOf: more)
        var chunks: [SpeechChunk] = []
        while position + Self.window <= offset + samples.count { chunks += try look(probability) }
        forget()
        return chunks
    }

    /// The track is over. Its last window may be a short one.
    public mutating func finish(probability: (ArraySlice<Float>) throws -> Double) rethrows -> [SpeechChunk] {
        let length = length
        var chunks = position < length ? try look(probability) : []
        chunks += cut(segmenter.finish(length: length))
        forget()
        return chunks
    }

    private mutating func look(_ probability: (ArraySlice<Float>) throws -> Double) rethrows -> [SpeechChunk] {
        let begin = position - offset, end = min(begin + Self.window, samples.count)
        let spans = segmenter.process(try probability(samples[begin..<end]), at: position)
        position = offset + end
        return cut(spans)
    }

    private func cut(_ spans: [Range<Int>]) -> [SpeechChunk] {
        spans.map { SpeechChunk(start: $0.lowerBound, samples: Array(samples[($0.lowerBound - offset)..<($0.upperBound - offset)])) }
    }

    private mutating func forget() {
        let unneeded = segmenter.earliestNeeded(before: position) - offset
        if unneeded <= 0 { return }
        samples.removeFirst(unneeded)
        offset += unneeded
    }
}
