import Foundation
import Testing
@testable import SpeechCore

struct SpeechReportTests {
    private let reports: [SpeechReport] = [
        .phrase(track: 1, start: 0.5, end: 2, text: "The \"moon\"\nbase? Лунная база", asked: 1.5), .progress(percent: 40),
        .ready, .speech(track: 0, start: 1.25), .quiet(track: 1), .lag(track: 0, dropped: 10),
        .asked(track: 0, at: 1.5), .mark(track: 0, kind: .confirmed, at: 1.5, heard: 2, text: "Who pays?"), .done
    ]

    @Test func linesComeInAnyPieces() throws {
        let data = try reports.reduce(Data()) { try $0 + $1.line }
        for size in [1, 7, data.count] {
            var reader = SpeechReportReader(), found: [SpeechReport] = []
            for start in stride(from: 0, to: data.count, by: size) { found += try reader.read(data[start..<min(start + size, data.count)]) }
            #expect(found == reports && reader.isDone)
        }
    }

    @Test func onlyTheLastLineMakesItWhole() throws {
        var cut = SpeechReportReader()
        #expect(try cut.read(reports[0].line + SpeechReport.done.line.dropLast()) == [reports[0]] && !cut.isDone)
        // Something else between the lines, and something after the end.
        #expect(throws: SpeechReportReader.Problem.self) { try cut.read(Data("a warning\n".utf8)) }
        var over = SpeechReportReader()
        #expect(throws: SpeechReportReader.Problem.self) { try over.read(SpeechReport.done.line + reports[1].line) }
    }

    @Test func theOrderIsReadAsItWasWritten() {
        let files = Dictionary(uniqueKeysWithValues: SpeechArguments.Part.allCases.map { ($0, "/models/\($0) 1") })
        let order = SpeechArguments(files: files, tracks: ["/a/me.m4a", "/a/others.m4a"])
        #expect(SpeechArguments(order.words) == order)
        #expect(SpeechArguments(order.words.dropFirst(2)) == nil && SpeechArguments(order.words + ["--spin"]) == nil)
        // Live there are no tracks, and only then.
        let live = SpeechArguments(live: files, quick: "/models/quick 1", threads: 3)
        #expect(SpeechArguments(live.words) == live && SpeechArguments(live.words + ["/a/me.m4a"]) == nil)
        #expect(SpeechArguments(SpeechArguments(files: files, tracks: []).words) == nil)
    }
}
