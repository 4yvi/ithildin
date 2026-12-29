import Testing
@testable import SpeechCore

struct SpeechCutterTests {
    /// Every sample is its own number, so a piece shows where it comes from.
    private func cut(_ length: Int, by size: Int, speech: Range<Int>) -> (chunks: [SpeechChunk], windows: [Int], position: Int) {
        var cutter = SpeechCutter(), chunks: [SpeechChunk] = [], windows: [Int] = []
        func probability(_ window: ArraySlice<Float>) -> Double {
            windows.append(window.count)
            return speech.contains(Int(window.first ?? -1)) ? 0.9 : 0.1
        }
        for start in stride(from: 0, to: length, by: size) {
            chunks += cutter.add((start..<min(start + size, length)).map(Float.init), probability: probability)
        }
        chunks += cutter.finish(probability: probability)
        return (chunks, windows, cutter.position)
    }

    /// The last window is short, and 31 samples are less than a step of the sizes a file is read in.
    @Test(arguments: [0, 1, 31, 32, 511], [700, 16_384]) func aTailOfAnyLength(tail: Int, size: Int) {
        let length = 100 * 512 + tail
        // Speech up to the end, speech that has ended long before, and none.
        for (speech, spans) in [(10_240..<length, [9_760..<length]), (10_240..<20_480, [9_760..<20_960]), (0..<0, [])] {
            let (chunks, windows, position) = cut(length, by: size, speech: speech)
            #expect(chunks == spans.map { SpeechChunk(start: $0.lowerBound, samples: $0.map(Float.init)) })
            #expect(windows == Array(repeating: 512, count: 100) + (tail > 0 ? [tail] : []) && position == length)
        }
    }

    @Test(arguments: [0, 1, 31, 300]) func aTrackShorterThanAWindow(length: Int) {
        let (chunks, windows, position) = cut(length, by: 700, speech: 0..<length)
        #expect(chunks.isEmpty && windows == (length > 0 ? [length] : []) && position == length)
    }
}
