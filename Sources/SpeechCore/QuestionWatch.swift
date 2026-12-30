/// A word TinyASR has written down, until it is sure of it only for now.
public struct QuickWord: Decodable, Equatable, Sendable {
    public var text: String
    public var start, end: Double

    public init(_ text: String, start: Double, end: Double) { (self.text, self.start, self.end) = (text, start, end) }
}

/// What `QuestionWatch` makes of a question mark.
public struct QuickSignal: Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// It has just come up, and may go again.
        case possible
        /// It has gone.
        case dropped
        /// It has stayed for a moment without a new word. That is enough when the speaker pauses too: words come late.
        case calm
        /// It is one: something else follows, or the speaker sounds as if he had finished.
        case confirmed
    }

    public var kind: Kind
    /// The end of its last word, and the beginning of the word after it.
    public var at: Double, next: Double?
    /// The beginning of that word. The same for all signals of one mark, more or less.
    public var begin: Double
    /// The end of the sound that was heard until then.
    public var heard: Double
    /// The words up to the mark.
    public var text: String

    public init(kind: Kind, at: Double, begin: Double? = nil, next: Double? = nil, heard: Double, text: String = "") {
        (self.kind, self.at, self.begin, self.next, self.heard, self.text) = (kind, at, begin ?? at, next, heard, text)
    }

    /// Whether both speak of the same mark: a word begins a little earlier or later when it is written anew.
    public func isSame(as other: QuickSignal) -> Bool { abs(begin - other.begin) <= QuestionWatch.same }
}

/// Tells a question that is over from a mark that goes again: TinyASR writes three for every one that stays.
public struct QuestionWatch: Sendable {
    /// So long nothing may follow. And two words that begin so close together are the same one, written anew.
    static let calm = 0.4, same = 0.25

    private var open: QuickSignal?, begin = 0.0, isCalm = false
    /// The first moment of the last word of the last question.
    private var settled = -Double.infinity

    public init() {}

    /// All that has been said lately. `isOver`: the speaker sounds as if he had finished. To be asked again as the sound goes on,
    /// without new words too.
    public mutating func hear(_ words: [QuickWord], isOver: Bool = false, now: Double) -> [QuickSignal] {
        let new = words.filter { $0.start > settled + Self.same }
        guard let index = new.lastIndex(where: { $0.text.contains("?") }) else { return drop(now: now) }
        let last = new[index], next = new.dropFirst(index + 1).first?.start
        let text = new[...index].map(\.text).joined(separator: " ")
        let isKnown = open != nil && abs(last.start - begin) <= Self.same
        var signal = QuickSignal(kind: .possible, at: last.end, begin: last.start, next: next, heard: now, text: text)
        if next != nil || isOver {
            signal.kind = .confirmed
            (open, settled) = (nil, last.start)
            return [signal]
        }
        if !isKnown {
            (open, begin, isCalm) = (signal, last.start, false)
            return [signal]
        }
        if isCalm || now - (open?.heard ?? now) < Self.calm - 0.001 { return [] }
        (signal.kind, isCalm) = (.calm, true)
        return [signal]
    }

    /// Nobody will hear the rest of it.
    public mutating func drop(now: Double) -> [QuickSignal] {
        guard var signal = open else { return [] }
        open = nil
        (signal.kind, signal.heard) = (.dropped, now)
        return [signal]
    }
}
