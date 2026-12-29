import Foundation

/// A track cut into short parts, to be played to Apple's recognition with silence in between. In dense speech the times it
/// gives to words run up to twice too fast and come right only after a long pause, so it gets such pauses. Nothing is left
/// out, the words keep their context, and `time` counts back to the track.
public struct SoundParts: Sendable {
    /// Samples of the track, or so many samples of silence.
    public enum Block: Equatable, Sendable { case sound(Range<Int>), silence(Int) }

    /// Measured on dense Russian speech: with longer parts or shorter pauses more words get a wrong time, with shorter parts
    /// words are lost.
    static let longest: TimeInterval = 8
    static let pause: TimeInterval = 2
    /// A cut is at the quietest moment, but not so soon after the one before.
    static let shortest: TimeInterval = 3
    /// The loudness is counted in steps, a moment is a few of them.
    static let step: TimeInterval = 0.02
    static let moment = 15
    /// A word may begin so much too early and still belong to the part after the pause.
    static let tolerance: TimeInterval = 0.05

    /// The first sample of each part.
    let starts: [Int]
    private let count: Int
    private let rate: Double

    /// `rate`: samples per second.
    public init(_ samples: [Float], rate: Double) {
        (count, self.rate) = (samples.count, rate)
        let step = Int(Self.step * rate), shortest = Int(Self.shortest / Self.step), longest = Int(Self.longest / Self.step)
        // The sum of all steps before, so that the loudness of a moment is one subtraction.
        var sums = [0.0]
        for start in stride(from: 0, to: samples.count, by: step) {
            sums.append(sums[sums.count - 1] + samples[start..<min(samples.count, start + step)].reduce(0) { $0 + Double($1 * $1) })
        }
        var starts = [0], last = 0
        while sums.count - 1 - last > longest {
            var quietest = Double.infinity, cut = last + longest
            for middle in (last + shortest)...(last + longest) {
                let from = middle - Self.moment / 2, loudness = sums[min(sums.count - 1, from + Self.moment)] - sums[from]
                // In complete silence the last one: fewer parts.
                if loudness <= quietest { (quietest, cut) = (loudness, middle) }
            }
            last = cut
            starts.append(cut * step)
        }
        self.starts = starts
    }

    /// What to play, in blocks of at most `size` samples and pauses.
    public func blocks(of size: Int) -> [Block] {
        starts.indices.flatMap { index -> [Block] in
            let end = end(index), sound = stride(from: starts[index], to: end, by: size).map { Block.sound($0..<min(end, $0 + size)) }
            return index == 0 ? sound : [.silence(Int(Self.pause * rate))] + sound
        }
    }

    /// When it was in the track. `played`: the time in what has been played.
    public func time(_ played: TimeInterval) -> TimeInterval {
        guard played.isFinite else { return played }
        let index = starts.indices.last { Double(starts[$0]) / rate + Double($0) * Self.pause <= played + Self.tolerance } ?? 0
        return min(Double(end(index)) / rate, max(Double(starts[index]) / rate, played - Double(index) * Self.pause))
    }

    private func end(_ index: Int) -> Int { index + 1 < starts.count ? starts[index + 1] : count }
}
