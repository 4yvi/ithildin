import Foundation
import Testing
@testable import SpeechCore

struct QuickTests {
    private func words(_ text: String, from start: Double = 0) -> [QuickWord] {
        text.split(separator: " ").enumerated().map { QuickWord(String($1), start: start + Double($0) * 0.5, end: start + Double($0) * 0.5 + 0.4) }
    }

    @Test func aMarkCountsWhenItStays() {
        var watch = QuestionWatch()
        func hear(_ text: String, isOver: Bool = false, _ now: Double) -> [QuickSignal.Kind] { watch.hear(words(text), isOver: isOver, now: now).map(\.kind) }
        // It has been taken for the end too early.
        #expect(hear("What is it?", 1.5) == [.possible] && hear("What is it?", 1.6).isEmpty && hear("What is it made", 1.8) == [.dropped])
        #expect(hear("What is it made of?", 2.5) == [.possible] && hear("What is it made of?", 2.8).isEmpty && hear("What is it made of?", 2.9) == [.calm] && hear("What is it made of?", 4).isEmpty)
        // Once is enough, and a new word right behind it says the same as a pause.
        #expect(hear("What is it made of? And", 4.2) == [.confirmed] && hear("What is it made of? And who", 4.4).isEmpty)
        let next = watch.hear(words("What is it made of? And who pays? Well"), now: 5)
        #expect(next.map(\.kind) == [.confirmed] && next[0].text == "And who pays?" && next[0].next == 4 && next[0].at == 3.9)
        #expect(hear("What is it made of? And who pays? Well why?", isOver: true, 6) == [.confirmed])
    }

    @Test func wordsHaveTheTimeOfTheirSound() throws {
        var track = QuickTrack()
        // The clock of the sound runs a little ahead of its samples.
        let goesOn = [100, 101.2].map { track.add(start: $0, count: 16_000) }
        let json = #"[{"type":"commit","words":[{"text":"So.","start":0.1,"end":0.5}]},{"type":"partial","open":[{"text":"Who","start":0.6,"end":0.8}],"tail":[{"text":"pays?","start":1.5,"end":1.9}]}]"#
        let signal = try #require(track.hear(Data(json.utf8)).first)
        #expect(signal.kind == .possible && abs(signal.at - 102.1) < 0.001 && signal.heard == 102.2 && signal.text == "So. Who pays?")
        #expect(try track.hear(Data(#"[{"type":"eou","at":2,"p":0.9}]"#.utf8)).map(\.kind) == [.confirmed])
        let jumps = [103, 90].map { track.add(start: $0, count: 10) }
        #expect(goesOn == [true, true] && jumps == [false, false])
    }

    @Test func whatIsLateIsLeftOut() {
        var queue = QuickQueue()
        for step in 0..<6 { queue.add(LiveFrame(.audio, stream: 0, start: Double(step) / 5, samples: [Float](repeating: 0, count: 3200))) }
        let late = queue.take()
        #expect(late.isBroken && late.frames.map(\.start) == [1])
        queue.add(LiveFrame(.audio, stream: 0, start: 1.2, samples: [0]))
        #expect(!queue.take().isBroken && queue.isEmpty)
    }

    @Test func aPhraseEndsWhereSomebodyElseHasHeardItsEnd() throws {
        var track = LiveTrack(), events: [LiveTrack.Event] = []
        func hear(_ level: Float, _ seconds: Double, at start: Double) {
            events += track.add([Float](repeating: level, count: Int(seconds * 16_000)), start: start) { ($0.first ?? 0) > 0.5 ? 0.9 : 0.1 }
        }
        hear(1, 2, at: 10)
        // The last word may still go on.
        let early = track.cut(after: 11.9, before: nil)
        #expect(early == nil && !track.hasPause(after: 11.9))
        // Too short to end a phrase.
        hear(0, 0.2, at: 12)
        #expect(track.hasPause(after: 11.9) && !track.hasPause(after: 12.3))
        hear(1, 1, at: 12.2)
        // It went on after all: a short pause in the middle of a question does not end it. A word that follows does.
        let middle = track.cut(after: 11.9, before: nil)
        #expect(!track.hasPause(after: 11.9) && middle == nil)
        guard case .piece(let samples, let start) = track.cut(after: 11.9, before: 12.3) else { return #expect(Bool(false)) }
        let end = start + Double(samples.count) / 16_000
        #expect(abs(start - 10) < 0.05 && end > 12 && end < 12.2)
        // Only once, also when its last word is written down a little later, and what follows is a phrase of its own.
        let again = track.cut(after: 12.2, before: 12.6)
        #expect(again == nil)
        events = []
        hear(1, 0.1, at: 13.2)
        hear(0, 1, at: 13.3)
        guard events.count == 2, case .speech(let next) = events[0], case .piece(let rest, _) = events[1] else { return #expect(Bool(false), "\(events.count)") }
        #expect(abs(next - 12.15) < 0.15 && abs(Double(rest.count) / 16_000 - 1.2) < 0.15)
    }
}
