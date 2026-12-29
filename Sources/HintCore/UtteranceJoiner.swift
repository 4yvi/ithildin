import Foundation

/// Makes utterances of phrases. All times are seconds of the clock the sound was stamped with, `now` too.
///
/// A phrase that ends with a question mark ends its utterance as soon as the next one begins, so a question in the middle
/// of a long talk does not wait for the end of the talk. One in the middle of a phrase ends it right there.
public struct UtteranceJoiner: Sendable {
    private struct Side {
        var open: Utterance?
        /// When speech began that has not become a phrase yet. The words of one may still be looked for when the next begins.
        var speaking: [Double] = []

        var deadline: Double? {
            guard let open else { return nil }
            return speaking.first.map { max($0 + longestWait, open.end + pause) } ?? open.end + pause
        }
    }

    static let pause = 0.7, longestWait = 14.0, longest = 30.0, mostWords = 80

    private var sides: [Voice: Side] = [:]
    private var ready: [Utterance] = []

    public init() {}

    public mutating func speechBegan(_ voice: Voice, at start: Double) {
        if let open = sides[voice]?.open, open.endsAsQuestion || (start >= open.end + Self.pause && sides[voice]?.speaking.isEmpty == true) {
            close(voice)
        }
        sides[voice, default: Side()].speaking.append(start)
    }

    /// The speech is over and no phrase came of it.
    public mutating func quiet(_ voice: Voice) { if sides[voice]?.speaking.isEmpty == false { sides[voice]?.speaking.removeFirst() } }

    public mutating func add(_ phrase: HeardPhrase) {
        let text = phrase.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        sides[phrase.voice, default: Side()].speaking.removeAll { $0 <= phrase.end }
        if text.isEmpty { return }
        if let open = sides[phrase.voice]?.open, open.endsAsQuestion || phrase.start >= open.end + Self.pause { close(phrase.voice) }
        var open = sides[phrase.voice]?.open ?? Utterance(voice: phrase.voice, start: phrase.start, end: phrase.end, text: "")
        open.text += (open.text.isEmpty ? "" : " ") + text
        open.end = max(open.end, phrase.end)
        sides[phrase.voice]?.open = open
        if let mark = text.lastIndex(of: "?"), !open.endsAsQuestion {
            divide(phrase, text, after: mark)
            open = sides[phrase.voice]?.open ?? open
        }
        // The next speech may have begun before the words of this one were known.
        if let next = sides[phrase.voice]?.speaking.first, next > open.end, open.endsAsQuestion || next >= open.end + Self.pause { return close(phrase.voice) }
        if open.end - open.start >= Self.longest || open.text.split(separator: " ").count >= Self.mostWords { close(phrase.voice) }
    }

    /// Everything up to the question mark is over, the rest goes on. Nobody knows when it began, but the length of the text
    /// tells about when.
    private mutating func divide(_ phrase: HeardPhrase, _ text: String, after mark: String.Index) {
        guard var open = sides[phrase.voice]?.open else { return }
        let rest = text[text.index(after: mark)...]
        let turn = phrase.end - (phrase.end - phrase.start) * Double(rest.count) / Double(text.count)
        open.text.removeLast(rest.count)
        open.end = turn
        ready.append(open)
        sides[phrase.voice]?.open = Utterance(voice: phrase.voice, start: turn, end: phrase.end, text: rest.trimmingCharacters(in: .whitespaces))
    }

    /// When this side began to say what has no words yet.
    public func speakingSince(_ voice: Voice) -> Double? { sides[voice]?.speaking.first }

    /// Those whose time is up, in the order they were said.
    public mutating func closed(now: Double) -> [Utterance] {
        for (voice, side) in sides where side.deadline.map({ $0 <= now }) == true { close(voice) }
        defer { ready = [] }
        return ready.sorted { $0.start < $1.start }
    }

    /// When to ask again. In the past when something is ready.
    public var nextDeadline: Double? { ready.isEmpty ? sides.values.compactMap(\.deadline).min() : 0 }

    /// Ends what this side is saying now.
    public mutating func flush(_ voice: Voice) -> Utterance? {
        defer { sides[voice] = nil }
        return sides[voice]?.open
    }

    private mutating func close(_ voice: Voice) {
        if let open = sides[voice]?.open { ready.append(open) }
        sides[voice]?.open = nil
    }
}
