import Testing
@testable import SpeechCore

struct SpeechSegmenterTests {
    /// Made-up probabilities: words, clicks and minutes of speech with and without pauses.
    private func probabilities(seed: Int, windows: Int) -> [Double] {
        var state = seed, all: [Double] = [], isSpeech = false
        func random(_ limit: Int) -> Int {
            state = (state * 1_103_515_245 + 12_345) % (1 << 31)
            return (state >> 16) % limit
        }
        while all.count < windows {
            isSpeech.toggle()
            let count = isSpeech
                ? (random(4) > 0 ? 1 + random(60) : 600 + random(700))
                : 1 + random(random(3) > 0 ? 8 : 60)
            for _ in 0..<count { all.append(Double(isSpeech ? 45 + random(55) : random(50)) / 100) }
        }
        return Array(all.prefix(windows))
    }

    /// The numbers come from the segmenter of onnx-asr 0.13.0 on the same probabilities.
    @Test func cutsLikeTheOriginal() {
        var segmenter = SpeechSegmenter(), spans: [Range<Int>] = [], needed = 0
        for (index, probability) in probabilities(seed: 1, windows: 3_000).enumerated() {
            let found = segmenter.process(probability, at: index * 512)
            for span in found { #expect(span.lowerBound >= needed) }
            needed = segmenter.earliestNeeded(before: (index + 1) * 512)
            spans += found
        }
        let last = segmenter.finish(length: 3_000 * 512 - 100)
        for span in last { #expect(span.lowerBound >= needed) }
        spans += last
        #expect(spans == [
            0..<31_200, 33_824..<103_392, 106_016..<425_472, 425_472..<744_928, 767_008..<1_086_464,
            1_086_464..<1_188_832, 1_218_592..<1_224_672, 1_247_776..<1_263_584, 1_266_720..<1_535_900
        ])
    }

    /// Windows of 32 ms: speech, then a pause of so many, and so on.
    @Test func aLongTalkIsCutAtABreath() {
        func spans(_ parts: [Int]) -> [Double] {
            var segmenter = SpeechSegmenter(isLive: true), at = 0, ends: [Double] = []
            for (index, count) in parts.enumerated() {
                for _ in 0..<count {
                    ends += segmenter.process(index % 2 == 0 ? 0.9 : 0.1, at: at * 512).map { Double($0.upperBound) / 16_000 }
                    at += 1
                }
            }
            return ends
        }
        // A breath after one second is nothing, the same one after three ends the phrase.
        let breath = spans([31, 6, 55, 6, 30])
        #expect(breath.count == 1 && (2.9...3.1).contains(breath[0]))
        // Without one the cuts are where the pauses were, the later one is not forgotten.
        let hurry = spans([40, 6, 70, 4, 100, 10])
        #expect(hurry.count >= 2 && abs(hurry[0] - 1.3) < 0.1 && abs(hurry[1] - 3.7) < 0.1, "\(hurry)")
    }

    @Test func silenceGivesNothing() {
        var segmenter = SpeechSegmenter()
        for index in 0..<100 { #expect(segmenter.process(0.1, at: index * 512).isEmpty) }
        #expect(segmenter.earliestNeeded(before: 51_200) == 50_720)
        #expect(segmenter.finish(length: 51_200).isEmpty)
    }
}
