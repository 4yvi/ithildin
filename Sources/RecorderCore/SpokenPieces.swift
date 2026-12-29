import Foundation

/// A word or a few with their time, as Apple's recognition gives them. The spaces between words are in the text.
public struct SpokenPiece: Equatable, Sendable {
    public var text: String
    public var start: TimeInterval
    public var end: TimeInterval

    public init(text: String, start: TimeInterval, end: TimeInterval) { (self.text, self.start, self.end) = (text, start, end) }
}

public enum SpokenPieces {
    /// A longer silence begins a new phrase.
    static let pause: TimeInterval = 1
    /// Without a full stop a phrase ends after so long, or the answers of the other side would come too late.
    static let longest: TimeInterval = 15

    /// Whether words are written apart. `language`: a code like `ja`, nil if it is not known.
    public static func hasSpaces(_ language: String?) -> Bool { !["zh", "yue", "ja", "th"].contains(language) }

    /// What follows a result without anything between them. Nothing is needed where words are not written apart.
    public static func apart(_ pieces: [SpokenPiece], hasSpaces: Bool) -> [SpokenPiece] {
        guard hasSpaces, let first = pieces.first, first.text.first?.isWhitespace == false else { return pieces }
        return [SpokenPiece(text: " " + first.text, start: first.start, end: first.end)] + pieces.dropFirst()
    }

    /// About as long as one letter takes.
    static let letter: TimeInterval = 0.07

    /// The recognition may count a long pause to the first word after it, which then begins where the one before has ended.
    /// Such a word is far too long for its letters, it belongs right before the next one. `pieces`: those of one result.
    public static func withoutPauses(_ pieces: [SpokenPiece]) -> [SpokenPiece] {
        pieces.enumerated().map { index, piece in
            let usual = Double(piece.text.filter { !$0.isWhitespace }.count) * letter
            guard usual > 0, piece.end - piece.start > 1 + 3 * usual else { return piece }
            let next = pieces[(index + 1)...].first { !$0.text.allSatisfy(\.isWhitespace) && $0.start.isFinite }
            let end = max(piece.end, next?.start ?? piece.end)
            return SpokenPiece(text: piece.text, start: end - usual, end: end)
        }
    }

    /// Phrases out of pieces that go in the order of time. A word is never cut in two. Without spaces nobody can tell where
    /// one ends, so there a phrase may end after any piece.
    public static func phrases(_ pieces: [SpokenPiece], speaker: Speaker, hasSpaces: Bool = true) -> [TranscriptSegment] {
        var phrases: [TranscriptSegment] = [], open: TranscriptSegment?
        for piece in pieces {
            // A time that is not known is the end of what came before.
            let before = open?.end ?? phrases.last?.end ?? 0
            let start = piece.start.isFinite ? max(0, piece.start) : before, end = piece.end.isFinite ? max(start, piece.end) : start
            if piece.text.allSatisfy(\.isWhitespace) {
                open?.text += piece.text
                continue
            }
            if let phrase = open {
                let isBetweenWords = !hasSpaces || phrase.text.last?.isWhitespace == true || piece.text.first?.isWhitespace == true
                let isOver = phrase.text.last { !$0.isWhitespace }.map { ".?!…。？！".contains($0) } == true
                if isBetweenWords && (isOver || start - phrase.end > pause || end - phrase.start > longest) {
                    phrases.append(phrase)
                    open = nil
                }
            }
            var phrase = open ?? TranscriptSegment(start: start, end: end, text: "", speaker: speaker)
            phrase.text += piece.text
            phrase.end = max(phrase.end, end)
            open = phrase
        }
        if let open { phrases.append(open) }
        return phrases.map { phrase in
            var phrase = phrase
            phrase.text = phrase.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return phrase
        }
    }
}
