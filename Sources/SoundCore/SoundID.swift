/// One note: when it begins, its height as MIDI counts it, its force and for how long it sounds.
struct Note: Equatable, Sendable {
    var at: Double, height: Double, force: Double, length: Double

    init(_ at: Double, _ height: Double, _ force: Double, _ length: Double) {
        (self.at, self.height, self.force, self.length) = (at, height, force, length)
    }
}

/// The short tunes. A theme decides what they are played on.
public enum SoundID: String, CaseIterable, Codable, Sendable {
    case ask, rise, low, bell, echo, chord, knock, drop, spark, turn, fall, cuckoo
    case door, run, sky, breath, answer, step, third, dawn, dusk, wink, clock, finale

    var notes: [Note] { Self.tunes[self] ?? [] }

    private static let tunes: [SoundID: [Note]] = {
        var tunes: [SoundID: [Note]] = [:]
        tunes[.ask] = [Note(0, 76, 0.8, 0.35), Note(0.12, 83, 1, 0.6)]
        tunes[.rise] = [Note(0, 72, 0.7, 0.3), Note(0.09, 76, 0.8, 0.35), Note(0.18, 79, 1, 0.65)]
        tunes[.low] = [Note(0, 62, 1, 0.35), Note(0.15, 57, 0.9, 0.6)]
        tunes[.bell] = [Note(0, 79, 1, 1.1)]
        tunes[.echo] = [Note(0, 81, 1, 0.35), Note(0.19, 81, 0.5, 0.35), Note(0.38, 81, 0.25, 0.45)]
        tunes[.chord] = [Note(0, 72, 0.8, 0.9), Note(0.03, 79, 0.8, 0.9), Note(0.06, 84, 0.7, 0.9)]
        tunes[.knock] = [Note(0, 67, 1, 0.2), Note(0.14, 67, 0.9, 0.35)]
        tunes[.drop] = [Note(0, 84, 1, 0.35)]
        tunes[.spark] = [Note(0, 84, 0.7, 0.3), Note(0.07, 88, 0.8, 0.35), Note(0.14, 91, 0.8, 0.6)]
        tunes[.turn] = [Note(0, 79, 0.8, 0.25), Note(0.1, 74, 0.8, 0.25), Note(0.2, 79, 0.9, 0.5)]
        tunes[.fall] = [Note(0, 83, 0.8, 0.3), Note(0.1, 79, 0.8, 0.35), Note(0.2, 76, 1, 0.6)]
        tunes[.cuckoo] = [Note(0, 79, 1, 0.3), Note(0.18, 75, 1, 0.55)]
        tunes[.door] = [Note(0, 76, 1, 0.6), Note(0.28, 72, 1, 0.85)]
        tunes[.run] = [
            Note(0, 72, 0.7, 0.25), Note(0.06, 74, 0.7, 0.25), Note(0.12, 76, 0.75, 0.25), Note(0.18, 79, 0.8, 0.3),
            Note(0.24, 84, 0.9, 0.5)
        ]
        tunes[.sky] = [Note(0, 91, 0.7, 0.4), Note(0.11, 84, 0.7, 0.4), Note(0.22, 88, 0.7, 0.4), Note(0.33, 79, 0.8, 0.7)]
        tunes[.breath] = [Note(0, 67, 0.6, 0.9), Note(0.1, 74, 0.7, 0.9), Note(0.2, 79, 0.7, 0.9)]
        tunes[.answer] = [Note(0, 83, 0.9, 0.3), Note(0.14, 76, 1, 0.55)]
        tunes[.step] = [Note(0, 72, 0.9, 0.25), Note(0.16, 74, 1, 0.4)]
        tunes[.third] = [Note(0, 76, 0.9, 0.8), Note(0, 79, 0.8, 0.8)]
        tunes[.dawn] = [Note(0, 60, 0.7, 1), Note(0.09, 67, 0.7, 1), Note(0.18, 76, 0.8, 0.95)]
        tunes[.dusk] = [Note(0, 81, 0.7, 0.7), Note(0.12, 77, 0.7, 0.8), Note(0.24, 72, 0.8, 0.9)]
        tunes[.wink] = [Note(0, 86, 0.7, 0.18), Note(0.07, 91, 1, 0.35)]
        tunes[.clock] = [Note(0, 84, 0.9, 0.14), Note(0.2, 79, 0.9, 0.14), Note(0.4, 84, 0.7, 0.2)]
        tunes[.finale] = [Note(0, 79, 0.7, 0.25), Note(0.11, 79, 0.7, 0.25), Note(0.22, 84, 1, 0.8)]
        return tunes
    }()
}
