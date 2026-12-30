import Foundation

/// What the helper tells the app, one line of JSON each.
public enum SpeechReport: Codable, Equatable, Sendable {
    /// Over all tracks.
    case progress(percent: Int)
    /// Something said without a longer pause. `track` counts from 0, the times are seconds from its start,
    /// or live those of the clock its frames come with. `asked`: only live, when its last question mark was heard, or
    /// its end when it is a question by its sound, whatever the text says.
    case phrase(track: Int, start: Double, end: Double, text: String, asked: Double? = nil)
    /// Only live: the models are loaded.
    case ready
    /// Only live, like the two below: somebody has begun to speak. A phrase or `quiet` follows.
    case speech(track: Int, start: Double)
    /// Nobody speaks any more, and it was no phrase. Comes after every flush too, when everything before it is told.
    case quiet(track: Int)
    /// What is being said, up to a question mark that may go again. `mark` tells when it does. Otherwise the phrase follows.
    case draft(track: Int, start: Double, end: Double, text: String)
    /// A question ended at about this moment, in what has been told already.
    case asked(track: Int, at: Double)
    /// What TinyASR has heard of a question mark.
    case mark(track: Int, kind: QuickSignal.Kind, at: Double, heard: Double, text: String)
    /// Seconds of sound that were given up, because the Mac is too slow.
    case lag(track: Int, dropped: Double)
    /// The last line. Without it the text is not whole, whatever the exit code says.
    case done

    public var line: Data { get throws { try JSONEncoder().encode(self) + Data("\n".utf8) } }
}

/// Puts the lines together again: a pipe hands them out in any pieces.
public struct SpeechReportReader {
    public enum Problem: Error { case damaged }

    /// The helper has said that everything is there.
    public private(set) var isDone = false
    private var rest = Data()

    public init() {}

    public mutating func read(_ data: Data) throws -> [SpeechReport] {
        rest.append(data)
        var reports: [SpeechReport] = []
        while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
            guard !isDone, let report = try? JSONDecoder().decode(SpeechReport.self, from: rest[rest.startIndex..<end]) else { throw Problem.damaged }
            rest = Data(rest[(end + 1)...])
            isDone = report == .done
            reports.append(report)
        }
        return reports
    }
}
