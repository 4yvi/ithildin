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
