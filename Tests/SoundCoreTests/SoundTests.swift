import Foundation
import Testing
@testable import SoundCore

/// Every tune on every instrument: a short sound without a click, no louder than the others.
@Test func allSoundsArePleasant() {
    for theme in SoundTheme.allCases {
        for sound in SoundID.allCases {
            let samples = SoundPick(sound, theme).samples()
            let peak = samples.map(abs).max() ?? 0, isFinite = samples.allSatisfy(\.isFinite)
            #expect(isFinite && peak > 0.1 && peak <= 0.65, "\(theme) \(sound): \(peak)")
            #expect(Double(samples.count) / SoundPick.rate <= 1.6, "\(theme) \(sound)")
            #expect(abs(samples[0]) < 0.001 && samples.suffix(2000).allSatisfy { $0 == 0 }, "\(theme) \(sound)")
            // Down to the silence it goes little by little.
            let last = samples.lastIndex { $0 != 0 } ?? 0
            #expect(samples[(last - 20)...last].allSatisfy { abs($0) < 0.005 }, "\(theme) \(sound)")
        }
    }
}

/// Numbers taken from the page the sounds were chosen on.
@Test func soundsAreThoseOfThePage() {
    let places = [500, 2000, 5000, 9000, 14_000, 20_000]
    let page: [(SoundPick, Int, [Double])] = [
        (SoundPick(.ask, .wood), 26020, [-0.245764, -0.036728, 0.020575, -0.017177, -0.004839, -0.0067]),
        (SoundPick(.spark, .bubble), 21609, [-0.183044, 0.024597, 0.034703, -0.046132, -0.010024, 0]),
        (SoundPick(.bell, .bowl), 67694, [0.032557, -0.217198, -0.041864, -0.005679, 0.096448, -0.105065])
    ]
    for (pick, count, values) in page {
        let samples = pick.samples()
        #expect(samples.count == count)
        for (place, value) in zip(places, values) { #expect(abs(Double(samples[place]) - value) < 0.00001, "\(pick) \(place)") }
    }
}

@Test func theFileHoldsTheSound() {
    let samples = SoundPick(.drop, .wood).samples(), file = [UInt8](Samples.wav(samples))
    #expect(file.count == 44 + samples.count * 2 && String(bytes: file[8..<12], encoding: .ascii) == "WAVE")
    let value = Int16(bitPattern: UInt16(file[44 + 2000]) | UInt16(file[45 + 2000]) << 8)
    #expect(abs(Double(value) / 32_767 - Double(samples[1000]) * 1.6) < 0.0001)
    let peaks = Samples.peaks(samples, count: 10, seconds: 1.5)
    #expect(peaks.count == 10 && peaks[0] > 0.1 && peaks[9] == 0)
}
