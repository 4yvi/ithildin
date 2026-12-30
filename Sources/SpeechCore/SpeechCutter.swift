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
    /// How likely each of the last windows was speech, up to `position`.
    private var heard: [Double] = []
    /// About ten seconds, and what counts as speech at all.
    private static let mostHeard = 320, speech = 0.35
    /// Windows.
    static let shortestPause = 3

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

    /// All that is being said right now.
    var open: SpeechChunk? { speechStart.map { SpeechChunk(start: $0, samples: Array(samples[max($0 - offset, 0)..<max(position - offset, $0 - offset, 0)])) } }

    /// Whether anything was said there, as far as anybody remembers.
    func hasSpeech(in range: Range<Int>) -> Bool { windows(in: range).contains { heard[$0] >= Self.speech } }

    /// The pause that goes on right now, once it is a tenth of a second long.
    var pause: Range<Int>? {
        let count = heard.reversed().prefix { $0 < Self.speech }.count
        return count >= Self.shortestPause ? begin(ofWindow: heard.count - count)..<position : nil
    }

    /// The quietest place of this range, the last of several.
    func quietest(in range: Range<Int>) -> Range<Int>? {
        let windows = windows(in: range)
        guard let lowest = windows.map({ heard[$0] }).min(), let last = windows.last(where: { heard[$0] <= lowest + 0.05 }) else { return nil }
        // Without any silence it is the moment before the next word.
        let first = lowest < Self.speech ? windows.prefix(through: last).reversed().prefix { heard[$0] <= lowest + 0.05 }.last ?? last : last
        return begin(ofWindow: first)..<begin(ofWindow: last + 1)
    }

    /// Ends what is being said in this silence.
    mutating func cut(in silence: Range<Int>) -> SpeechChunk? {
        // Not right after the last sound, but not far from it either.
        let place = silence.lowerBound + min(silence.count / 2, 4 * Self.window)
        guard let span = segmenter.cut(at: min(place, position)) else { return nil }
        defer { forget() }
        return cut([span]).first
    }

    private func begin(ofWindow index: Int) -> Int { position - (heard.count - index) * Self.window }

    private func windows(in range: Range<Int>) -> Range<Int> {
        let first = begin(ofWindow: 0), low = max(range.lowerBound - first, 0) / Self.window
        return min(low, heard.count)..<min(max((range.upperBound - first + Self.window - 1) / Self.window, low), heard.count)
    }

    private mutating func look(_ probability: (ArraySlice<Float>) throws -> Double) rethrows -> [SpeechChunk] {
        let begin = position - offset, end = min(begin + Self.window, samples.count)
        heard.append(try probability(samples[begin..<end]))
        if heard.count > Self.mostHeard { heard.removeFirst(heard.count - Self.mostHeard) }
        let spans = segmenter.process(heard[heard.count - 1], at: position)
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
