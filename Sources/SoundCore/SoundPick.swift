import Foundation

/// A tune on an instrument: everything that is needed to hear it. There are no files with sounds, they are counted.
public struct SoundPick: Hashable, Sendable {
    public var sound: SoundID
    public var theme: SoundTheme

    public init(_ sound: SoundID, _ theme: SoundTheme) { (self.sound, self.theme) = (sound, theme) }

    /// Samples a second, one channel.
    public static let rate = 44_100.0
    /// All of them are about as loud as each other: by their loudest twentieth of a second, but never above the peak.
    static let loudness = 0.16, peak = 0.6
    private static let window = 2205

    /// Seconds, with a little silence at the end.
    public var duration: Double {
        let length = theme.voice.length
        return (sound.notes.map { $0.at + $0.length * length }.max() ?? 0) + 0.05
    }

    /// The same numbers as those of the mock-up. Takes some milliseconds, so not on the main thread.
    public func samples() -> [Float] {
        let voice = theme.voice
        var out = [Float](repeating: 0, count: Int((duration * Self.rate).rounded(.up)))
        for note in sound.notes { Self.add(note, voice, to: &out) }
        return Self.level(out)
    }

    private static func add(_ note: Note, _ voice: SoundTheme.Voice, to out: inout [Float]) {
        let pitch = 440 * pow(2, (note.height + voice.shift - 69) / 12), length = note.length * voice.length
        let start = Int((note.at * rate).rounded()), count = min(Int(length * rate), out.count - start)
        for index in 0..<max(0, count) {
            let time = Double(index) / rate
            let slide = voice.glide * 0.03 * (exp(-time / 0.03) - 1)
            let angle = 2 * Double.pi * pitch * (time - slide)
            var value = 0.0
            for tone in voice.tones { value += tone.force * exp(-5 * tone.decay * time / length) * sin(angle * tone.height) }
            let rise = min(1, time / voice.attack), fall = min(1, (length - time) / 0.04)
            out[start + index] += Float(value * note.force * rise * fall)
        }
    }

    private static func level(_ samples: [Float]) -> [Float] {
        var loudest = 0.0, highest = 0.0
        for start in stride(from: 0, to: samples.count, by: window) {
            var sum = 0.0
            for sample in samples[start..<min(start + window, samples.count)] {
                let value = Double(sample)
                sum += value * value
                highest = max(highest, abs(value))
            }
            loudest = max(loudest, (sum / Double(window)).squareRoot())
        }
        if highest == 0 { return samples }
        let gain = min(loudness / loudest, peak / highest)
        return samples.map { Float(Double($0) * gain) }
    }
}

/// What a player and a picture need of the samples.
public enum Samples {
    /// How much louder the full volume is than the samples. They stay below the limit.
    static let gain = 1.6

    /// A WAV file, 16 bits.
    public static func wav(_ samples: [Float]) -> Data {
        let rate = UInt32(SoundPick.rate), size = UInt32(samples.count * 2)
        var data = Data(capacity: samples.count * 2 + 44)
        func add(_ value: some FixedWidthInteger) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: "RIFF".utf8)
        add(size + 36)
        data.append(contentsOf: "WAVEfmt ".utf8)
        add(UInt32(16))
        // Plain numbers, one channel.
        add(UInt16(1))
        add(UInt16(1))
        add(rate)
        add(rate * 2)
        add(UInt16(2))
        add(UInt16(16))
        data.append(contentsOf: "data".utf8)
        add(size)
        for sample in samples {
            let value = max(-1, min(1, Double(sample) * gain))
            add(Int16((value * 32_767).rounded()))
        }
        return data
    }

    /// The highest value in each of `count` equal pieces of so many seconds.
    public static func peaks(_ samples: [Float], count: Int, seconds: Double) -> [Double] {
        let full = seconds * SoundPick.rate
        return (0..<max(0, count)).map { index in
            let start = Int(Double(index) * full / Double(count)), end = Int(Double(index + 1) * full / Double(count))
            var peak: Float = 0
            for sample in samples[min(start, samples.count)..<min(end, samples.count)] { peak = max(peak, abs(sample)) }
            return Double(peak)
        }
    }
}
