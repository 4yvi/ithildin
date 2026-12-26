/// What a tune is played on.
public enum SoundTheme: String, CaseIterable, Codable, Sendable {
    case glass, wood, pixel, box, string, bubble, bowl, air

    /// One of the tones a note is made of: how many times higher, how loud, how fast it fades.
    struct Tone: Equatable, Sendable {
        var height: Double, force: Double, decay: Double

        init(_ height: Double, _ force: Double, _ decay: Double) { (self.height, self.force, self.decay) = (height, force, decay) }
    }

    struct Voice: Sendable {
        /// Half tones up or down.
        var shift: Double
        /// Seconds until a note is there.
        var attack: Double
        /// How many times longer the notes are.
        var length: Double
        var tones: [Tone]
        /// How far the height slides at the beginning.
        var glide = 0.0
    }

    var voice: Voice {
        switch self {
        case .glass: Voice(shift: 0, attack: 0.006, length: 1, tones: [Tone(1, 1, 1), Tone(2.76, 0.16, 2.6), Tone(5.4, 0.04, 5)])
        case .wood: Voice(shift: -12, attack: 0.004, length: 0.7, tones: [Tone(1, 1, 1), Tone(3.93, 0.2, 5), Tone(9.2, 0.05, 12)])
        case .pixel:
            Voice(shift: 0, attack: 0.004, length: 0.6, tones: [Tone(1, 1, 1), Tone(3, 0.2, 1.2), Tone(5, 0.07, 1.4), Tone(7, 0.03, 1.6)])
        case .box:
            Voice(shift: 12, attack: 0.003, length: 0.9, tones: [Tone(1, 1, 1), Tone(2, 0.25, 1.6), Tone(4.1, 0.08, 4), Tone(6.3, 0.05, 7)])
        case .string:
            Voice(
                shift: -12, attack: 0.004, length: 1.1,
                tones: [Tone(1, 1, 1), Tone(2, 0.5, 1.7), Tone(3, 0.28, 2.4), Tone(4, 0.14, 3.2), Tone(5, 0.07, 4)]
            )
        case .bubble: Voice(shift: -5, attack: 0.008, length: 0.5, tones: [Tone(1, 1, 1), Tone(2, 0.06, 2)], glide: -0.3)
        case .bowl:
            Voice(
                shift: -12, attack: 0.03, length: 1.35,
                tones: [Tone(1, 1, 0.7), Tone(1.006, 0.7, 0.7), Tone(2.71, 0.2, 1.2), Tone(5.1, 0.05, 2.4)]
            )
        case .air: Voice(shift: 0, attack: 0.06, length: 1.15, tones: [Tone(1, 1, 0.8), Tone(1.004, 0.4, 0.8), Tone(2, 0.1, 1.4)])
        }
    }
}
