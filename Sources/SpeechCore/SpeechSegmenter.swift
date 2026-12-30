/// Turns speech probabilities into spans of samples. Follows the segmenter of onnx-asr (MIT) with its default settings:
/// two thresholds, a cut at the longest pause when speech goes on for too long, and a little air on both sides.
public struct SpeechSegmenter {
    /// The air on each side of the speech.
    public static let padding = 480

    struct Settings {
        var threshold = 0.5
        var silenceThreshold = 0.35
        /// All lengths are in samples at 16 kHz.
        var minSpeech = 4_000
        var maxSpeech = 320_000
        var minSilence = 1_600
        var minSplitSilence = 1_568
        var padding = SpeechSegmenter.padding
        var step = 512
        /// After so much speech a shorter silence is enough.
        var longSpeech = Int.max
        var shortSilence = Int.max
        /// What is left after a cut remembers its own pauses.
        var keepsPauses = false

        /// For a conversation that goes on: a phrase is over after a short pause, after two and a half seconds a breath
        /// is enough, and nobody waits longer than five. Shorter pieces cut words and lose question marks.
        static let live = Settings(maxSpeech: 80_000, minSilence: 4_800, longSpeech: 40_000, shortSilence: 2_400, keepsPauses: true)
    }

    private let settings: Settings
    /// The longest speech without its padding.
    private let maxSpeech: Int
    private var start: Int?
    private var silenceStart: Int?
    private var bestPause: Range<Int>?
    private var pauses: [Range<Int>] = []
    /// A span whose end waits for the next one, to share the pause between them.
    private var pending: Range<Int>?
    private var lastEnd = 0

    public init(isLive: Bool = false) { self.init(isLive ? .live : Settings()) }

    init(_ settings: Settings) {
        self.settings = settings
        maxSpeech = settings.maxSpeech - 2 * settings.padding
    }

    /// Where the speech begins that is not handed out yet. Nil while nobody speaks.
    var speechStart: Int? { pending?.lowerBound ?? start.map { max(lastEnd, $0 - settings.padding) } }

    /// Samples before this one will not be asked for again.
    public func earliestNeeded(before sample: Int) -> Int {
        max(0, min(pending?.lowerBound ?? sample, (start ?? sample) - settings.padding))
    }

    /// Takes the probability of the window that begins at `sample`.
    public mutating func process(_ probability: Double, at sample: Int) -> [Range<Int>] {
        if probability >= settings.threshold {
            if let silence = silenceStart {
                let duration = sample - silence
                if duration > settings.minSplitSilence, duration > bestPause?.count ?? 0 { bestPause = silence..<sample }
                if settings.keepsPauses, duration > settings.minSplitSilence { pauses.append(silence..<sample) }
                silenceStart = nil
            }
            if start == nil { start = sample }
        }
        var spans = split(probability, at: sample)
        if let begin = start, probability < settings.silenceThreshold {
            let silence = silenceStart ?? sample
            silenceStart = silence
            if sample - silence >= (silence - begin >= settings.longSpeech ? settings.shortSilence : settings.minSilence) {
                if silence - begin > settings.minSpeech { spans += accept(begin..<silence) }
                (start, silenceStart, bestPause, pauses) = (nil, nil, nil, [])
            }
        }
        return spans + drain(at: sample)
    }

    /// Closes the track after its last window.
    public mutating func finish(length: Int) -> [Range<Int>] {
        var spans: [Range<Int>] = []
        if let begin = start, length - begin > settings.minSpeech { spans += accept(begin..<length) }
        if let last = pending { spans.append(last.lowerBound..<min(length, last.upperBound + settings.padding)) }
        (start, pending) = (nil, nil)
        return spans
    }

    /// Ends the speech at this sample, also in the middle of it. What follows is the beginning of the next. Nil when there is
    /// not enough before it.
    mutating func cut(at sample: Int) -> Range<Int>? {
        guard let begin = speechStart, sample - begin >= settings.minSpeech else { return nil }
        var end = sample, rest: Range<Int>?
        if let last = pending, start.map({ $0 >= sample }) != false {
            end = min(sample, last.upperBound + settings.padding)
            if last.upperBound - sample > settings.minSpeech { rest = sample..<last.upperBound }
        }
        (pending, lastEnd) = (rest, end)
        if let speech = start, speech < sample {
            if let silence = silenceStart, silence <= sample {
                (start, silenceStart, bestPause, pauses) = (nil, nil, nil, [])
            } else {
                pauses.removeAll { $0.lowerBound < sample }
                (start, bestPause) = (sample, pauses.max { $0.count < $1.count })
            }
        }
        return begin..<end
    }

    private mutating func split(_ probability: Double, at sample: Int) -> [Range<Int>] {
        guard let begin = start, sample - begin > maxSpeech - settings.step else { return [] }
        let end: Int, next: Int?
        if let pause = bestPause {
            (end, next) = (pause.lowerBound, pause.upperBound)
        } else {
            (end, next) = (sample, silenceStart != nil || probability < settings.silenceThreshold ? nil : sample)
        }
        let spans = accept(begin..<end)
        pauses.removeAll { $0.lowerBound < next ?? .max }
        (start, silenceStart, bestPause) = (next, nil, pauses.max { $0.count < $1.count })
        return spans
    }

    private mutating func accept(_ speech: Range<Int>) -> [Range<Int>] {
        guard let previous = pending else {
            pending = max(lastEnd, speech.lowerBound - settings.padding)..<speech.upperBound
            return []
        }
        let air = min(settings.padding, (speech.lowerBound - previous.upperBound) / 2)
        lastEnd = previous.upperBound + air
        pending = (speech.lowerBound - air)..<speech.upperBound
        return [previous.lowerBound..<lastEnd]
    }

    /// Lets the waiting span go as soon as nothing can change its end any more.
    private mutating func drain(at sample: Int) -> [Range<Int>] {
        guard let last = pending else { return [] }
        var air = settings.padding
        if let begin = start, begin < last.upperBound + 2 * settings.padding {
            guard (silenceStart ?? sample) - begin > settings.minSpeech else { return [] }
            air = min(air, (begin - last.upperBound) / 2)
        } else if sample < last.upperBound + 2 * settings.padding {
            return []
        }
        pending = nil
        lastEnd = last.upperBound + air
        return [last.lowerBound..<lastEnd]
    }
}
