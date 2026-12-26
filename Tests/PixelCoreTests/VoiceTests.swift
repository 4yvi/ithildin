import Testing
@testable import PixelCore

private let beatMs = 1000.0 / 12

/// So many beats of the same loudness. Returns the pictures that differ from the one before.
private func hear(_ meter: inout VoiceMeter, me: Double?, others: Double?, beats: Int, from start: inout Int) -> [VoicePicture] {
    var new: [VoicePicture] = []
    for _ in 0..<beats {
        let before = meter.picture
        meter.hear(
            Voices(me: me.map(LoudnessScale.microphone.amplitude), others: others.map(LoudnessScale.call.amplitude)), nowMs: Double(start) * beatMs
        )
        start += 1
        if meter.picture != before { new.append(meter.picture) }
    }
    return new
}

@Test func loudnessIsHeardInDecibels() {
    for scale in [LoudnessScale.microphone, .call] {
        #expect(scale.share(0) == 0 && scale.share(.nan) == 0 && scale.share(1) == 1)
        // The noise of a room and of an empty line.
        #expect(scale.share(0.0025) == 0)
        for share in [0.25, 0.5, 1] { #expect(abs(scale.share(scale.amplitude(share)) - share) < 1e-9) }
    }
}

@Test func aVoiceComesAtOnceAndGoesSoftly() {
    var meter = VoiceMeter(), beat = 0
    let up = hear(&meter, me: 1, others: nil, beats: 4, from: &beat)
    #expect(up[0].level >= 5 && meter.picture.level == VoicePicture.levels)
    let down = hear(&meter, me: 0, others: nil, beats: 24, from: &beat).map(\.level)
    #expect(down == down.sorted(by: >) && Set(down).count >= 5 && meter.picture == .rest)
    // The louder, the higher.
    let levels = [0.1, 0.4, 0.7, 1].map { share in
        var meter = VoiceMeter(), beat = 0
        _ = hear(&meter, me: share, others: share, beats: 12, from: &beat)
        return [meter.picture.level, meter.picture.heights[0]]
    }
    #expect(zip(levels, levels.dropFirst()).allSatisfy { $0[0] < $1[0] && $0[1] < $1[1] })
}

@Test func silenceDrawsNothingNew() {
    var meter = VoiceMeter(), beat = 0
    #expect(hear(&meter, me: 0, others: 0, beats: 60, from: &beat).isEmpty)
    // A side that is lost comes to rest too, and a short gap between two buffers is no silence.
    _ = hear(&meter, me: 0.8, others: nil, beats: 6, from: &beat)
    let level = meter.picture.level
    _ = hear(&meter, me: nil, others: nil, beats: 3, from: &beat)
    #expect(meter.picture.level == level)
    _ = hear(&meter, me: nil, others: nil, beats: 24, from: &beat)
    #expect(meter.picture == .rest && hear(&meter, me: nil, others: nil, beats: 60, from: &beat).isEmpty)
}

@Test func theLoudspeakersAreNotTheOwner() {
    var meter = VoiceMeter(), beat = 0
    let echo = hear(&meter, me: 0.5, others: 0.9, beats: 12, from: &beat)
    #expect(echo.allSatisfy { $0.level == 1 } && meter.picture.heights.allSatisfy { $0 > 4 })
    // He speaks at the same time.
    _ = hear(&meter, me: 0.9, others: 0.9, beats: 4, from: &beat)
    #expect(meter.picture.level > 4)
    // With headphones a quieter voice is his too.
    meter = VoiceMeter()
    for beat in 0..<12 {
        let voices = Voices(me: LoudnessScale.microphone.amplitude(0.5), others: LoudnessScale.call.amplitude(0.9), isOnHeadphones: true)
        meter.hear(voices, nowMs: Double(beat) * beatMs)
    }
    #expect(meter.picture.level == 4)
}

/// A fan that goes a little up and down, in silence and after a word.
@Test func anEvenNoiseDoesNotFlicker() {
    for isAfterAWord in [false, true] {
        var meter = VoiceMeter(), beat = 0, levels: [Int] = [], heights: [Int] = []
        if isAfterAWord { _ = hear(&meter, me: 0.2, others: 0.2, beats: 4, from: &beat) }
        for index in 0..<60 {
            _ = hear(&meter, me: index % 8 < 4 ? 0.08 : 0.12, others: index % 8 < 4 ? 0.08 : 0.12, beats: 1, from: &beat)
            levels.append(meter.picture.level)
            heights.append(meter.picture.heights[4])
        }
        // The word itself still goes down at first.
        #expect(Set(levels.dropFirst(12)) == [isAfterAWord ? 2 : 1])
        if !isAfterAWord { #expect(Set(heights) == [1]) }
    }
}

/// The stand and the capsule stay where they are, and there are only so many pictures.
@Test func onlyTheInsideOfTheMicrophoneMoves() {
    let still = Art.mic.frame(mode: "voice", tick: 0).rects.filter { $0.color != .current }
    var frames: Set<PixelFrame> = []
    for number in 0..<Art.mic.period(mode: "voice") {
        let frame = Art.mic.frame(mode: "voice", tick: number)
        frames.insert(frame)
        #expect(frame.rects.filter { $0.color != .current } == still)
        #expect(frame.rects.filter { $0.color == .current && $0.y >= 7 } == Art.mic.frame(mode: "voice", tick: 0).rects.filter { $0.color == .current && $0.y >= 7 })
    }
    #expect(frames.count == 19)
}
