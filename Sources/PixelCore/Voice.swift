import Foundation

/// How loud both sides of a recording have been since the last look, as the root of the mean square, 0…1. Nil when
/// nothing has come in since then.
public struct Voices: Equatable, Sendable {
    public var me, others: Double?
    /// The microphone cannot hear the others.
    public var isOnHeadphones: Bool

    public init(me: Double? = nil, others: Double? = nil, isOnHeadphones: Bool = false) {
        self.me = me
        self.others = others
        self.isOnHeadphones = isOnHeadphones
    }
}

/// From the noise of a room to loud speech, in decibels: this is how loudness is heard.
public struct LoudnessScale: Sendable {
    /// Up to here it is silence.
    public let floor: Double
    public let loud: Double

    /// A microphone hears the room and the fans too, and nobody speaks right into it. The sound of a call comes clean.
    public static let microphone = LoudnessScale(floor: -48, loud: -20), call = LoudnessScale(floor: -50, loud: -16)

    /// 0 at the floor and below, 1 for loud speech.
    public func share(_ amplitude: Double) -> Double {
        guard amplitude > 0, amplitude.isFinite else { return 0 }
        return max(0, min(1, (20 * log10(amplitude) - floor) / (loud - floor)))
    }

    public func amplitude(_ share: Double) -> Double { share <= 0 ? 0 : pow(10, (floor + share * (loud - floor)) / 20) }
}

/// Goes up at once and comes down softly.
struct Envelope {
    static let riseMs = 60.0, fallMs = 300.0
    private(set) var value = 0.0

    mutating func move(to target: Double, afterMs ms: Double) {
        value += (target - value) * (1 - exp(-ms / (target > value ? Self.riseMs : Self.fallMs)))
    }
}

/// What the icon of a recording and its equalizer show. There are few of them, so the pictures are made once.
public struct VoicePicture: Equatable, Sendable {
    public static let levels = 7, crests = 3, columns = 5, heights = 6
    /// Nobody speaks.
    public static let rest = VoicePicture()

    /// How high the capsule of the microphone is filled, 1…7 rows. One is silence.
    public var level = 1
    /// Where the top of the filling is, 0…2 from left to right. In silence it is even.
    public var crest = 0
    /// The heights of the equalizer, 1…6. The newest is on the right.
    public var heights = [Int](repeating: 1, count: columns)

    public init() {}

    /// The number of the frame of the microphone in the mode "voice".
    public var frame: Int { level < 2 ? 0 : 1 + (level - 2) * Self.crests + crest }
    static let frames = 1 + (levels - 1) * crests
}

/// Turns the loudness of both sides into pictures. Keeps nothing but the last moment.
public struct VoiceMeter {
    /// Some microphones hand over their sound only four times a second. After longer the side is silent.
    static let patienceMs = 500.0
    /// A voice begins above the first and ends below the second: an even noise in between does not flicker.
    static let begins = 0.14, ends = 0.07
    /// Without headphones the microphone hears the others from the loudspeakers: when they speak up and it is so much
    /// quieter than they are, that is not its owner.
    static let echoFrom = 0.3, echoGap = 0.15

    private struct Side {
        var target = 0.0, heardMs = -Double.infinity, envelope = Envelope()
        /// How many beats the voice goes on. 0: silence.
        var beats = 0

        mutating func hear(_ share: Double?, nowMs: Double) {
            if let share { (target, heardMs) = (share, nowMs) } else if nowMs - heardMs > VoiceMeter.patienceMs { target = 0 }
        }

        mutating func move(to share: Double, afterMs ms: Double) {
            envelope.move(to: share, afterMs: ms)
            beats = envelope.value >= (beats > 0 ? VoiceMeter.ends : VoiceMeter.begins) ? beats + 1 : 0
        }
    }

    public private(set) var picture = VoicePicture.rest
    private var me = Side(), others = Side(), lastMs: Double?

    public init() {}

    public mutating func hear(_ voices: Voices, nowMs: Double) {
        let ms = max(0, nowMs - (lastMs ?? nowMs - Envelope.riseMs))
        lastMs = nowMs
        others.hear(voices.others.map(LoudnessScale.call.share), nowMs: nowMs)
        me.hear(voices.me.map(LoudnessScale.microphone.share), nowMs: nowMs)
        others.move(to: others.target, afterMs: ms)
        // What comes from the loudspeakers arrives a little later, when the others may be silent again.
        let theirs = max(others.target, others.envelope.value), mine = max(me.target, me.envelope.value)
        let isEcho = !voices.isOnHeadphones && theirs > Self.echoFrom && mine < theirs - Self.echoGap
        me.move(to: isEcho ? 0 : me.target, afterMs: ms)

        let own = me.envelope.value, isSpeaking = me.beats > 0
        picture.level = isSpeaking ? min(VoicePicture.levels, 1 + Int((own * Double(VoicePicture.levels - 1)).rounded(.up))) : 1
        // There and back, a step on every second beat.
        picture.crest = isSpeaking ? [0, 1, 2, 1][me.beats / 2 % 4] : 0
        picture.heights = picture.heights.dropFirst() + [nextHeight()]
    }

    /// The loudness, and a small wave on it while they speak: an even voice would stand like a wall.
    private func nextHeight() -> Int {
        if others.beats == 0 { return 1 }
        let height = 1 + others.envelope.value * Double(VoicePicture.heights - 1) + [0, 0.7, 0, -0.7][others.beats % 4]
        return max(1, min(VoicePicture.heights, Int(height.rounded())))
    }
}
