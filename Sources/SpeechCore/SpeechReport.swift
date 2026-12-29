import Foundation

/// What the helper tells the app, one line of JSON each.
public enum SpeechReport: Codable, Equatable, Sendable {
    /// Over all tracks.
    case progress(percent: Int)
    /// Something said without a longer pause. `track` counts from 0, the times are seconds from its start.
    case phrase(track: Int, start: Double, end: Double, text: String)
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
