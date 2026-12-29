import Foundation

/// Where the voice model has heard speech in one track. The intervals go in the order of time.
public struct SpeechIntervals: Sendable {
    /// So far from an interval still counts as inside it.
    static let tolerance: TimeInterval = 0.2

    private let intervals: [(start: TimeInterval, end: TimeInterval)]

    public init(_ intervals: [(start: TimeInterval, end: TimeInterval)]) { self.intervals = intervals }

    /// Whisper may begin the first phrase after a pause in the middle of that pause. Such a phrase begins with the first
    /// speech inside it, any other keeps its start.
    public func start(of segment: TranscriptSegment) -> TimeInterval {
        let start = segment.start
        if intervals.contains(where: { $0.start - Self.tolerance <= start && start <= $0.end + Self.tolerance }) { return start }
        return intervals.first { $0.start > start && $0.start < segment.end }?.start ?? start
    }
}
