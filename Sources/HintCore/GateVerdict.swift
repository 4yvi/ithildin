import Foundation

public struct GateQuestion: Equatable, Sendable {
    public enum Kind: String, Sendable { case general, notes }

    /// In full, understandable without what was said before.
    public var text: String
    /// Words to look for in the notes.
    public var terms: [String]
    public var kind: Kind
    /// Of the question before. Worth a second try when the words of this one find nothing.
    public var earlierTerms: [String]
    /// The terms may be names written by ear, and the beginning of a name is enough.
    public var guessesNames = false
    /// Not a new one: the question before it, together with what was said about that.
    public var isExplained = false

    public init(text: String, terms: [String], kind: Kind, earlierTerms: [String] = []) {
        self.text = text
        self.terms = terms
        self.kind = kind
        self.earlierTerms = earlierTerms
    }
}

public enum GateVerdict: Equatable, Sendable {
    case nothing
    /// The utterance stops in the middle of a question.
    case unfinished
    case question(GateQuestion)

    /// Finds the line of JSON in whatever stands around it. Nil when there is none.
    public init?(_ text: String) {
        struct Answer: Decodable { var q: Bool, more: Bool?, same: Bool?, question: String?, terms: [String]?, kind: String? }
        let bytes = Array(text.utf8)
        for start in bytes.indices where bytes[start] == UInt8(ascii: "{") {
            guard let end = Self.end(of: start, in: bytes), let answer = try? JSONDecoder().decode(Answer.self, from: Data(bytes[start...end])) else { continue }
            if !answer.q {
                self = answer.more == true ? .unfinished : .nothing
                return
            }
            let question = (answer.question ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if question.isEmpty { return nil }
            let terms = (answer.terms ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            var found = GateQuestion(text: CleanText.cut(question, to: 300), terms: Array(terms.prefix(6)), kind: answer.kind.flatMap(GateQuestion.Kind.init) ?? .notes)
            found.isExplained = answer.same == true
            self = .question(found)
            return
        }
        return nil
    }

    /// The bracket that closes the one at `start`.
    private static func end(of start: Int, in bytes: [UInt8]) -> Int? {
        var depth = 0, isText = false, isEscaped = false
        for at in start..<bytes.count {
            if isEscaped {
                isEscaped = false
            } else if isText {
                if bytes[at] == UInt8(ascii: "\\") { isEscaped = true } else if bytes[at] == UInt8(ascii: "\"") { isText = false }
            } else if bytes[at] == UInt8(ascii: "\"") {
                isText = true
            } else if bytes[at] == UInt8(ascii: "{") {
                depth += 1
            } else if bytes[at] == UInt8(ascii: "}") {
                depth -= 1
                if depth == 0 { return at }
            }
        }
        return nil
    }
}
