/// Whose voice it is: the others of the call or the owner.
public enum Voice: Int, Sendable { case them, me }

/// One phrase as the speech helper gives it. Seconds of the clock the sound was stamped with.
public struct HeardPhrase: Equatable, Sendable {
    public var voice: Voice
    public var start, end: Double
    public var text: String
    /// When its last question mark was heard, if somebody knows. At its very end: by its sound it is a question, whatever the
    /// text says.
    public var asked: Double?

    public init(voice: Voice, start: Double, end: Double, text: String, asked: Double? = nil) {
        self.voice = voice
        self.start = start
        self.end = end
        self.text = text
        self.asked = asked
    }
}

/// What one side has said between two pauses.
public struct Utterance: Equatable, Sendable {
    public var voice: Voice
    public var start, end: Double
    public var text: String
    /// It sounded like a question. The text may lack the mark.
    public var isAsked = false

    public init(voice: Voice, start: Double, end: Double, text: String, isAsked: Bool = false) {
        self.isAsked = isAsked
        self.voice = voice
        self.start = start
        self.end = end
        self.text = text
    }

    /// Whether the last sentence ends with a question mark.
    public var endsAsQuestion: Bool { isAsked || Self.endsAsQuestion(text) }

    /// Whether a question that ended at about this moment was the end of something said until `end`. Such times are rather too
    /// early than too late.
    static func isEnd(_ end: Double, near at: Double) -> Bool { at > end - 0.7 && at < end + 0.3 }

    static func endsAsQuestion(_ text: String) -> Bool { text.last { !" \n\"»”)!.…".contains($0) } == "?" }
}
