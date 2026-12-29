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
    #expect(SpeechComparison.results.map(SpeechComparison.percentCells) == [5, 9, 11, 20])
    #expect(SpeechComparison.results.map(SpeechComparison.timeCells) == [6, 5, 19, 13])
}
