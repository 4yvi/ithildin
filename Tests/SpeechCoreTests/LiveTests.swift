import Foundation
import Testing
@testable import SpeechCore

struct LiveTests {
    /// Loud samples are speech.
    private func isLoud(_ window: ArraySlice<Float>) -> Double { (window.first ?? 0) > 0.5 ? 0.9 : 0.1 }
    private func sound(_ level: Float, _ seconds: Double) -> [Float] { [Float](repeating: level, count: Int(seconds * 16_000)) }

    @Test func framesAreReadAsTheyWereWritten() throws {
        let frames = [LiveFrame(.audio, stream: 1, start: 12.5, samples: [0.25, -1]), LiveFrame(.flush, stream: 0, start: 13)]
        var rest = frames.reduce(Data()) { $0 + $1.data }
        func read(_ count: Int) -> [UInt8]? {
            defer { rest = Data(rest.dropFirst(count)) }
            return rest.count < count ? nil : Array(rest.prefix(count))
        }
        #expect(try LiveFrame(read) == frames[0] && LiveFrame(read) == frames[1] && LiveFrame(read) == nil)
        rest = Data([9]) + frames[1].data.dropFirst()
        #expect(throws: LiveFrame.Problem.self) { try LiveFrame(read) }
    }

    @Test func aPhraseHasTheTimeOfItsSoundAfterAGapToo() {
        var track = LiveTrack(), events: [LiveTrack.Event] = []
        func hear(_ level: Float, from start: Double, to end: Double) {
            for step in 0..<Int(((end - start) * 10).rounded()) {
                // Buffers come a little early and late.
                events += track.add(sound(level, 0.1), start: start + Double(step) / 10 + (step % 2 == 0 ? 0.02 : -0.02), probability: isLoud)
            }
        }
        hear(0, from: 100, to: 101)
        hear(1, from: 101, to: 102)
        // Nothing at all for ten seconds: that ends the phrase, and the clock goes on.
        hear(1, from: 112, to: 113)
        events += track.finish(probability: isLoud)
        var told: [String] = [], times: [Double] = []
        for event in events {
            switch event {
            case .speech(let start): (told, times) = (told + ["speech"], times + [start])
            case .piece(_, let start): (told, times) = (told + ["piece"], times + [start])
            case .quiet: told.append("quiet")
            }
        }
        #expect(told == ["speech", "piece", "speech", "piece", "quiet"])
        #expect(zip(times, [101, 101, 112, 112]).allSatisfy { abs($0 - $1) < 0.08 }, "\(times)")
    }

    @Test func aClickIsQuietAgainAndALongTalkIsCut() {
        var track = LiveTrack()
        let click = track.add(sound(1, 0.05) + sound(0, 0.05), start: 0, probability: isLoud) + track.add(sound(0, 0.5), start: 0.1, probability: isLoud)
        #expect(click.count == 2 && click.last == .quiet)
        var pieces: [Double] = []
        for second in 1...30 {
            for case .piece(let samples, _) in track.add(sound(1, 1), start: Double(second), probability: isLoud) { pieces.append(Double(samples.count) / 16_000) }
        }
        #expect(pieces.count == 6 && pieces.allSatisfy { 4.5...5 ~= $0 })
    }

    @Test func aSlowModelGivesUpOldSoundOnly() {
        var queue = LiveQueue()
        for second in 0..<16 { queue.add(LiveFrame(.audio, stream: 0, start: Double(second), samples: sound(0, 1))) }
        queue.add(LiveFrame(.flush, stream: 1, start: 16))
        #expect(queue.takeDropped().map(\.seconds) == [11] && queue.takeDropped().isEmpty)
        // A word of the app does not wait for the other side.
        #expect(queue.next()?.kind == .flush && queue.next()?.start == 11)
    }

    @Test func neitherSideWaitsForTheOther() {
        var queue = LiveQueue(), order: [String] = []
        for second in 0..<3 {
            queue.add(LiveFrame(.audio, stream: 1, start: Double(second) + 0.5, samples: sound(0, 1)))
            queue.add(LiveFrame(.audio, stream: 0, start: Double(second), samples: sound(0, 1)))
        }
        queue.add(LiveFrame(.flush, stream: 1, start: 3))
        queue.add(LiveFrame(.audio, stream: 0, start: 3, samples: sound(0, 1)))
        while let frame = queue.next() { order.append(frame.kind == .flush ? "flush" : "\(frame.stream) \(frame.start)") }
        #expect(order == ["0 0.0", "1 0.5", "0 1.0", "1 1.5", "0 2.0", "1 2.5", "flush", "0 3.0"])
    }
}
