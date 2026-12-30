import Foundation

/// Makes utterances of phrases. All times are seconds of the clock the sound was stamped with, `now` too.
///
/// A question mark ends an utterance at once, also in the middle of a phrase: nobody waits to hear whether more comes.
public struct UtteranceJoiner: Sendable {
    private struct Side {
        var open: Utterance?
        /// Where each of its phrases ended, and how long the text was then.
        var phrases: [(end: Double, length: Int)] = []
        /// When speech began that has not become a phrase yet. The words of one may still be looked for when the next begins.
        var speaking: [Double] = []

        mutating func go(on next: Utterance?, _ phrases: [(end: Double, length: Int)] = []) { (open, self.phrases) = (next, phrases) }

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
        if let open = sides[voice]?.open, start >= open.end + Self.pause, sides[voice]?.speaking.isEmpty == true {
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
        if let open = sides[phrase.voice]?.open, phrase.start >= open.end + Self.pause { close(phrase.voice) }
        var open = sides[phrase.voice]?.open ?? Utterance(voice: phrase.voice, start: phrase.start, end: phrase.end, text: "")
        open.text += (open.text.isEmpty ? "" : " ") + text
        open.end = max(open.end, phrase.end)
        sides[phrase.voice]?.phrases.append((open.end, open.text.count))
        open.isAsked = phrase.asked.map { $0 >= phrase.end } ?? false
        sides[phrase.voice]?.open = open
        if open.endsAsQuestion { return close(phrase.voice) }
        if let mark = text.lastIndex(of: "?") {
            divide(phrase, text, after: mark)
            open = sides[phrase.voice]?.open ?? open
        }
        // The next speech may have begun before the words of this one were known.
        if let next = sides[phrase.voice]?.speaking.first, next >= open.end + Self.pause { return close(phrase.voice) }
        if open.end - open.start >= Self.longest || open.text.split(separator: " ").count >= Self.mostWords { close(phrase.voice) }
    }

    /// Everything up to the question mark is over, the rest goes on. When nobody knows when that was, the length of the text
    /// tells about when.
    private mutating func divide(_ phrase: HeardPhrase, _ text: String, after mark: String.Index) {
        guard var open = sides[phrase.voice]?.open else { return }
        let rest = text[text.index(after: mark)...]
        let turn = phrase.asked ?? phrase.end - (phrase.end - phrase.start) * Double(rest.count) / Double(text.count)
        open.text.removeLast(rest.count)
        open.end = turn
        ready.append(open)
        let next = Utterance(voice: phrase.voice, start: turn, end: phrase.end, text: rest.trimmingCharacters(in: .whitespaces))
        sides[phrase.voice]?.go(on: next, [(next.end, next.text.count)])
    }

    /// A question ended there, and nobody knew when its phrase was told. False when no phrase of an open utterance ends there.
    public mutating func asked(_ voice: Voice, at: Double) -> Bool {
        guard let side = sides[voice], var said = side.open, let index = side.phrases.lastIndex(where: { Utterance.isEnd($0.end, near: at) }) else { return false }
        let place = side.phrases[index], rest = said.text.dropFirst(place.length).trimmingCharacters(in: .whitespaces)
        var next: Utterance?
        if !rest.isEmpty {
            next = Utterance(voice: voice, start: place.end, end: said.end, text: rest)
            (said.text, said.end) = (String(said.text.prefix(place.length)), place.end)
        }
        said.isAsked = true
        ready.append(said)
        let left = side.phrases[(index + 1)...].map { (end: $0.end, length: $0.length - (place.length + 1)) }
        sides[voice]?.go(on: next, next == nil ? [] : left)
        return true
    }

    /// What would be over with this phrase. Changes nothing.
    public func foresee(_ phrase: HeardPhrase, now: Double) -> [Utterance] {
        var then = self
        then.add(phrase)
        return then.closed(now: now).filter { $0.voice == phrase.voice }
    }

    /// What this side is still saying.
    public func open(_ voice: Voice) -> Utterance? { sides[voice]?.open }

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
        sides[voice]?.go(on: nil)
    }
}
