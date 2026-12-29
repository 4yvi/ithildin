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

    /// Phrases out of pieces that go in the order of time. A word is never cut in two.
    public static func phrases(_ pieces: [SpokenPiece], speaker: Speaker) -> [TranscriptSegment] {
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
                let isBetweenWords = phrase.text.last?.isWhitespace == true || piece.text.first?.isWhitespace == true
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
