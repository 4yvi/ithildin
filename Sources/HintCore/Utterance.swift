/// Whose voice it is: the others of the call or the owner.
public enum Voice: Int, Sendable { case them, me }

/// One phrase as the speech helper gives it. Seconds of the clock the sound was stamped with.
public struct HeardPhrase: Equatable, Sendable {
    public var voice: Voice
    public var start, end: Double
    public var text: String
    /// When its last question mark was heard, if somebody knows.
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

    public init(voice: Voice, start: Double, end: Double, text: String) {
        self.voice = voice
        self.start = start
        self.end = end
        self.text = text
    }

    /// Whether the last sentence ends with a question mark.
    public var endsAsQuestion: Bool { Self.endsAsQuestion(text) }

    static func endsAsQuestion(_ text: String) -> Bool { text.last { !" \n\"»”)!.…".contains($0) } == "?" }
}
