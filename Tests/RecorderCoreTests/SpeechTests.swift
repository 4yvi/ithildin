import Foundation
import Testing
@testable import RecorderCore

/// Phrases end at a full stop, at a pause and after a while, but never inside a word.
@Test func piecesBecomePhrases() {
    func piece(_ text: String, _ start: Double, _ end: Double) -> SpokenPiece { SpokenPiece(text: text, start: start, end: end) }
    let phrases = SpokenPieces.phrases([
        piece(" The moon", 1, 1.5), piece(" base", 1.5, 2), piece(".", 2, 2), piece(" Is", 2.1, 2.3), piece(" it", 2.3, 2.4),
        piece(" ", 2.4, 2.4), piece("ready", 5, 5.5), piece("?", .nan, .nan)
    ], speaker: .others)
    #expect(phrases == [
        TranscriptSegment(start: 1, end: 2, text: "The moon base.", speaker: .others),
        TranscriptSegment(start: 2.1, end: 2.4, text: "Is it", speaker: .others),
        TranscriptSegment(start: 5, end: 5.5, text: "ready?", speaker: .others)
    ])
    let long = SpokenPieces.phrases((0..<40).map { piece(" w\($0)", Double($0), Double($0) + 0.9) }, speaker: .me)
    #expect(long.count == 3 && long.allSatisfy { $0.end - $0.start <= SpokenPieces.longest })
    #expect(SpokenPieces.phrases([], speaker: .me).isEmpty && SpokenPieces.phrases([piece(" ", 0, 1)], speaker: .me).isEmpty)
}

/// Japanese has no spaces, so none are made up, and the text still falls into phrases.
@Test func aLanguageWithoutSpaces() {
    let results = [[SpokenPiece(text: "月の", start: 0, end: 1)], [SpokenPiece(text: "基地", start: 1, end: 2)], [SpokenPiece(text: "です", start: 9, end: 10)]]
    func texts(_ language: String) -> [String] {
        let hasSpaces = SpokenPieces.hasSpaces(language)
        return SpokenPieces.phrases(results.flatMap { SpokenPieces.apart($0, hasSpaces: hasSpaces) }, speaker: .me, hasSpaces: hasSpaces).map(\.text)
    }
    #expect(texts("ja") == ["月の基地", "です"] && texts("ru") == ["月の 基地", "です"])
}

/// A pause that was counted to the word after it is taken out of that word. A long word and a short pause stay.
@Test func aWordDoesNotLastForAPause() {
    let pieces = SpokenPieces.withoutPauses([
        SpokenPiece(text: "base", start: 1, end: 1.5), SpokenPiece(text: " ", start: 1.5, end: 1.5), SpokenPiece(text: "is", start: 1.5, end: 30),
        SpokenPiece(text: " ", start: 30, end: 30), SpokenPiece(text: "extraordinarily", start: 41, end: 43), SpokenPiece(text: ".", start: 43, end: .nan)
    ])
    #expect(pieces.map(\.start).prefix(2) == [1, 1.5] && pieces[2].end == 41 && abs(pieces[2].start - 40.86) < 0.001)
    #expect(pieces[4] == SpokenPiece(text: "extraordinarily", start: 41, end: 43) && pieces.count == 6)
    #expect(SpokenPieces.phrases(pieces, speaker: .me).map(\.text) == ["base", "is extraordinarily."])
}

/// A cut is made in the pause between words, every sample is played once, and a time in what was played leads back to the track.
@Test func aTrackIsCutInItsPauses() {
    // 20 seconds of sound with pauses at 6 and 13.
    let rate = 1000.0, samples = (0..<20_000).map { (6_000..<6_400).contains($0) || (13_000..<13_400).contains($0) ? Float(0) : 0.5 }
    let parts = SoundParts(samples, rate: rate), blocks = parts.blocks(of: 4096)
    #expect(parts.starts.count == 3 && (6_000..<6_400).contains(parts.starts[1]) && (13_000..<13_400).contains(parts.starts[2]))
    #expect(blocks.flatMap { block -> [Int] in if case .sound(let range) = block { Array(range) } else { [] } } == Array(samples.indices))
    #expect(blocks.filter { $0 == .silence(2000) }.count == 2)
    let first = Double(parts.starts[1]) / rate
    #expect(parts.time(5) == 5 && abs(parts.time(12) - 10) < 0.001 && abs(parts.time(23) - 19) < 0.001)
    // Inside a pause that was put in, just before its end, after everything, and unknown.
    #expect(parts.time(first + 1) == first && parts.time(first + 1.97) == first && parts.time(99) == 20 && parts.time(.nan).isNaN)
}

/// Neither an empty track nor a silent one is a problem, and without any pause the parts are still short.
@Test func aTrackWithoutPauses() {
    #expect(SoundParts([], rate: 16_000).blocks(of: 4096).isEmpty && SoundParts([], rate: 16_000).time(1) == 0)
    #expect(SoundParts([Float](repeating: 0, count: 20_000), rate: 1000).starts == [0, 8_000, 16_000])
    let loud = SoundParts([Float](repeating: 0.5, count: 60_000), rate: 1000).starts + [60_000]
    #expect(zip(loud, loud.dropFirst()).allSatisfy { $1 - $0 <= 8_000 })
}

/// What is left at the end is a part like the others, not a splinter: the quietest moment is looked for well before it.
@Test func aTrackDoesNotEndInASplinter() {
    for (count, parts) in [(8_020, 2), (8_080, 2), (10_000, 2), (16_100, 3)] {
        for level in [Float(0), 0.5] {
            let starts = SoundParts([Float](repeating: level, count: count), rate: 1000).starts + [count]
            #expect(starts.count - 1 >= parts && zip(starts, starts.dropFirst()).allSatisfy { (3_000...8_000).contains($1 - $0) }, "\(count)")
        }
    }
}

/// Read back from what `markdown` has written, and from nothing else.
@Test func aTranscriptNamesItsModel() {
    func text(_ model: String, _ language: String?) -> String {
        let header = TranscriptHeader(title: "Moon - base", startedAt: Date(timeIntervalSince1970: 0), duration: 60, language: language, model: model)
        return TranscriptMerger.markdown([TranscriptSegment(start: 0, end: 1, text: "- giga", speaker: .me)], header: header)
    }
    #expect(TranscriptMerger.model(of: text(ModelCatalog.whisper.id, "ru")) == .whisper && TranscriptMerger.model(of: text("apple-dictation", nil)) == .apple)
    #expect(TranscriptMerger.model(of: text("something", "en")) == nil && TranscriptMerger.model(of: "[00:01] Me: hello") == nil)
}

/// The picture of the README has numbers of its own.
@Test func theComparisonIsThatOfTheReadme() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let script = try String(contentsOf: root.appendingPathComponent("scripts/speech-chart.py"), encoding: .utf8)
    let colors: [SpeechComparison.Grade: String] = [.best: "GREEN", .fair: "YELLOW", .poor: "RED"]
    let models = SpeechComparison.results.map { "(\"\($0.name)\", \($0.percent), \($0.seconds), \(colors[$0.grade] ?? ""))" }
    #expect(script.contains("MODELS = [" + models.joined(separator: ", ") + "]"))
    #expect(script.contains("= \(SpeechComparison.cells), \(SpeechComparison.percentPerCell), \(Int(SpeechComparison.secondsPerCell))\n"))
    #expect(SpeechComparison.results.map(SpeechComparison.percentCells) == [5, 9, 10, 20])
    #expect(SpeechComparison.results.map(SpeechComparison.timeCells) == [6, 5, 19, 15])
}
